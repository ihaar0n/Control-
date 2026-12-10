using System.Text.Json;
using System.Text.Json.Nodes;
using Control.Core;
using Microsoft.Win32;

namespace Control.Services;

public sealed class Intrusion
{
    public string Id { get; set; } = "";
    public DateTime When { get; set; }
    public string Reason { get; set; } = "";
    public bool Cam { get; set; }
    public bool Screen { get; set; }
}

/// <summary>
/// Alarma de intruso: con la alarma activada, si alguien usa el ratón o el teclado (o desbloquea el PC),
/// hace una foto con la webcam y una captura, avisa al móvil y bloquea el PC.
/// Lo que manda el propio móvil (ratón/teclado remotos) no cuenta.
/// </summary>
public sealed class Security : IDisposable
{
    private static string Folder => Path.Combine(Settings.Folder, "seguridad");
    private static string IndexFile => Path.Combine(Folder, "avisos.json");

    private readonly Settings _settings;
    private readonly Timer _timer;
    private readonly List<Intrusion> _events;
    private readonly object _gate = new();
    private uint _lastInput;
    private DateTime _armedAt;
    private DateTime _lastTrigger = DateTime.MinValue;
    private int _busy;

    /// <summary>(título, texto, tipo, id del aviso)</summary>
    public event Action<string, string, string, string?>? Notify;
    public event Action? Changed;

    public bool Armed => _settings.AlarmArmed;

    public Security(Settings settings)
    {
        _settings = settings;
        Directory.CreateDirectory(Folder);
        try
        {
            _events = File.Exists(IndexFile) ? JsonSerializer.Deserialize<List<Intrusion>>(File.ReadAllText(IndexFile)) ?? [] : [];
        }
        catch
        {
            _events = [];
        }

        _lastInput = LastInputTick();
        _armedAt = DateTime.Now;
        SystemEvents.SessionSwitch += OnSessionSwitch;
        _timer = new Timer(_ => Check(), null, 1000, 1000);
    }

    private static uint LastInputTick()
    {
        var info = new Native.LASTINPUTINFO { cbSize = 8 };
        return Native.GetLastInputInfo(ref info) ? info.dwTime : 0;
    }

    public void Arm(bool on, string why)
    {
        _settings.AlarmArmed = on;
        _settings.Save();
        _armedAt = DateTime.Now;
        _lastInput = LastInputTick();
        Log.Add(on ? $"Alarma activada ({why})" : $"Alarma desactivada ({why})", on ? "warn" : "ok");
        Changed?.Invoke();
    }

    private void OnSessionSwitch(object? sender, SessionSwitchEventArgs e)
    {
        if (e.Reason == SessionSwitchReason.SessionUnlock && Armed && DateTime.Now - _armedAt > TimeSpan.FromSeconds(5))
        {
            _ = Trigger("Han desbloqueado el PC");
        }
    }

    private void Check()
    {
        if (!Armed) return;
        var tick = LastInputTick();
        if (tick == _lastInput) return;
        _lastInput = tick;
        // 15 s de margen para irte después de activarla, y no cuenta lo que manda el móvil.
        if (DateTime.Now - _armedAt < TimeSpan.FromSeconds(15)) return;
        if (DateTime.Now - InputService.LastInjected < TimeSpan.FromSeconds(3)) return;
        if (DateTime.Now - _lastTrigger < TimeSpan.FromSeconds(90)) return;
        _ = Trigger("Han usado el ratón o el teclado");
    }

    public async Task<Intrusion> Trigger(string reason, bool test = false)
    {
        if (Interlocked.Exchange(ref _busy, 1) == 1) return _events.LastOrDefault() ?? new Intrusion();
        try
        {
            _lastTrigger = DateTime.Now;
            var ev = new Intrusion { Id = DateTime.Now.ToString("yyyyMMdd-HHmmss"), When = DateTime.Now, Reason = test ? reason + " (prueba)" : reason };
            Log.Add("🚨 " + ev.Reason, "error");

            // Primero el aviso (llega al instante), luego las fotos.
            Notify?.Invoke(test ? "🔔 Prueba de alarma" : "🚨 Alguien está usando tu PC", $"{ev.Reason} a las {ev.When:HH:mm:ss}. Haciendo foto…", "intruder", null);

            try
            {
                var (jpeg, _, _) = ScreenService.Capture(1280, 60);
                await File.WriteAllBytesAsync(Path.Combine(Folder, ev.Id + "-pantalla.jpg"), jpeg);
                ev.Screen = true;
            }
            catch { }

            var cam = await Camera.PhotoAsync();
            if (cam is not null)
            {
                await File.WriteAllBytesAsync(Path.Combine(Folder, ev.Id + "-camara.jpg"), cam);
                ev.Cam = true;
            }

            lock (_gate)
            {
                _events.Add(ev);
                while (_events.Count > 30)
                {
                    var old = _events[0];
                    _events.RemoveAt(0);
                    foreach (var f in Directory.EnumerateFiles(Folder, old.Id + "-*")) { try { File.Delete(f); } catch { } }
                }

                File.WriteAllText(IndexFile, JsonSerializer.Serialize(_events));
            }

            var extra = ev.Cam ? "Foto de la webcam y captura guardadas." : ev.Screen ? "Captura de pantalla guardada (sin webcam)." : "";
            Notify?.Invoke(test ? "🔔 Prueba de alarma: fotos listas" : "🚨 Intruso en tu PC", $"{ev.Reason} a las {ev.When:HH:mm:ss}. {extra}", "intruder", ev.Id);

            if (!test && _settings.LockOnIntrusion)
            {
                try { PowerService.Run("lock"); } catch (Exception ex) { Log.Error("Bloquear tras intruso", ex); }
            }

            Changed?.Invoke();
            return ev;
        }
        finally
        {
            Interlocked.Exchange(ref _busy, 0);
        }
    }

    public JsonObject Status() => new()
    {
        ["armed"] = Armed,
        ["lockOnIntrusion"] = _settings.LockOnIntrusion,
        ["events"] = _events.Count,
        ["last"] = _events.LastOrDefault() is { } l ? new DateTimeOffset(l.When).ToUnixTimeMilliseconds() : null,
    };

    public JsonArray Events()
    {
        lock (_gate)
        {
            return new JsonArray(_events.AsEnumerable().Reverse().Select(e => (JsonNode)new JsonObject
            {
                ["id"] = e.Id,
                ["when"] = new DateTimeOffset(e.When).ToUnixTimeMilliseconds(),
                ["reason"] = e.Reason,
                ["cam"] = e.Cam,
                ["screen"] = e.Screen,
            }).ToArray());
        }
    }

    public string? Image(string id, string kind)
    {
        if (id.Any(c => !char.IsLetterOrDigit(c) && c != '-')) return null; // nada de rutas raras
        var f = Path.Combine(Folder, id + (kind == "cam" ? "-camara.jpg" : "-pantalla.jpg"));
        return File.Exists(f) ? Convert.ToBase64String(File.ReadAllBytes(f)) : null;
    }

    public void Clear()
    {
        lock (_gate)
        {
            _events.Clear();
            foreach (var f in Directory.EnumerateFiles(Folder)) { try { File.Delete(f); } catch { } }
        }

        Changed?.Invoke();
    }

    public void Dispose()
    {
        SystemEvents.SessionSwitch -= OnSessionSwitch;
        _timer.Dispose();
    }
}
