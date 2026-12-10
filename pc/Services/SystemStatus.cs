using System.Diagnostics;
using System.Text;
using System.Text.Json.Nodes;
using Microsoft.Win32;

namespace Control.Services;

/// <summary>Estado del PC medido de verdad: CPU, RAM, disco, tiempo encendido, inactividad y ventana activa.</summary>
public sealed class SystemStatus : IDisposable
{
    private readonly Timer _timer;
    private ulong _lastIdle, _lastTotal;
    private readonly object _gate = new();
    private readonly Queue<double?> _cpuHistory = new();

    public double? Cpu { get; private set; }
    public double? Ram { get; private set; }
    public ulong RamTotal { get; private set; }
    public ulong RamUsed { get; private set; }

    /// <summary>Desde cuándo está despierto: arranque del programa o última vuelta de suspensión.</summary>
    public DateTime AwakeSince { get; private set; } = DateTime.Now;

    public event Action? Updated;

    public SystemStatus()
    {
        // Si el programa arranca con Windows, el PC lleva encendido lo que diga el contador del sistema.
        AwakeSince = DateTime.Now - TimeSpan.FromMilliseconds(Environment.TickCount64);
        SystemEvents.PowerModeChanged += OnPower;
        _timer = new Timer(_ => Sample(), null, 0, 2000);
    }

    private void OnPower(object? sender, PowerModeChangedEventArgs e)
    {
        if (e.Mode == PowerModes.Resume) AwakeSince = DateTime.Now;
    }

    public IReadOnlyList<double?> CpuHistory
    {
        get { lock (_gate) return _cpuHistory.ToArray(); }
    }

    private void Sample()
    {
        try
        {
            if (Native.GetSystemTimes(out var idle, out var kernel, out var user))
            {
                var total = kernel.Value + user.Value;
                if (_lastTotal != 0 && total > _lastTotal)
                {
                    var dt = total - _lastTotal;
                    var di = idle.Value - _lastIdle;
                    Cpu = Math.Clamp(100.0 * (dt - di) / dt, 0, 100);
                }

                _lastIdle = idle.Value;
                _lastTotal = total;
            }

            var mem = new Native.MEMORYSTATUSEX { dwLength = (uint)System.Runtime.InteropServices.Marshal.SizeOf<Native.MEMORYSTATUSEX>() };
            if (Native.GlobalMemoryStatusEx(ref mem))
            {
                RamTotal = mem.ullTotalPhys;
                RamUsed = mem.ullTotalPhys - mem.ullAvailPhys;
                Ram = 100.0 * RamUsed / RamTotal;
            }

            lock (_gate)
            {
                _cpuHistory.Enqueue(Cpu);
                while (_cpuHistory.Count > 60) _cpuHistory.Dequeue();
            }

            Updated?.Invoke();
        }
        catch { }
    }

    public static TimeSpan IdleTime
    {
        get
        {
            var info = new Native.LASTINPUTINFO { cbSize = 8 };
            if (!Native.GetLastInputInfo(ref info)) return TimeSpan.Zero;
            return TimeSpan.FromMilliseconds((uint)Environment.TickCount - info.dwTime);
        }
    }

    public static (string? title, string? app) Foreground()
    {
        try
        {
            var h = Native.GetForegroundWindow();
            if (h == IntPtr.Zero) return (null, null);
            var sb = new StringBuilder(512);
            Native.GetWindowText(h, sb, sb.Capacity);
            Native.GetWindowThreadProcessId(h, out var pid);
            string? app = null;
            try
            {
                using var p = Process.GetProcessById((int)pid);
                app = Describe(p);
            }
            catch { }

            return (sb.Length > 0 ? sb.ToString() : null, app);
        }
        catch
        {
            return (null, null);
        }
    }

    /// <summary>Nombre bonito de un proceso ("Google Chrome" en vez de "chrome").</summary>
    public static string Describe(Process p)
    {
        try
        {
            var d = p.MainModule?.FileVersionInfo.FileDescription;
            if (!string.IsNullOrWhiteSpace(d)) return d.Trim();
        }
        catch { }

        return p.ProcessName;
    }

    public JsonObject ToJson(Core.Settings settings)
    {
        var drive = new DriveInfo(Path.GetPathRoot(Environment.SystemDirectory) ?? "C:\\");
        var (title, app) = Foreground();
        return new JsonObject
        {
            ["name"] = settings.PcName,
            ["os"] = Environment.OSVersion.VersionString,
            ["user"] = Environment.UserName,
            ["awakeSince"] = new DateTimeOffset(AwakeSince).ToUnixTimeMilliseconds(),
            ["bootMs"] = Environment.TickCount64,
            ["cpu"] = Cpu is { } c ? Math.Round(c, 1) : null,
            ["ram"] = Ram is { } r ? Math.Round(r, 1) : null,
            ["ramUsed"] = RamUsed,
            ["ramTotal"] = RamTotal,
            ["diskFree"] = drive.IsReady ? drive.AvailableFreeSpace : null,
            ["diskTotal"] = drive.IsReady ? drive.TotalSize : null,
            ["idleSec"] = (long)IdleTime.TotalSeconds,
            ["fgTitle"] = title,
            ["fgApp"] = app,
            ["ips"] = new JsonArray(Network.LanAddresses().Select(a => (JsonNode)JsonValue.Create(a)!).ToArray()),
            ["port"] = settings.Port,
            ["mac"] = Network.WakeInfo().mac,
            ["bcast"] = Network.WakeInfo().broadcast,
            ["screenW"] = ScreenService.Bounds.Width,
            ["screenH"] = ScreenService.Bounds.Height,
            ["ts"] = Core.Envelope.Now,
        };
    }

    public void Dispose()
    {
        SystemEvents.PowerModeChanged -= OnPower;
        _timer.Dispose();
    }
}
