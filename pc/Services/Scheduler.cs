using System.Text.Json.Nodes;
using Control.Core;

namespace Control.Services;

/// <summary>Acciones de energía programadas: «apagar a las 2:00», «suspender en 1 h», «al terminar la descarga».</summary>
public sealed class Scheduler : IDisposable
{
    public static readonly string[] Allowed = ["shutdown", "restart", "sleep", "hibernate", "lock", "screenoff"];

    private readonly Settings _settings;
    private readonly Timer _timer;
    private readonly object _gate = new();

    /// <summary>(título, texto, tipo)</summary>
    public event Action<string, string, string>? Notify;
    public event Action? Changed;

    public Scheduler(Settings settings)
    {
        _settings = settings;
        // Las que se pasaron con el PC apagado no se ejecutan al encender.
        _settings.Scheduled.RemoveAll(x => x.At < DateTime.Now.AddMinutes(-2));
        _timer = new Timer(_ => Tick(), null, 3000, 5000);
    }

    public static string Name(string action) => action switch
    {
        "shutdown" => "apagar",
        "restart" => "reiniciar",
        "sleep" => "suspender",
        "hibernate" => "hibernar",
        "lock" => "bloquear",
        "screenoff" => "apagar la pantalla",
        _ => action,
    };

    public ScheduledItem Add(string action, DateTime at, string reason)
    {
        if (!Allowed.Contains(action)) throw new InvalidOperationException("Acción no válida.");
        if (!_settings.AllowPower && action is "shutdown" or "restart" or "sleep" or "hibernate")
            throw new InvalidOperationException("Apagar y suspender desde el móvil está desactivado en el PC (Ajustes).");
        var item = new ScheduledItem { Action = action, At = at, Reason = reason };
        lock (_gate)
        {
            _settings.Scheduled.Add(item);
            _settings.Save();
        }

        Log.Add($"Programado: {Name(action)} a las {at:HH:mm}{(reason.Length > 0 ? " (" + reason + ")" : "")}", "warn");
        Changed?.Invoke();
        return item;
    }

    public void Cancel(string id)
    {
        lock (_gate)
        {
            _settings.Scheduled.RemoveAll(x => x.Id == id);
            _settings.Save();
        }

        Changed?.Invoke();
    }

    public JsonArray ToJson()
    {
        lock (_gate)
        {
            return new JsonArray(_settings.Scheduled.OrderBy(x => x.At).Select(x => (JsonNode)new JsonObject
            {
                ["id"] = x.Id,
                ["action"] = x.Action,
                ["name"] = Name(x.Action),
                ["at"] = new DateTimeOffset(x.At).ToUnixTimeMilliseconds(),
                ["reason"] = x.Reason,
            }).ToArray());
        }
    }

    private void Tick()
    {
        List<ScheduledItem> due;
        lock (_gate)
        {
            var now = DateTime.Now;
            foreach (var x in _settings.Scheduled.Where(x => !x.Warned && x.At - now <= TimeSpan.FromSeconds(65) && x.At > now))
            {
                x.Warned = true;
                Notify?.Invoke($"El PC va a {Name(x.Action)} en 1 minuto ⏰", (x.Reason.Length > 0 ? x.Reason + ". " : "") + "Ábrelo en control para cancelarlo.", "warn");
            }

            due = _settings.Scheduled.Where(x => x.At <= now).ToList();
            if (due.Count == 0) return;
            _settings.Scheduled.RemoveAll(due.Contains);
            _settings.Save();
        }

        Changed?.Invoke();
        foreach (var x in due)
        {
            try
            {
                Notify?.Invoke($"Ejecutando: {Name(x.Action)}", x.Reason.Length > 0 ? x.Reason : "Acción programada desde el móvil.", "power");
                Thread.Sleep(1500); // que el aviso salga antes de apagar
                System.Windows.Application.Current?.Dispatcher.Invoke(() => PowerService.Run(x.Action));
            }
            catch (Exception ex)
            {
                Log.Error("Acción programada", ex);
            }
        }
    }

    public void Dispose() => _timer.Dispose();
}
