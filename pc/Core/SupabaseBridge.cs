using System.Net.WebSockets;
using System.Text;
using System.Text.Json.Nodes;

namespace Control.Core;

/// <summary>
/// Puente por Internet con Supabase Realtime (Broadcast), sin tablas ni cuentas.
/// Canal "control-&lt;PairId&gt;", evento "m", payload {"d": mensaje firmado, "f": "pc" | "phone"}.
/// Protocolo Phoenix: phx_join, heartbeat cada 25 s, reconexión automática.
/// </summary>
public sealed class SupabaseBridge : IAsyncDisposable
{
    private readonly Settings _settings;
    private readonly Envelope _envelope;
    private readonly CommandRouter _router;
    private readonly CancellationTokenSource _cts = new();
    private readonly SemaphoreSlim _sendGate = new(1, 1);
    private ClientWebSocket? _ws;
    private int _ref;
    private Task? _loop;
    private DateTime _lastRx = DateTime.Now;

    public string State { get; private set; } = "Sin configurar";
    public bool Connected { get; private set; }
    public event Action? StateChanged;

    private string Topic => "realtime:control-" + _settings.PairId;

    public SupabaseBridge(Settings settings, Envelope envelope, CommandRouter router)
    {
        _settings = settings;
        _envelope = envelope;
        _router = router;
    }

    public void Start()
    {
        if (!_settings.HasSupabase)
        {
            SetState("Sin configurar", false);
            return;
        }

        _loop = Task.Run(() => Loop(_cts.Token));
        // Tras suspender o cambiar de red, la conexión puede quedarse «muerta» sin avisar: se rehace.
        Microsoft.Win32.SystemEvents.PowerModeChanged += (_, e) =>
        {
            if (e.Mode == Microsoft.Win32.PowerModes.Resume) Reconnect("el PC ha vuelto de la suspensión");
        };
        System.Net.NetworkInformation.NetworkChange.NetworkAddressChanged += (_, _) => Reconnect("ha cambiado la red");
    }

    private void Reconnect(string why)
    {
        if (_ws is null) return;
        Log.Add("Reconectando por Internet: " + why);
        try { _ws.Abort(); } catch { }
    }

    private void SetState(string state, bool connected)
    {
        State = state;
        Connected = connected;
        StateChanged?.Invoke();
    }

    private Uri SocketUri()
    {
        var baseUrl = _settings.SupabaseUrl.TrimEnd('/').Replace("https://", "wss://", StringComparison.OrdinalIgnoreCase);
        return new Uri($"{baseUrl}/realtime/v1/websocket?apikey={Uri.EscapeDataString(_settings.SupabaseKey)}&vsn=1.0.0");
    }

    private async Task Loop(CancellationToken ct)
    {
        var wait = 2;
        while (!ct.IsCancellationRequested)
        {
            try
            {
                SetState("Conectando…", false);
                using var ws = new ClientWebSocket();
                ws.Options.KeepAliveInterval = TimeSpan.FromSeconds(20);
                _ws = ws;
                using (var c = CancellationTokenSource.CreateLinkedTokenSource(ct))
                {
                    c.CancelAfter(TimeSpan.FromSeconds(15));
                    await ws.ConnectAsync(SocketUri(), c.Token);
                }

                await SendRaw(new JsonObject
                {
                    ["topic"] = Topic,
                    ["event"] = "phx_join",
                    ["payload"] = new JsonObject
                    {
                        ["config"] = new JsonObject
                        {
                            ["broadcast"] = new JsonObject { ["self"] = false, ["ack"] = false },
                            ["presence"] = new JsonObject { ["key"] = "" },
                            ["private"] = false,
                        },
                    },
                    ["ref"] = NextRef(),
                    ["join_ref"] = "1",
                });

                _lastRx = DateTime.Now;
                using var beat = CancellationTokenSource.CreateLinkedTokenSource(ct);
                var heartbeat = Task.Run(async () =>
                {
                    while (!beat.IsCancellationRequested)
                    {
                        await Task.Delay(TimeSpan.FromSeconds(20), beat.Token);
                        // Supabase contesta a cada latido: si no llega nada en 65 s, la conexión está muerta.
                        if (DateTime.Now - _lastRx > TimeSpan.FromSeconds(65))
                        {
                            Log.Add("La conexión por Internet no responde: reconectando", "warn");
                            ws.Abort();
                            break;
                        }

                        await SendRaw(new JsonObject { ["topic"] = "phoenix", ["event"] = "heartbeat", ["payload"] = new JsonObject(), ["ref"] = NextRef() });
                    }
                }, beat.Token);

                await Receive(ws, ct);
                beat.Cancel();
                wait = 2;
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                break;
            }
            catch (Exception ex)
            {
                SetState("Sin conexión: " + Short(ex.Message), false);
            }

            _ws = null;
            if (ct.IsCancellationRequested) break;
            SetState($"Reconectando en {wait} s…", false);
            try { await Task.Delay(TimeSpan.FromSeconds(wait), ct); } catch { break; }
            wait = Math.Min(wait * 2, 60);
        }
    }

