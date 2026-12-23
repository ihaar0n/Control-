using System.Diagnostics;
using System.Windows;
using System.Windows.Threading;
using Control.Core;
using Control.Services;
using Control.Ui;
using Microsoft.Win32;

namespace Control;

public partial class App : Application
{
    private const string MutexName = "Local\\control-axid-unico";
    private const string ShowEventName = "Local\\control-axid-mostrar";

    private Mutex? _single;
    private EventWaitHandle? _showEvent;
    private TrayIcon? _tray;
    private MainWindow? _window;
    private Timer? _lanBeat, _remoteBeat;
    private bool _announcedOn;

    public static Host Services { get; private set; } = null!;

    protected override async void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        // Modo prueba: hace de móvil por Internet y se cierra (lo usa 4-probar-todo.bat).
        var test = Array.IndexOf(e.Args, "--prueba-remota");
        if (test >= 0)
        {
            var file = e.Args.Length > test + 1 ? e.Args[test + 1] : "prueba-remota.txt";
            var code = await Task.Run(() => RemoteSelfTest.Run(file));
            Shutdown(code);
            return;
        }

        // Lo lanza la tarea del vigilante: abre control si se había cerrado solo.
        if (e.Args.Contains("--vigilar"))
        {
            try { Watchdog.Check(MutexName); } catch (Exception ex) { Log.Error("Vigilante", ex); }
            Shutdown();
            return;
        }

        var hidden = e.Args.Any(a => a.Equals("--tray", StringComparison.OrdinalIgnoreCase));
        _single = new Mutex(true, MutexName, out var first);
        if (!first)
        {
            if (hidden)
            {
                Shutdown();
                return;
            }

            // Ya está abierto: se le pide que muestre su ventana y este se cierra.
            try { EventWaitHandle.OpenExisting(ShowEventName).Set(); } catch { }
            Shutdown();
            return;
        }

        _showEvent = new EventWaitHandle(false, EventResetMode.AutoReset, ShowEventName);
        var listener = new Thread(() =>
        {
            while (_showEvent.WaitOne()) Dispatcher.BeginInvoke(() => ShowMain());
        }) { IsBackground = true };
        listener.Start();

        DispatcherUnhandledException += (_, ex) =>
        {
            Log.Error("Error inesperado", ex.Exception);
            ex.Handled = true;
        };
        AppDomain.CurrentDomain.UnhandledException += (_, ex) => Log.Add("Error grave: " + ex.ExceptionObject, "error");

        Watchdog.MarkRunning();
        Services = new Host();
        await Services.StartAsync();

        WireEvents();
        ApplyStartup(Services.Settings.StartWithWindows);

        _tray = new TrayIcon(ShowMain, () => ShowMain("pair"), Quit);
        _window = new MainWindow(new MainViewModel(Services));

        if (!hidden) ShowMain();

