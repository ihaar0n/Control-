using Control.Services;

namespace Control.Core;

/// <summary>Reúne todas las piezas del programa del PC.</summary>
public sealed class Host
{
    public Settings Settings { get; } = Settings.Load();
    public Envelope Envelope { get; private set; }
    public SystemStatus Status { get; } = new();
    public AudioService Audio { get; } = new();
    public AppCatalog Apps { get; }
    public TaskMonitor Tasks { get; }
    public FileReceiver Files { get; }
    public Scheduler Scheduler { get; }
    public Hardware Hardware { get; } = new();
    public ClipboardSync Clipboard { get; } = new();
    public Security Security { get; }
    public CommandRouter Router { get; }
    public EventHub Hub { get; private set; }
    public LanServer Lan { get; private set; }
    public SupabaseBridge Remote { get; private set; }

    public event Action? Restarted;

    /// <summary>Cambios de la conexión remota (sigue funcionando tras reiniciar el puente).</summary>
    public event Action? RemoteStateChanged;

    public Host()
    {
        Envelope = new Envelope(Settings.SecretBytes);
        Apps = new AppCatalog(Settings);
        Tasks = new TaskMonitor(Settings);
        Files = new FileReceiver(Settings);
        Scheduler = new Scheduler(Settings);
        Router = new CommandRouter(Settings, Status, Audio, Apps, Tasks, Files, Scheduler, Hardware);
        Security = new Security(Settings);
        Router.Security = Security;
        Hub = new EventHub(Envelope);
        Lan = new LanServer(Settings, Envelope, Router, Hub, Files);
        Remote = new SupabaseBridge(Settings, Envelope, Router);
        Hub.Remote = Remote;
        Remote.StateChanged += () => RemoteStateChanged?.Invoke();
    }

    public async Task StartAsync()
    {
        _ = Task.Run(Apps.SeedFavorites);
        await Lan.StartAsync();
        Remote.Start();
    }

    /// <summary>Vuelve a arrancar servidor y puente (tras cambiar puerto, Supabase o la clave).</summary>
    public async Task RestartAsync()
    {
        await Lan.DisposeAsync();
        await Remote.DisposeAsync();
        Envelope = new Envelope(Settings.SecretBytes);
        var hub = new EventHub(Envelope);
        Hub = hub;
        Lan = new LanServer(Settings, Envelope, Router, hub, Files);
        Remote = new SupabaseBridge(Settings, Envelope, Router);
        hub.Remote = Remote;
        Remote.StateChanged += () => RemoteStateChanged?.Invoke();
        await Lan.StartAsync();
        Remote.Start();
        Restarted?.Invoke();
    }

    public async Task StopAsync()
    {
        await Lan.DisposeAsync();
        await Remote.DisposeAsync();
        Tasks.Dispose();
        Status.Dispose();
        Scheduler.Dispose();
        Hardware.Dispose();
        Security.Dispose();
    }
}
