using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using Control.Services;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Logging;

namespace Control.Core;

/// <summary>
/// Servidor en la red de casa (Wi-Fi): POST /api (órdenes firmadas), POST /upload (archivos),
/// GET /events (WebSocket con avisos y estado) y GET /ping (sin datos privados).
/// </summary>
public sealed class LanServer : IAsyncDisposable
{
    private readonly Settings _settings;
    private readonly Envelope _envelope;
    private readonly CommandRouter _router;
    private readonly EventHub _hub;
    private readonly FileReceiver _files;
    private WebApplication? _app;

    public bool Running { get; private set; }
    public string? Error { get; private set; }

    public LanServer(Settings settings, Envelope envelope, CommandRouter router, EventHub hub, FileReceiver files)
    {
        _settings = settings;
        _envelope = envelope;
        _router = router;
        _hub = hub;
        _files = files;
    }

    public static string PairTag(string pairId) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes("control:" + pairId)))[..10].ToLowerInvariant();

    public async Task StartAsync()
    {
        try
        {
            var builder = WebApplication.CreateSlimBuilder();
            builder.Logging.ClearProviders();
            builder.WebHost.ConfigureKestrel(o =>
            {
                o.ListenAnyIP(_settings.Port);
                o.Limits.MaxRequestBodySize = null;
                o.Limits.MinRequestBodyDataRate = null;
                o.AddServerHeader = false;
            });
            var app = builder.Build();
            app.UseWebSockets(new WebSocketOptions { KeepAliveInterval = TimeSpan.FromSeconds(20) });

            var tag = PairTag(_settings.PairId);
            var ping = new JsonObject { ["app"] = "control", ["tag"] = tag, ["v"] = 1 }.ToJsonString();
            app.MapGet("/ping", () => Results.Text(ping, "application/json"));

            app.MapPost("/api", async (HttpContext ctx) =>
            {
                using var reader = new StreamReader(ctx.Request.Body, Encoding.UTF8);
                var raw = await reader.ReadToEndAsync();
                var req = _envelope.Open(raw);
                if (req is null) return Results.StatusCode(401);
                var res = await _router.Handle(req, "wifi");
                return Results.Text(_envelope.Seal(res), "application/json");
            });

            app.MapPost("/upload", async (HttpContext ctx) =>
            {
                var env = ctx.Request.Headers["X-Control"].ToString();
                var req = string.IsNullOrEmpty(env) ? null : _envelope.Open(Encoding.UTF8.GetString(Convert.FromBase64String(env)));
                if (req is null || req["c"]?.GetValue<string>() != "file.put") return Results.StatusCode(401);
                var name = (req["a"] as JsonObject)?["name"]?.GetValue<string>() ?? "archivo";
                var path = await _files.SaveStream(name, ctx.Request.Body, ctx.RequestAborted);
                var res = new JsonObject { ["t"] = "res", ["re"] = req["id"]?.GetValue<string>(), ["c"] = "file.put", ["r"] = System.IO.Path.GetFileName(path) };
                return Results.Text(_envelope.Seal(res), "application/json");
            });

            // Captura de pantalla directa en JPEG (más rápida que por /api).
            app.MapGet("/shot", (HttpContext ctx) =>
            {
                var q = ctx.Request.Query;
                var ts = q["ts"].ToString();
                var w = q["w"].ToString();
                var qual = q["q"].ToString();
                var scr = q["s"].ToString();
                if (scr.Length == 0) scr = "0";
                if (!Fresh(ts) || !_envelope.Check($"shot:{ts}:{w}:{qual}:{scr}", q["sig"].ToString())) return Results.StatusCode(401);
                try
                {
                    var last = q["last"].ToString();
                    var (jpeg, sw, sh, hash, same) = ScreenService.CaptureEx(int.TryParse(w, out var wi) ? wi : 1280, int.TryParse(qual, out var qi) ? qi : 60, int.TryParse(scr, out var si) ? si : 0, 0, last.Length > 0 ? last : null);
                    ctx.Response.Headers["X-Screen-Size"] = $"{sw}x{sh}";
                    ctx.Response.Headers["X-Hash"] = hash;
                    ctx.Response.Headers["X-Diff"] = ScreenService.LastDiff.ToString();
                    ctx.Response.Headers.CacheControl = "no-store";
                    // Si la pantalla no ha cambiado, no se vuelve a mandar la imagen.
                    if (same) return Results.StatusCode(204);
                    return Results.Bytes(jpeg!, "image/jpeg");
                }
                catch (Exception ex)
                {
                    return Results.Text(ex.Message, "text/plain", statusCode: 409);
                }
            });

            // Bajar un archivo del PC al móvil (sin límite de tamaño, con reanudación).
            app.MapGet("/download", (HttpContext ctx) =>
            {
                var q = ctx.Request.Query;
                var ts = q["ts"].ToString();
                var p = q["p"].ToString();
                if (!Fresh(ts) || !_envelope.Check($"dl:{ts}:{p}", q["sig"].ToString())) return Results.StatusCode(401);
                string path;
                try
                {
                    path = Encoding.UTF8.GetString(Convert.FromBase64String(p.Replace('-', '+').Replace('_', '/').PadRight(p.Length + (4 - p.Length % 4) % 4, '=')));
                }
                catch
                {
                    return Results.BadRequest();
                }

                if (!File.Exists(path)) return Results.NotFound();
                Log.Add($"Bajando al móvil: {System.IO.Path.GetFileName(path)}");
                return Results.File(path, "application/octet-stream", System.IO.Path.GetFileName(path), enableRangeProcessing: true);
            });

            app.Map("/events", async (HttpContext ctx) =>
            {
                if (!ctx.WebSockets.IsWebSocketRequest) return Results.BadRequest();
                var ts = ctx.Request.Query["ts"].ToString();
                var sig = ctx.Request.Query["sig"].ToString();
                if (!long.TryParse(ts, out var t) || Math.Abs(Envelope.Now - t) > 300_000 || !_envelope.Check("events:" + ts, sig))
                {
                    return Results.StatusCode(401);
                }

                using var ws = await ctx.WebSockets.AcceptWebSocketAsync();
                _hub.Add(ws);
                // Estado inicial nada más conectar
                _hub.Publish("status", _router.Status(), remote: false);
                var buffer = new byte[4096];
                try
                {
                    while (ws.State == WebSocketState.Open)
                    {
                        var r = await ws.ReceiveAsync(buffer, ctx.RequestAborted);
                        if (r.MessageType == WebSocketMessageType.Close) break;
                    }
                }
                catch { }
                finally
                {
                    _hub.Remove(ws);
                }

                return Results.Empty;
            });

            // Sonido del PC en el móvil (solo Wi-Fi): lo que suena en los altavoces, en PCM de 16 bits.
            app.Map("/audio", async (HttpContext ctx) =>
            {
                if (!ctx.WebSockets.IsWebSocketRequest) return Results.BadRequest();
                var ts = ctx.Request.Query["ts"].ToString();
                var sig = ctx.Request.Query["sig"].ToString();
                if (!long.TryParse(ts, out var t) || Math.Abs(Envelope.Now - t) > 300_000 || !_envelope.Check("audio:" + ts, sig))
                {
                    return Results.StatusCode(401);
                }

                using var ws = await ctx.WebSockets.AcceptWebSocketAsync();
                await PcAudioStream.Run(ws, ctx.RequestAborted);
                return Results.Empty;
            });

            // Imagen en directo: el PC manda cada imagen en cuanto la pantalla cambia (sin esperar a que se pida).
            app.Map("/stream", async (HttpContext ctx) =>
            {
                if (!ctx.WebSockets.IsWebSocketRequest) return Results.BadRequest();
                var ts = ctx.Request.Query["ts"].ToString();
                var sig = ctx.Request.Query["sig"].ToString();
                if (!long.TryParse(ts, out var t) || Math.Abs(Envelope.Now - t) > 300_000 || !_envelope.Check("stream:" + ts, sig))
                {
                    return Results.StatusCode(401);
                }

                using var ws = await ctx.WebSockets.AcceptWebSocketAsync();
                var gate = new SemaphoreSlim(1, 1);
                using var streamer = new ScreenStreamer(new StreamConfig(), async f =>
                {
                    var header = Encoding.UTF8.GetBytes(f.Header().ToJsonString());
                    var buf = new byte[2 + header.Length + f.Data.Length];
                    buf[0] = (byte)(header.Length >> 8);
                    buf[1] = (byte)header.Length;
                    header.CopyTo(buf, 2);
                    f.Data.CopyTo(buf, 2 + header.Length);
                    await gate.WaitAsync();
                    try
                    {
                        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(10));
                        await ws.SendAsync(buf, WebSocketMessageType.Binary, true, cts.Token);
                    }
                    finally
                    {
                        gate.Release();
                    }
                });
                _router.MarkContact("wifi");
                var buffer = new byte[8192];
                try
                {
                    while (ws.State == WebSocketState.Open && !streamer.Stopped)
                    {
                        var r = await ws.ReceiveAsync(buffer, ctx.RequestAborted);
                        if (r.MessageType == WebSocketMessageType.Close) break;
                        if (r.MessageType != WebSocketMessageType.Text || !r.EndOfMessage) continue;
                        if (JsonNode.Parse(Encoding.UTF8.GetString(buffer, 0, r.Count)) is not JsonObject msg) continue;
                        if (msg["ack"] is not null) streamer.Ack();
                        if (msg["cfg"] is JsonObject c) streamer.Configure(StreamConfig.From(c, remote: false));
                    }
                }
                catch { }

                try
                {
                    if (ws.State == WebSocketState.Open) await ws.CloseAsync(WebSocketCloseStatus.NormalClosure, "", CancellationToken.None);
                }
                catch { }

                return Results.Empty;
            });

            await app.StartAsync();
            _app = app;
            Running = true;
            Error = null;
            Log.Add($"Servidor Wi-Fi activo en el puerto {_settings.Port}", "ok");
        }
        catch (Exception ex)
        {
            Running = false;
            Error = ex.Message.Contains("address already in use", StringComparison.OrdinalIgnoreCase) || ex is IOException
                ? $"El puerto {_settings.Port} ya lo usa otro programa. Cámbialo en Ajustes."
                : ex.Message;
            Log.Add("No se pudo abrir el servidor Wi-Fi: " + Error, "error");
        }
    }

    private static bool Fresh(string ts) => long.TryParse(ts, out var t) && Math.Abs(Envelope.Now - t) < 300_000;

    public async ValueTask DisposeAsync()
    {
        if (_app is not null)
        {
            try
            {
                using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(2));
                await _app.StopAsync(cts.Token);
            }
            catch { }
            await _app.DisposeAsync();
        }
    }
}