        _lanBeat = new Timer(_ => Services.Hub.Publish("status", Services.Router.Status(), remote: false), null, 2000, 4000);
        _remoteBeat = new Timer(_ => { if (Services.Remote.Connected) Services.Remote.Send(Services.Envelope.Seal(new System.Text.Json.Nodes.JsonObject { ["t"] = "evt", ["c"] = "status", ["a"] = Services.Router.Status() })); }, null, 5000, 20000);
    }

    private void WireEvents()
    {
        var s = Services;
        s.Tasks.Notify += (title, body, kind) => s.Hub.Notify(title, body, kind);
        s.Tasks.Changed += () => s.Hub.Publish("tasks", s.Tasks.ToJson(), remote: false);

        // Al terminar una tarea con acción: se programa para dentro de 1 minuto (se puede cancelar desde el móvil).
        s.Tasks.Finished += t =>
        {
            try
            {
                s.Scheduler.Add(t.Then, DateTime.Now.AddSeconds(70), $"Ha terminado {t.Title}");
                s.Hub.Notify($"{t.Title} ha terminado: voy a {Scheduler.Name(t.Then)} el PC en 1 minuto", "Ábrelo en control › Inicio › Programado para cancelarlo.", "warn");
            }
            catch (Exception ex)
            {
                s.Hub.Notify($"No he podido {Scheduler.Name(t.Then)} el PC", ex.Message, "error");
            }
        };
        s.Scheduler.Notify += (title, body, kind) => s.Hub.Notify(title, body, kind);
        s.Router.Notify += (title, body, kind) => s.Hub.Notify(title, body, kind);
        s.Router.RemoteFrameSink = f =>
        {
            if (!s.Remote.Connected) return Task.CompletedTask;
            var a = f.Header();
            a["img"] = Convert.ToBase64String(f.Data);
            return s.Remote.Send(s.Envelope.Seal(new System.Text.Json.Nodes.JsonObject { ["t"] = "evt", ["c"] = "frame", ["a"] = a }));
        };
        s.Scheduler.Changed += () => s.Hub.Publish("schedule", s.Scheduler.ToJson(), remote: false);

        // Portapapeles compartido: lo que copias en el PC llega al móvil.
        s.Router.SetClipboard = text => Dispatcher.Invoke(() => s.Clipboard.Set(text));
        s.Clipboard.Copied += text =>
        {
            if (s.Settings.ShareClipboard) s.Hub.Publish("clip", new System.Text.Json.Nodes.JsonObject { ["text"] = text }, remote: true);
        };
        s.Clipboard.Start();

        // Seguridad y mensajes
        s.Security.Notify += (title, body, kind, eid) => s.Hub.Notify(title, body, kind, eid);
        s.Security.Changed += () => s.Hub.Publish("security", s.Security.Status(), remote: true);
        s.Router.ShowMessage = (text, seconds, sound, reply) => Dispatcher.BeginInvoke(() =>
        {
            if (sound) MessageWindow.PlaySound(false);
            var w = new MessageWindow(text, "Mensaje desde tu móvil", seconds, reply,
                answer => s.Hub.Notify("💬 Respuesta desde el PC", answer, "info"));
            w.Show();
        });

        s.RemoteStateChanged += () =>
        {
            if (s.Remote.Connected && !_announcedOn && s.Settings.NotifyPowerEvents)
            {
                _announcedOn = true;
                var since = DateTime.Now - s.Status.AwakeSince;
                s.Hub.Notify("Tu PC está encendido 🟢", $"{s.Settings.PcName} lleva encendido {Format.Duration(since)}.", "power");
            }
        };

        s.Files.Received += path => Dispatcher.BeginInvoke(() =>
            _tray?.Balloon("Archivo recibido del móvil", System.IO.Path.GetFileName(path), () => OpenFolder(path)));

        s.Router.TextReceived += (text, opened) => Dispatcher.BeginInvoke(() =>
        {
            if (opened)
            {
                _tray?.Balloon("Enlace abierto desde el móvil", text, null);
                return;
            }

            try { Clipboard.SetText(text); } catch { }
            _tray?.Balloon("Copiado al portapapeles", text.Length > 120 ? text[..120] + "…" : text, null);
        });

        SystemEvents.SessionEnding += (_, e) =>
        {
            if (!s.Settings.NotifyPowerEvents) return;
            var what = e.Reason == SessionEndReasons.Logoff ? "cerrando sesión" : "apagando o reiniciando";
            s.Hub.Notify("Tu PC se está " + (e.Reason == SessionEndReasons.Logoff ? "cerrando la sesión" : "apagando") + " 🔴", $"{s.Settings.PcName} se está {what}.", "power");
            Thread.Sleep(1200);
        };

        SystemEvents.PowerModeChanged += (_, e) =>
        {
            if (!s.Settings.NotifyPowerEvents) return;
            if (e.Mode == PowerModes.Suspend)
            {
                s.Hub.Notify("Tu PC se ha suspendido 🌙", $"{s.Settings.PcName} se ha puesto en suspensión.", "power");
                Thread.Sleep(1200);
            }
            else if (e.Mode == PowerModes.Resume)
            {
                _announcedOn = false; // al volver, avisa otra vez cuando reconecte
                Task.Delay(4000).ContinueWith(_ =>
                {
                    if (s.Remote.Connected && !_announcedOn)
                    {
                        _announcedOn = true;
                        s.Hub.Notify("Tu PC ha despertado 🟢", $"{s.Settings.PcName} ha vuelto de la suspensión.", "power");
                    }
                });
            }
        };
    }

    public static void ApplyStartup(bool enabled)
    {
        Watchdog.Apply(enabled);
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true);
            if (key is null) return;
            var exe = Environment.ProcessPath;
            if (enabled && exe is not null) key.SetValue("control", $"\"{exe}\" --tray");
            else key.DeleteValue("control", false);
        }
        catch (Exception ex)
        {
            Log.Error("Arrancar con Windows", ex);
        }
    }

    private static void OpenFolder(string path)
    {
        try { Process.Start("explorer.exe", $"/select,\"{path}\""); } catch { }
    }

    public void ShowMain() => ShowMain(null);

    public void ShowMain(string? page)
    {
        if (_window is null) return;
        if (page is not null) _window.Navigate(page);
        _window.Show();
        if (_window.WindowState == WindowState.Minimized) _window.WindowState = WindowState.Normal;
        _window.Activate();
        _window.Topmost = true;
        _window.Topmost = false;
    }

    public void Quit()
    {
        Watchdog.MarkQuit();
        Log.Add("control cerrado con «Salir»");
        _tray?.Dispose();
        _lanBeat?.Dispose();
        _remoteBeat?.Dispose();
        Task.Run(() => Services.StopAsync()).Wait(TimeSpan.FromSeconds(3));
        _window?.AllowClose();
        Shutdown();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        _tray?.Dispose();
        _single?.Dispose();
        base.OnExit(e);
    }
}