    private static string Short(string s) => s.Length > 90 ? s[..90] + "…" : s;

    private async Task Receive(ClientWebSocket ws, CancellationToken ct)
    {
        var buffer = new byte[64 * 1024];
        using var ms = new MemoryStream();
        while (ws.State == WebSocketState.Open && !ct.IsCancellationRequested)
        {
            ms.SetLength(0);
            WebSocketReceiveResult r;
            do
            {
                r = await ws.ReceiveAsync(buffer, ct);
                if (r.MessageType == WebSocketMessageType.Close) return;
                ms.Write(buffer, 0, r.Count);
            }
            while (!r.EndOfMessage);

            _lastRx = DateTime.Now;
            var text = Encoding.UTF8.GetString(ms.GetBuffer(), 0, (int)ms.Length);
            _ = Task.Run(() => OnMessage(text), ct);
        }
    }

    private async Task OnMessage(string text)
    {
        try
        {
            if (JsonNode.Parse(text) is not JsonObject msg) return;
            var ev = msg["event"]?.GetValue<string>();
            if (ev == "phx_reply" && msg["topic"]?.GetValue<string>() == Topic)
            {
                var status = msg["payload"]?["status"]?.GetValue<string>();
                if (status == "ok" && !Connected)
                {
                    SetState("Conectado", true);
                    Log.Add("Conexión remota (Supabase) activa", "ok");
                }
                else if (status == "error")
                {
                    SetState("Supabase rechazó el canal: " + msg["payload"]?["response"]?.ToJsonString(), false);
                }

                return;
            }

            if (ev == "phx_error" || ev == "phx_close")
            {
                SetState("Canal cerrado, reconectando…", false);
                _ws?.Abort();
                return;
            }

            if (ev != "broadcast") return;
            var inner = msg["payload"] as JsonObject;
            if (inner?["event"]?.GetValue<string>() != "m") return;
            var payload = inner["payload"] as JsonObject;
            if (payload?["f"]?.GetValue<string>() != "phone") return;
            // Cifrado (app nueva) o solo firmado (app antigua).
            var raw = payload["e"]?.GetValue<string>() is { } enc ? _envelope.Decrypt(enc) : payload["d"]?.GetValue<string>();
            if (raw is null)
            {
                Log.Add("Llegó un mensaje por Internet que no se pudo descifrar (¿móvil con otra clave? Vuelve a escanear el QR)", "warn");
                return;
            }

            var req = _envelope.Open(raw);
            if (req is null)
            {
                Log.Add("Mensaje por Internet rechazado: firma o reloj incorrectos (revisa la hora del móvil)", "warn");
                return;
            }

            if (req["t"]?.GetValue<string>() != "req") return;
            var res = await _router.Handle(req, "remoto");
            await Send(_envelope.Seal(res));
        }
        catch (Exception ex)
        {
            Log.Error("Mensaje remoto", ex);
        }
    }

    private string NextRef() => Interlocked.Increment(ref _ref).ToString();

    /// <summary>Manda un mensaje firmado al móvil por Internet (si hay conexión).</summary>
    public Task Send(string sealedMessage)
    {
        if (!Connected) return Task.CompletedTask;
        return SendRaw(new JsonObject
        {
            ["topic"] = Topic,
            ["event"] = "broadcast",
            ["payload"] = new JsonObject
            {
                ["type"] = "broadcast",
                ["event"] = "m",
                ["payload"] = new JsonObject { ["e"] = _envelope.Encrypt(sealedMessage), ["f"] = "pc" },
            },
            ["ref"] = NextRef(),
        });
    }

    private async Task SendRaw(JsonObject msg)
    {
        var ws = _ws;
        if (ws is null || ws.State != WebSocketState.Open) return;
        var bytes = Encoding.UTF8.GetBytes(msg.ToJsonString());
        await _sendGate.WaitAsync();
        try
        {
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            await ws.SendAsync(bytes, WebSocketMessageType.Text, true, cts.Token);
        }
        catch { }
        finally
        {
            _sendGate.Release();
        }
    }

    public async ValueTask DisposeAsync()
    {
        _cts.Cancel();
        try { _ws?.Abort(); } catch { }
        if (_loop is not null)
        {
            try { await _loop.WaitAsync(TimeSpan.FromSeconds(2)); } catch { }
        }
    }
}
