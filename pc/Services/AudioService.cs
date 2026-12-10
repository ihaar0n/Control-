using System.Diagnostics;
using System.Text.Json.Nodes;
using NAudio.CoreAudioApi;

namespace Control.Services;

/// <summary>Volumen general y por aplicación (mezclador de Windows).</summary>
public sealed class AudioService
{
    private readonly object _gate = new();

    private sealed record Group(string Id, string Name, string? ExePath, List<AudioSessionControl> Sessions);

    private static MMDevice Device(MMDeviceEnumerator en) => en.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);

    private List<Group> Groups(MMDevice dev)
    {
        var mgr = dev.AudioSessionManager;
        mgr.RefreshSessions();
        var sessions = mgr.Sessions;
        var groups = new Dictionary<string, Group>(StringComparer.OrdinalIgnoreCase);
        for (var i = 0; i < sessions.Count; i++)
        {
            var s = sessions[i];
            if (s.State == NAudio.CoreAudioApi.Interfaces.AudioSessionState.AudioSessionStateExpired) continue;
            string id, name;
            string? exe = null;
            if (s.IsSystemSoundsSession)
            {
                id = "system";
                name = "Sonidos del sistema";
            }
            else
            {
                var pid = (int)s.GetProcessID;
                try
                {
                    using var p = Process.GetProcessById(pid);
                    id = p.ProcessName.ToLowerInvariant();
                    name = SystemStatus.Describe(p);
                    try { exe = p.MainModule?.FileName; } catch { }
                }
                catch
                {
                    continue; // proceso ya cerrado
                }
            }

            if (!groups.TryGetValue(id, out var g))
            {
                g = new Group(id, name, exe, []);
                groups[id] = g;
            }

            g.Sessions.Add(s);
        }

        return groups.Values.OrderBy(g => g.Id == "system" ? 1 : 0).ThenBy(g => g.Name).ToList();
    }

    public JsonObject List()
    {
        lock (_gate)
        {
            using var en = new MMDeviceEnumerator();
            using var dev = Device(en);
            var apps = new JsonArray();
            foreach (var g in Groups(dev))
            {
                var first = g.Sessions[0].SimpleAudioVolume;
                apps.Add(new JsonObject
                {
                    ["id"] = g.Id,
                    ["name"] = g.Name,
                    ["volume"] = Math.Round(first.Volume, 3),
                    ["muted"] = first.Mute,
                    ["icon"] = ShellIcons.Png(g.ExePath),
                });
            }

            return new JsonObject
            {
                ["device"] = dev.FriendlyName,
                ["master"] = Math.Round(dev.AudioEndpointVolume.MasterVolumeLevelScalar, 3),
                ["muted"] = dev.AudioEndpointVolume.Mute,
                ["apps"] = apps,
            };
        }
    }

    /// <summary>Cambia el volumen (0–1) o el silencio de "master" o de una app.</summary>
    public void Set(string id, double? volume, bool? mute)
    {
        lock (_gate)
        {
            using var en = new MMDeviceEnumerator();
            using var dev = Device(en);
            if (id == "master")
            {
                if (volume is { } v) dev.AudioEndpointVolume.MasterVolumeLevelScalar = (float)Math.Clamp(v, 0, 1);
                if (mute is { } m) dev.AudioEndpointVolume.Mute = m;
                return;
            }

            var g = Groups(dev).FirstOrDefault(x => x.Id.Equals(id, StringComparison.OrdinalIgnoreCase))
                    ?? throw new InvalidOperationException("Esa aplicación ya no está sonando.");
            foreach (var s in g.Sessions)
            {
                if (volume is { } v) s.SimpleAudioVolume.Volume = (float)Math.Clamp(v, 0, 1);
                if (mute is { } m) s.SimpleAudioVolume.Mute = m;
            }
        }
    }
}
