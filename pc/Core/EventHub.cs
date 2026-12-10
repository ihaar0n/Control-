using System.Collections.Concurrent;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json.Nodes;

namespace Control.Core;

/// <summary>Reparte los avisos y el estado a los móviles conectados por Wi-Fi y al canal de Supabase.</summary>
public sealed class EventHub
{
    private readonly Envelope _envelope;
    private readonly ConcurrentDictionary<WebSocket, SemaphoreSlim> _sockets = new();

    public SupabaseBridge? Remote { get; set; }

    public int LanClients => _sockets.Count;

    public EventHub(Envelope envelope) => _envelope = envelope;

    public void Add(WebSocket ws) => _sockets[ws] = new SemaphoreSlim(1, 1);

    public void Remove(WebSocket ws) => _sockets.TryRemove(ws, out _);

    /// <summary>Aviso para el móvil (tipo: done, error, warn, info, power).</summary>
    public void Notify(string title, string body, string kind, string? eventId = null)
    {
        Publish("notify", new JsonObject { ["title"] = title, ["body"] = body, ["kind"] = kind, ["eid"] = eventId }, remote: true);
    }

    public void Publish(string cmd, JsonNode? args, bool remote)
    {
        var sealedMsg = _envelope.Seal(new JsonObject { ["t"] = "evt", ["c"] = cmd, ["a"] = args });
        _ = SendLan(sealedMsg);
        if (remote) Remote?.Send(sealedMsg);
    }

    private async Task SendLan(string text)
    {
        var bytes = Encoding.UTF8.GetBytes(text);
        foreach (var (ws, gate) in _sockets)
        {
            if (ws.State != WebSocketState.Open)
            {
                Remove(ws);
                continue;
            }

            await gate.WaitAsync();
            try
            {
                using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
                await ws.SendAsync(bytes, WebSocketMessageType.Text, true, cts.Token);
            }
            catch
            {
                Remove(ws);
            }
            finally
            {
                gate.Release();
            }
        }
    }
}
