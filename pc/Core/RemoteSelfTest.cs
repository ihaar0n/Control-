using System.Diagnostics;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json.Nodes;

namespace Control.Core;

/// <summary>
/// «control.exe --prueba-remota archivo.txt»: hace de móvil por Internet (Supabase, cifrado) contra el control
/// que ya está abierto, y apunta en el archivo si cada orden llega y vuelve bien.
/// </summary>
public static class RemoteSelfTest
{
    public static int Run(string outFile)
    {
        var lines = new List<string>();
        void W(string t) => lines.Add(t);
        var ok = true;
        try
        {
            var s = Settings.Load();
            if (!s.HasSupabase)
            {
                W("Supabase sin configurar");
                return 1;
            }

            var env = new Envelope(s.SecretBytes);
            using var ws = new ClientWebSocket();
            var uri = new Uri($"{s.SupabaseUrl.TrimEnd('/').Replace("https://", "wss://")}/realtime/v1/websocket?apikey={Uri.EscapeDataString(s.SupabaseKey)}&vsn=1.0.0");
            ws.ConnectAsync(uri, CancellationToken.None).Wait(10000);
            var topic = "realtime:control-" + s.PairId;
            var refN = 0;

            void Send(JsonObject o) => ws.SendAsync(Encoding.UTF8.GetBytes(o.ToJsonString()), WebSocketMessageType.Text, true, CancellationToken.None).Wait(5000);

            JsonObject? Recv(int ms)
            {
                var buf = new byte[512 * 1024];
                using var m = new MemoryStream();
                using var cts = new CancellationTokenSource(ms);
                try
                {
                    WebSocketReceiveResult r;
                    do
                    {
                        r = ws.ReceiveAsync(buf, cts.Token).GetAwaiter().GetResult();
                        m.Write(buf, 0, r.Count);
                    }
                    while (!r.EndOfMessage);
                    return JsonNode.Parse(Encoding.UTF8.GetString(m.ToArray())) as JsonObject;
                }
                catch
                {
                    return null;
                }
            }

            Send(new JsonObject
            {
                ["topic"] = topic, ["event"] = "phx_join", ["ref"] = (++refN).ToString(), ["join_ref"] = "1",
                ["payload"] = new JsonObject { ["config"] = new JsonObject { ["broadcast"] = new JsonObject { ["self"] = false, ["ack"] = false }, ["presence"] = new JsonObject { ["key"] = "" }, ["private"] = false } },
            });
            var joined = false;
            for (var i = 0; i < 10 && !joined; i++)
            {
                var m = Recv(3000);
                if (m?["event"]?.GetValue<string>() == "phx_reply" && m["payload"]?["status"]?.GetValue<string>() == "ok") joined = true;
            }

            W($"Canal remoto: {(joined ? "conectado" : "NO conecta")}");
            if (!joined) return 1;

            JsonObject? Ask(string cmd, JsonObject args, out long ms)
            {
                var id = Guid.NewGuid().ToString("N");
                var sealedMsg = env.Seal(new JsonObject { ["id"] = id, ["t"] = "req", ["c"] = cmd, ["a"] = args });
                var sw = Stopwatch.StartNew();
                Send(new JsonObject
                {
                    ["topic"] = topic, ["event"] = "broadcast", ["ref"] = (++refN).ToString(),
                    ["payload"] = new JsonObject { ["type"] = "broadcast", ["event"] = "m", ["payload"] = new JsonObject { ["e"] = env.Encrypt(sealedMsg), ["f"] = "phone" } },
                });
                while (sw.ElapsedMilliseconds < 15000)
                {
                    var m = Recv(2000);
                    if (m?["event"]?.GetValue<string>() != "broadcast") continue;
                    var p = m["payload"]?["payload"] as JsonObject;
                    if (p?["f"]?.GetValue<string>() != "pc") continue;
                    if (p["d"] is not null) W("AVISO  El PC ha mandado algo SIN cifrar");
                    var raw = p["e"]?.GetValue<string>() is { } e ? env.Decrypt(e) : null;
                    if (raw is null) continue;
                    var body = env.Open(raw);
                    if (body?["re"]?.GetValue<string>() != id) continue;
                    ms = sw.ElapsedMilliseconds;
                    return body;
                }

                ms = sw.ElapsedMilliseconds;
                return null;
            }

            foreach (var (cmd, args) in new (string, JsonObject)[]
            {
                ("status", new JsonObject()),
                ("tasks.list", new JsonObject()),
                ("schedule.list", new JsonObject()),
                ("games.list", new JsonObject()),
                ("screen.list", new JsonObject()),
                ("security.status", new JsonObject()),
                ("screen.shot", new JsonObject { ["w"] = 640, ["q"] = 40 }),
            })
            {
                var r = Ask(cmd, args, out var ms);
                if (r is null) { ok = false; W($"FALLO  {cmd}: sin respuesta por Internet ({ms} ms)"); continue; }
                if (r["e"] is not null) { ok = false; W($"FALLO  {cmd}: {r["e"]}"); continue; }
                var txt = r["r"]?.ToJsonString() ?? "null";
                W($"OK     {cmd} por Internet, cifrado, {ms} ms, {txt.Length / 1024.0:0.0} KB");
            }
        }
        catch (Exception ex)
        {
            ok = false;
            W("ERROR  " + ex.Message);
        }
        finally
        {
            try { File.WriteAllLines(outFile, lines, new UTF8Encoding(true)); } catch { }
        }

        return ok ? 0 : 1;
    }
}
