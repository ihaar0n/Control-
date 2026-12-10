using System.Diagnostics;
using System.Text.Json.Nodes;
using Control.Services;

namespace Control.Core;

/// <summary>Ejecuta las órdenes del móvil. Igual por Wi-Fi que por Supabase.</summary>
public sealed class CommandRouter
{
    private readonly Settings _settings;
    private readonly SystemStatus _status;
    private readonly AudioService _audio;
    private readonly AppCatalog _apps;
    private readonly TaskMonitor _tasks;
    private readonly FileReceiver _files;
    private readonly Scheduler _scheduler;
    private readonly Hardware _hardware;

    public Security? Security { get; set; }

    /// <summary>Muestra un mensaje grande en el PC (texto, segundos, sonido, permitir respuesta).</summary>
    public Action<string, int, bool, bool>? ShowMessage { get; set; }

    /// <summary>Pone texto en el portapapeles del PC (lo asigna App, que tiene el hilo de la ventana).</summary>
    public Action<string>? SetClipboard { get; set; }

    /// <summary>Último contacto del móvil y por dónde (wifi / remoto).</summary>
    public DateTime LastContact { get; private set; }
    public string LastChannel { get; private set; } = "";
    public event Action? Contact;

    /// <summary>Lo usa la imagen en directo por Wi-Fi para que el PC sepa que el móvil sigue ahí.</summary>
    public void MarkContact(string channel)
    {
        LastContact = DateTime.Now;
        LastChannel = channel;
        Contact?.Invoke();
    }

    /// <summary>Manda una imagen en directo al móvil por Internet (lo conecta App).</summary>
    public Func<StreamFrame, Task>? RemoteFrameSink { get; set; }

    private ScreenStreamer? _remoteStream;
    private readonly object _streamGate = new();

    /// <summary>Avisos para el móvil (título, texto, tipo).</summary>
    public event Action<string, string, string>? Notify;

    private static readonly HashSet<string> MacroCommands =
        ["apps.launch", "games.launch", "input.key", "input.text", "audio.set", "media", "power", "send.text", "screen.message", "files.open", "wait"];

    /// <summary>Hace los pasos de un atajo uno detrás de otro; si uno falla, para y avisa al móvil.</summary>
    private async Task RunMacro(string name, List<JsonObject> steps)
    {
        var i = 0;
        foreach (var st in steps)
        {
            i++;
            var c = st["c"]?.GetValue<string>() ?? "";
            var args = st["a"] as JsonObject ?? [];
            try
            {
                if (!MacroCommands.Contains(c)) throw new InvalidOperationException($"Ese paso no se puede usar en un atajo ({c}).");
                if (c == "wait")
                {
                    await Task.Delay(TimeSpan.FromSeconds(Math.Clamp(args["s"]?.GetValue<double>() ?? 1, 0.2, 600)));
                    continue;
                }

                await Run(c, args);
                await Task.Delay(350);
            }
            catch (Exception ex)
            {
                Log.Add($"Atajo «{name}», paso {i}: {ex.Message}", "warn");
                Notify?.Invoke($"El atajo «{name}» falló en el paso {i}", ex.Message, "error");
                return;
            }
        }

        Log.Add($"Atajo «{name}» hecho", "ok");
    }

    /// <summary>Texto o enlace recibido (texto, ya abierto en el navegador).</summary>
    public event Action<string, bool>? TextReceived;

    public CommandRouter(Settings settings, SystemStatus status, AudioService audio, AppCatalog apps, TaskMonitor tasks, FileReceiver files, Scheduler scheduler, Hardware hardware)
    {
        _scheduler = scheduler;
        _hardware = hardware;
        _settings = settings;
        _status = status;
        _audio = audio;
        _apps = apps;
        _tasks = tasks;
        _files = files;
    }

    public JsonObject Status()
    {
        var s = _status.ToJson(_settings);
        s["gpu"] = _hardware.Gpu?.DeepClone();
        s["cpuTemp"] = _hardware.CpuTemp;
        s["scheduled"] = _settings.Scheduled.Count;
        s["clip"] = _settings.ShareClipboard;
        s["screens"] = ScreenService.Screens.Length;
        s["armed"] = _settings.AlarmArmed;
        s["locked"] = Native.IsLocked();
        return s;
    }

    /// <summary>Procesa una petición y devuelve el cuerpo de la respuesta (sin firmar).</summary>
    public async Task<JsonObject> Handle(JsonObject req, string channel)
    {
        var id = req["id"]?.GetValue<string>() ?? "";
        var cmd = req["c"]?.GetValue<string>() ?? "";
        var a = req["a"] as JsonObject ?? [];
        LastContact = DateTime.Now;
        LastChannel = channel;
        Contact?.Invoke();
        try
        {
            var result = await Run(cmd, a);
            return new JsonObject { ["t"] = "res", ["re"] = id, ["c"] = cmd, ["r"] = result };
        }
        catch (Exception ex)
        {
            Log.Add($"Orden «{cmd}» falló: {ex.Message}", "warn");
            return new JsonObject { ["t"] = "res", ["re"] = id, ["c"] = cmd, ["e"] = ex.Message };
        }
    }

    private static string S(JsonObject a, string k) => a[k]?.GetValue<string>() ?? throw new InvalidOperationException($"Falta «{k}».");

    private async Task<JsonNode?> Run(string cmd, JsonObject a)
    {
        switch (cmd)
        {
            case "hello":
            {
                // Al conectarse por Wi-Fi el móvil recibe también la configuración remota actual.
                var st = Status();
                st["remote"] = new JsonObject { ["su"] = _settings.SupabaseUrl, ["sk"] = _settings.SupabaseKey };
                return st;
            }

            case "status":
                return Status();

            case "audio.list":
                return await Task.Run(_audio.List);
            case "audio.set":
                await Task.Run(() => _audio.Set(S(a, "id"), a["volume"]?.GetValue<double>(), a["muted"]?.GetValue<bool>()));
                return true;
            case "media":
                return PowerService.Media(S(a, "key"));

            case "apps.favorites":
                return _apps.FavoritesJson();
            case "apps.all":
                return await Task.Run(() => _apps.AllJson(a["q"]?.GetValue<string>()));
            case "apps.icon":
                return _apps.Icon(S(a, "id"));
            case "apps.fav":
                _apps.ToggleFavorite(S(a, "id"), a["on"]?.GetValue<bool>() ?? true);
                return _apps.FavoritesJson();
            case "apps.launch":
            {
                var name = _apps.Launch(S(a, "id"));
                Log.Add($"Abierto desde el móvil: {name}", "ok");
                return name;
            }

            case "power":
            {
                var action = S(a, "action");
                if (!_settings.AllowPower && action is "shutdown" or "restart" or "sleep" or "hibernate")
                {
                    throw new InvalidOperationException("Apagar y reiniciar desde el móvil está desactivado en el PC (Ajustes).");
                }

                var msg = PowerService.Run(action);
                Log.Add($"Energía desde el móvil: {msg}", "warn");
                return msg;
            }

            case "send.text":
            {
                var text = S(a, "text").Trim();
                var isLink = Uri.TryCreate(text, UriKind.Absolute, out var uri) && (uri.Scheme == Uri.UriSchemeHttp || uri.Scheme == Uri.UriSchemeHttps);
                var open = isLink && (a["open"]?.GetValue<bool>() ?? _settings.OpenLinksAutomatically);
                if (open) Process.Start(new ProcessStartInfo(uri!.ToString()) { UseShellExecute = true });
                TextReceived?.Invoke(text, open);
                Log.Add(isLink ? $"Enlace recibido: {text}" : "Texto recibido y copiado al portapapeles", "ok");
                return open ? "Abierto en el navegador del PC" : "Copiado al portapapeles del PC";
            }

            case "file.chunk":
            {
                var path = _files.Chunk(S(a, "fid"), S(a, "name"), a["i"]!.GetValue<int>(), a["n"]!.GetValue<int>(), S(a, "data"));
                return path is null ? "ok" : System.IO.Path.GetFileName(path);
            }

            case "tasks.list":
                return _tasks.ToJson();
            case "tasks.processes":
                return await Task.Run(TaskMonitor.RunningApps);
            case "tasks.watch":
                return _tasks.WatchProcess(S(a, "name"), a["mode"]?.GetValue<string>() ?? "exit", a["minutes"]?.GetValue<int>() ?? 2).ToJson();
            case "tasks.remove":
                _tasks.Remove(S(a, "id"));
                return _tasks.ToJson();
            case "tasks.clear":
                _tasks.ClearFinished();
                return _tasks.ToJson();

            // ── Automatizaciones ─────────────────────────────────
            case "tasks.then":
                return _tasks.SetThen(S(a, "id"), a["action"]?.GetValue<string>() ?? "").ToJson();
            case "schedule.list":
                return _scheduler.ToJson();
            case "schedule.add":
            {
                DateTime at;
                if (a["minutes"] is { } mins) at = DateTime.Now.AddMinutes(mins.GetValue<double>());
                else at = DateTimeOffset.FromUnixTimeMilliseconds(a["at"]!.GetValue<long>()).LocalDateTime;
                if (at < DateTime.Now.AddSeconds(30)) throw new InvalidOperationException("Elige una hora de dentro de al menos un minuto.");
                _scheduler.Add(S(a, "action"), at, a["reason"]?.GetValue<string>() ?? "");
                return _scheduler.ToJson();
            }
            case "schedule.cancelall":
                foreach (var x in _settings.Scheduled.ToList()) _scheduler.Cancel(x.Id);
                try { PowerService.Run("cancel"); } catch { }
                return "Cancelado: el PC no se apagará";
            case "wake":
                return "El PC ya está encendido";
            case "schedule.cancel":
                _scheduler.Cancel(S(a, "id"));
                return _scheduler.ToJson();

            // ── Portapapeles ─────────────────────────────────────
            case "clip.set":
                if (!_settings.ShareClipboard) throw new InvalidOperationException("El portapapeles compartido está desactivado en el PC.");
                SetClipboard?.Invoke(S(a, "text"));
                return true;
            case "clip.enable":
                _settings.ShareClipboard = a["on"]?.GetValue<bool>() ?? true;
                _settings.Save();
                return _settings.ShareClipboard;

            // ── Seguridad ────────────────────────────────────────
            case "security.status":
                return Security!.Status();
            case "security.arm":
            {
                var on = a["on"]?.GetValue<bool>() ?? true;
                if (a["lock"] is { } lk) { _settings.LockOnIntrusion = lk.GetValue<bool>(); _settings.Save(); }
                Security!.Arm(on, "desde el móvil");
                return Security.Status();
            }
            case "security.events":
                return Security!.Events();
            case "security.image":
                return Security!.Image(S(a, "id"), a["kind"]?.GetValue<string>() ?? "cam") ?? throw new InvalidOperationException("Esa imagen ya no está.");
            case "security.test":
            {
                var ev = await Security!.Trigger("Prueba desde el móvil", test: true);
                return ev.Id;
            }
            case "security.clear":
                Security!.Clear();
                return true;

            // ── Mensaje en la pantalla ───────────────────────────
            case "screen.message":
            {
                var text = S(a, "text").Trim();
                if (text.Length == 0) throw new InvalidOperationException("Escribe algo.");
                if (text.Length > 300) text = text[..300];
                ShowMessage?.Invoke(text, a["seconds"]?.GetValue<int>() ?? 0, a["sound"]?.GetValue<bool>() ?? true, a["reply"]?.GetValue<bool>() ?? true);
                Log.Add($"Mensaje en pantalla: «{text}»");
                return Native.IsLocked() ? "Enviado. El PC está bloqueado: se verá al desbloquearlo." : "Mensaje en la pantalla del PC";
            }

            // ── Llegar y salir de casa ───────────────────────────
            case "presence":
            {
                var state = S(a, "state");
                if (state == "away")
                {
                    var did = new List<string>();
                    if (a["arm"]?.GetValue<bool>() == true && !Security!.Armed) { Security.Arm(true, "has salido de casa"); did.Add("alarma activada"); }
                    if (a["lock"]?.GetValue<bool>() == true && !Native.IsLocked())
                    {
                        try { PowerService.Run("lock"); did.Add("PC bloqueado"); } catch (Exception ex) { did.Add("no se pudo bloquear: " + ex.Message); }
                    }
                    Log.Add("Has salido de casa" + (did.Count > 0 ? ": " + string.Join(", ", did) : ""));
                    return did.Count > 0 ? string.Join(" y ", did) : "nada";
                }
                else
                {
                    var did = new List<string>();
                    if (a["disarm"]?.GetValue<bool>() == true && Security!.Armed) { Security.Arm(false, "has llegado a casa"); did.Add("alarma desactivada"); }
                    Log.Add("Has llegado a casa" + (did.Count > 0 ? ": " + string.Join(", ", did) : ""), "ok");
                    return did.Count > 0 ? string.Join(" y ", did) : "nada";
                }
            }

            // ── Juegos ───────────────────────────────────────────
            case "games.list":
                if (a["refresh"]?.GetValue<bool>() == true) GameLibrary.Refresh();
                return await Task.Run(GameLibrary.ToJson);
            case "games.launch":
            {
                var name = GameLibrary.Launch(S(a, "id"));
                Log.Add($"Juego abierto desde el móvil: {name}", "ok");
                return name;
            }

            // ── Pantalla ─────────────────────────────────────────
            case "screen.list":
                return ScreenService.List();
            case "screen.shot":
            {
                var screen = a["screen"]?.GetValue<int>() ?? 0;
                var last = a["last"]?.GetValue<string>();
                var (jpeg, w, h, hash, same) = await Task.Run(() => ScreenService.CaptureEx(a["w"]?.GetValue<int>() ?? 800, a["q"]?.GetValue<int>() ?? 55, screen, a["mb"]?.GetValue<int>() ?? 0, last));
                // Si no ha cambiado nada desde la última imagen, no se manda otra vez (fuera de casa va mucho más fluido).
                if (same) return new JsonObject { ["same"] = true, ["hash"] = hash };
                return new JsonObject { ["img"] = Convert.ToBase64String(jpeg!), ["w"] = w, ["h"] = h, ["hash"] = hash };
            }

            // ── Ratón y teclado ──────────────────────────────────
            case "input.move":
                InputService.MoveBy(a["dx"]?.GetValue<int>() ?? 0, a["dy"]?.GetValue<int>() ?? 0);
                return true;
            case "input.to":
                InputService.MoveTo(a["x"]!.GetValue<double>(), a["y"]!.GetValue<double>(), a["screen"]?.GetValue<int>() ?? 0);
                return true;
            case "input.click":
                if (a["x"] is not null && a["y"] is not null) InputService.MoveTo(a["x"]!.GetValue<double>(), a["y"]!.GetValue<double>(), a["screen"]?.GetValue<int>() ?? 0);
                InputService.Click(a["button"]?.GetValue<string>() ?? "left", a["double"]?.GetValue<bool>() ?? false);
                return true;
            case "input.hold":
                InputService.Hold(a["down"]?.GetValue<bool>() ?? false);
                return true;
            case "input.scroll":
                InputService.Scroll(a["dy"]?.GetValue<int>() ?? 0, a["dx"]?.GetValue<int>() ?? 0);
                return true;
            case "input.text":
                InputService.Type(S(a, "text"));
                return true;
            case "macro.run":
            {
                var name = a["name"]?.GetValue<string>() ?? "Atajo";
                var steps = (a["steps"] as JsonArray ?? throw new InvalidOperationException("Falta «steps»."))
                    .OfType<JsonObject>().Select(x => x.DeepClone().AsObject()).ToList();
                if (steps.Count == 0) throw new InvalidOperationException("Este atajo no tiene pasos.");
                if (steps.Count > 40) throw new InvalidOperationException("Demasiados pasos (máximo 40).");
                _ = Task.Run(() => RunMacro(name, steps));
                Log.Add($"Atajo desde el móvil: «{name}» ({steps.Count} pasos)", "ok");
                return $"Haciendo «{name}» en el PC";
            }

            case "screen.stream":
            {
                // Imagen en directo por Internet: el móvil lo repite cada pocos segundos mientras mira.
                var on = a["on"]?.GetValue<bool>() ?? true;
                lock (_streamGate)
                {
                    if (!on)
                    {
                        _remoteStream?.Dispose();
                        _remoteStream = null;
                        return false;
                    }

                    var cfg = StreamConfig.From(a, remote: true);
                    if (_remoteStream is null || _remoteStream.Stopped)
                    {
                        var sink = RemoteFrameSink ?? throw new InvalidOperationException("La conexión por Internet no está lista.");
                        _remoteStream = new ScreenStreamer(cfg, sink, TimeSpan.FromSeconds(12));
                    }
                    else if (a["cfg"]?.GetValue<bool>() == true)
                    {
                        _remoteStream.Configure(cfg);
                    }
                    else
                    {
                        _remoteStream.KeepAlive();
                    }
                }

                return true;
            }

            case "screen.ack":
                _remoteStream?.Ack();
                return true;

            case "input.release":
                return InputService.ReleaseAll();
            case "input.key":
                InputService.Combo(S(a, "combo"));
                return true;

            // ── Archivos del PC ──────────────────────────────────
            case "files.roots":
                return FileBrowser.Roots();
            case "files.list":
                return await Task.Run(() => FileBrowser.List(S(a, "path")));
            case "files.read":
                return await Task.Run(() => FileBrowser.Read(S(a, "path"), a["offset"]?.GetValue<long>() ?? 0));
            case "files.open":
                FileBrowser.OpenOnPc(S(a, "path"));
                Log.Add($"Abierto en el PC desde el móvil: {System.IO.Path.GetFileName(S(a, "path"))}", "ok");
                return true;

            default:
                throw new InvalidOperationException($"Orden desconocida: {cmd}. Actualiza la app del PC o del móvil.");
        }
    }
}
