using System.Collections.ObjectModel;
using System.IO;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Control.Core;
using Control.Services;
using QRCoder;

namespace Control.Ui;

public sealed class FavoriteItem
{
    public string Id { get; init; } = "";
    public string Name { get; init; } = "";
    public ImageSource? Icon { get; init; }
}

public sealed class ProcessItem
{
    public string Name { get; init; } = "";
    public string Title { get; init; } = "";
    public string Display => string.IsNullOrWhiteSpace(Title) ? Name : $"{Name} — {Title}";
}

public sealed class MainViewModel : Observable
{
    private readonly Host _host;
    private readonly DispatcherTimer _timer;

    public MainViewModel(Host host)
    {
        _host = host;
        LoadSettingsFields();
        RefreshQr();
        RefreshFavorites();
        RefreshTasks();

        _host.Apps.FavoritesChanged += () => Application.Current.Dispatcher.BeginInvoke(RefreshFavorites);
        _host.Tasks.Changed += () => Application.Current.Dispatcher.BeginInvoke(RefreshTasks);
        _host.RemoteStateChanged += () => Application.Current.Dispatcher.BeginInvoke(RefreshStatus);
        _host.Router.Contact += () => Application.Current.Dispatcher.BeginInvoke(RefreshStatus);

        _timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        _timer.Tick += (_, _) => RefreshStatus();
        _timer.Start();
        RefreshStatus();

        SaveSettingsCommand = new Command(async () => await SaveSettings());
        NewPairingCommand = new Command(() => ConfirmNewPairing = true);
        ConfirmNewPairingCommand = new Command(async () => await NewPairing());
        CancelNewPairingCommand = new Command(() => ConfirmNewPairing = false);
        CopyPairCommand = new Command(() => { try { Clipboard.SetText(PairText); Toast("Código copiado"); } catch { } });
        RemoveFavoriteCommand = new Command(p => { if (p is string id) _host.Apps.RemoveFavorite(id); });
        UpFavoriteCommand = new Command(p => { if (p is string id) _host.Apps.MoveFavorite(id, -1); });
        DownFavoriteCommand = new Command(p => { if (p is string id) _host.Apps.MoveFavorite(id, 1); });
        AddAppCommand = new Command(p => { if (p is AppEntry a) _host.Apps.AddFavorite(a.Name, a.Path); });
        BrowseAppCommand = new Command(BrowseApp);
        RescanAppsCommand = new Command(() => { _host.Apps.Refresh(); Raise(nameof(FilteredApps)); });
        AddFolderCommand = new Command(AddFolder);
        RemoveFolderCommand = new Command(p => { if (p is string f) { _host.Settings.WatchFolders.Remove(f); _host.Settings.Save(); WatchFolders.Remove(f); } });
        BrowseReceiveCommand = new Command(BrowseReceive);
        OpenReceiveCommand = new Command(() => { try { Directory.CreateDirectory(ReceiveFolder); System.Diagnostics.Process.Start("explorer.exe", ReceiveFolder); } catch { } });
        LoadProcessesCommand = new Command(LoadProcesses);
        WatchExitCommand = new Command(() => Watch("exit"));
        WatchIdleCommand = new Command(() => Watch("idle"));
        RemoveTaskCommand = new Command(p => { if (p is string id) _host.Tasks.Remove(id); });
        ClearTasksCommand = new Command(() => _host.Tasks.ClearFinished());
        TestNotifyCommand = new Command(() =>
        {
            _host.Hub.Notify("Prueba de aviso 🔔", "Si ves esto en el móvil, los avisos funcionan.", "info");
            Toast(_host.Remote.Connected || _host.Hub.LanClients > 0 ? "Aviso enviado al móvil" : "No hay ningún móvil conectado ahora mismo");
        });
    }

    // ── Estado (Inicio) ─────────────────────────────────────────
    private string _serverText = "", _remoteText = "", _phoneText = "", _awakeText = "", _cpuText = "–", _ramText = "–", _ramDetail = "";
    private bool _serverOk, _remoteOk, _phoneOk;
    private IReadOnlyList<double?> _cpuHistory = [];

    public string ServerText { get => _serverText; set => Set(ref _serverText, value); }
    public bool ServerOk { get => _serverOk; set => Set(ref _serverOk, value); }
    public string RemoteText { get => _remoteText; set => Set(ref _remoteText, value); }
    public bool RemoteOk { get => _remoteOk; set => Set(ref _remoteOk, value); }
    public string PhoneText { get => _phoneText; set => Set(ref _phoneText, value); }
    public bool PhoneOk { get => _phoneOk; set => Set(ref _phoneOk, value); }
    public string AwakeText { get => _awakeText; set => Set(ref _awakeText, value); }
    public string CpuText { get => _cpuText; set => Set(ref _cpuText, value); }
    public string RamText { get => _ramText; set => Set(ref _ramText, value); }
    public string RamDetail { get => _ramDetail; set => Set(ref _ramDetail, value); }
    public IReadOnlyList<double?> CpuHistory { get => _cpuHistory; set => Set(ref _cpuHistory, value); }
    public ObservableCollection<LogEntry> Activity => Log.Recent;
    public string PcName => _host.Settings.PcName;

    private void RefreshStatus()
    {
        var ips = Network.LanAddresses();
        ServerOk = _host.Lan.Running;
        ServerText = _host.Lan.Running
            ? (ips.Count > 0 ? $"{ips[0]}:{_host.Settings.Port}" : $"Puerto {_host.Settings.Port} (sin red local)")
            : _host.Lan.Error ?? "Detenido";
        RemoteOk = _host.Remote.Connected;
        RemoteText = _host.Settings.HasSupabase ? _host.Remote.State : "Sin configurar · ve a Ajustes";
        var last = _host.Router.LastContact;
        PhoneOk = last != default && DateTime.Now - last < TimeSpan.FromMinutes(2) || _host.Hub.LanClients > 0;
        PhoneText = _host.Hub.LanClients > 0
            ? "Conectado por Wi-Fi ahora"
            : last == default ? "Aún no se ha conectado" : $"Hace {Format.Duration(DateTime.Now - last)} por {_host.Router.LastChannel}";
        AwakeText = Format.Duration(DateTime.Now - _host.Status.AwakeSince);
        CpuText = _host.Status.Cpu is { } c ? $"{c:0}%" : "No disponible";
        RamText = _host.Status.Ram is { } r ? $"{r:0}%" : "No disponible";
        RamDetail = _host.Status.RamTotal > 0 ? $"{Format.Bytes((long)_host.Status.RamUsed)} de {Format.Bytes((long)_host.Status.RamTotal)}" : "";
        CpuHistory = _host.Status.CpuHistory;
    }

    // ── Aviso corto dentro de la ventana ───────────────────────
    private string _toastText = "";
    private bool _toastVisible;
    private CancellationTokenSource? _toastCts;
    public string ToastText { get => _toastText; set => Set(ref _toastText, value); }
    public bool ToastVisible { get => _toastVisible; set => Set(ref _toastVisible, value); }

    public async void Toast(string text)
    {
        _toastCts?.Cancel();
        var cts = _toastCts = new CancellationTokenSource();
        ToastText = text;
        ToastVisible = true;
        try { await Task.Delay(2600, cts.Token); ToastVisible = false; } catch { }
    }

    // ── Emparejar ───────────────────────────────────────────────
    private ImageSource? _qr;
    private bool _confirmNewPairing;
    public ImageSource? Qr { get => _qr; set => Set(ref _qr, value); }
    public string PairText { get; private set; } = "";
    public bool ConfirmNewPairing { get => _confirmNewPairing; set => Set(ref _confirmNewPairing, value); }
    public bool QrHasRemote => _host.Settings.HasSupabase;

    private void RefreshQr()
    {
        var s = _host.Settings;
        var data = new JsonObject
        {
            ["n"] = s.PcName,
            ["h"] = new JsonArray(Network.LanAddresses().Select(a => (JsonNode)JsonValue.Create(a)!).ToArray()),
            ["p"] = s.Port,
            ["id"] = s.PairId,
            ["k"] = s.Secret,
            ["su"] = s.HasSupabase ? s.SupabaseUrl.TrimEnd('/') : "",
            ["sk"] = s.HasSupabase ? s.SupabaseKey : "",
        };
        PairText = "CONTROL1" + data.ToJsonString();
        using var gen = new QRCodeGenerator();
        using var code = gen.CreateQrCode(PairText, QRCodeGenerator.ECCLevel.M);
        var png = new PngByteQRCode(code).GetGraphic(8);
        var img = new BitmapImage();
        using (var ms = new MemoryStream(png))
        {
            img.BeginInit();
            img.CacheOption = BitmapCacheOption.OnLoad;
            img.StreamSource = ms;
            img.EndInit();
        }

        img.Freeze();
        Qr = img;
        Raise(nameof(PairText));
        Raise(nameof(QrHasRemote));
    }

    private async Task NewPairing()
    {
        ConfirmNewPairing = false;
        _host.Settings.NewPairing();
        _host.Settings.Save();
        await _host.RestartAsync();
        RefreshQr();
        Log.Add("Clave nueva generada: el móvil anterior ya no puede controlar el PC", "warn");
        Toast("Clave nueva lista. Escanea el QR con el móvil.");
    }

    // ── Lanzador ────────────────────────────────────────────────
    private string _appSearch = "";
    public ObservableCollection<FavoriteItem> Favorites { get; } = [];
    public string AppSearch { get => _appSearch; set { if (Set(ref _appSearch, value)) Raise(nameof(FilteredApps)); } }

    public IEnumerable<AppEntry> FilteredApps =>
        _host.Apps.All.Where(a => _appSearch.Length == 0 || a.Name.Contains(_appSearch, StringComparison.CurrentCultureIgnoreCase)).Take(200);

    private void RefreshFavorites()
    {
        Favorites.Clear();
        foreach (var f in _host.Settings.Favorites)
        {
            Favorites.Add(new FavoriteItem { Id = f.Id, Name = f.Name, Icon = ToImage(ShellIcons.Png(f.Path)) });
        }
    }

    private static ImageSource? ToImage(string? base64)
    {
        if (base64 is null) return null;
        try
        {
            var img = new BitmapImage();
            using var ms = new MemoryStream(Convert.FromBase64String(base64));
            img.BeginInit();
            img.CacheOption = BitmapCacheOption.OnLoad;
            img.StreamSource = ms;
            img.EndInit();
            img.Freeze();
            return img;
        }
        catch
        {
            return null;
        }
    }

    private void BrowseApp()
    {
        var dlg = new Microsoft.Win32.OpenFileDialog
        {
            Title = "Elige un programa para el lanzador",
            Filter = "Programas y accesos directos|*.exe;*.lnk;*.url;*.bat;*.cmd|Cualquier archivo|*.*",
        };
        if (dlg.ShowDialog() == true)
        {
            _host.Apps.AddFavorite(Path.GetFileNameWithoutExtension(dlg.FileName), dlg.FileName);
            Toast("Añadido al lanzador");
        }
    }

    // ── Tareas ──────────────────────────────────────────────────
    private ProcessItem? _selectedProcess;
    private int _idleMinutes = 2;
    public ObservableCollection<WatchedTask> Tasks { get; } = [];
    public ObservableCollection<string> WatchFolders { get; } = [];
    public ObservableCollection<ProcessItem> Processes { get; } = [];
    public ProcessItem? SelectedProcess { get => _selectedProcess; set => Set(ref _selectedProcess, value); }
    public int IdleMinutes { get => _idleMinutes; set => Set(ref _idleMinutes, Math.Clamp(value, 1, 60)); }
    public bool HasTasks => Tasks.Count > 0;

    private void RefreshTasks()
    {
        Tasks.Clear();
        foreach (var t in _host.Tasks.Tasks) Tasks.Add(t);
        Raise(nameof(HasTasks));
    }

    private void LoadProcesses()
    {
        Processes.Clear();
        foreach (var n in TaskMonitor.RunningApps())
        {
            Processes.Add(new ProcessItem { Name = n!["name"]!.GetValue<string>(), Title = n["title"]!.GetValue<string>() });
        }
    }

    private void Watch(string mode)
    {
        if (SelectedProcess is null)
        {
            Toast("Elige primero un programa de la lista");
            return;
        }

        try
        {
            _host.Tasks.WatchProcess(SelectedProcess.Name, mode, IdleMinutes);
            Toast(mode == "idle" ? "Te avisaré cuando termine de trabajar" : "Te avisaré cuando se cierre");
        }
        catch (Exception ex)
        {
            Toast(ex.Message);
        }
    }

    private void AddFolder()
    {
        var dlg = new Microsoft.Win32.OpenFolderDialog { Title = "Carpeta para vigilar descargas y archivos que crecen" };
        if (dlg.ShowDialog() != true) return;
        if (_host.Settings.WatchFolders.Contains(dlg.FolderName, StringComparer.OrdinalIgnoreCase)) return;
        _host.Settings.WatchFolders.Add(dlg.FolderName);
        _host.Settings.Save();
        WatchFolders.Add(dlg.FolderName);
    }

    // ── Ajustes ─────────────────────────────────────────────────
    private string _pcNameField = "", _supabaseUrl = "", _supabaseKey = "", _portField = "", _receiveFolder = "";
    private bool _startWithWindows, _allowPower, _notifyPower, _openLinks, _shareClip;
    public bool ShareClip { get => _shareClip; set => Set(ref _shareClip, value); }
    public string PcNameField { get => _pcNameField; set => Set(ref _pcNameField, value); }
    public string SupabaseUrl { get => _supabaseUrl; set => Set(ref _supabaseUrl, value); }
    public string SupabaseKey { get => _supabaseKey; set => Set(ref _supabaseKey, value); }
    public string PortField { get => _portField; set => Set(ref _portField, value); }
    public string ReceiveFolder { get => _receiveFolder; set => Set(ref _receiveFolder, value); }
    public bool StartWithWindows { get => _startWithWindows; set => Set(ref _startWithWindows, value); }
    public bool AllowPower { get => _allowPower; set => Set(ref _allowPower, value); }
    public bool NotifyPower { get => _notifyPower; set => Set(ref _notifyPower, value); }
    public bool OpenLinks { get => _openLinks; set => Set(ref _openLinks, value); }

    private void LoadSettingsFields()
    {
        var s = _host.Settings;
        PcNameField = s.PcName;
        SupabaseUrl = s.SupabaseUrl;
        SupabaseKey = s.SupabaseKey;
        PortField = s.Port.ToString();
        ReceiveFolder = s.ReceiveFolder;
        StartWithWindows = s.StartWithWindows;
        AllowPower = s.AllowPower;
        NotifyPower = s.NotifyPowerEvents;
        OpenLinks = s.OpenLinksAutomatically;
        ShareClip = s.ShareClipboard;
        WatchFolders.Clear();
        foreach (var f in s.WatchFolders) WatchFolders.Add(f);
    }

    private async Task SaveSettings()
    {
        var s = _host.Settings;
        if (!int.TryParse(PortField, out var port) || port is < 1024 or > 65535)
        {
            Toast("El puerto debe ser un número entre 1024 y 65535");
            return;
        }

        var url = SupabaseUrl.Trim().TrimEnd('/');
        if (url.Length > 0 && !url.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
        {
            Toast("La URL de Supabase empieza por https://");
            return;
        }

        var needsRestart = port != s.Port || url != s.SupabaseUrl || SupabaseKey.Trim() != s.SupabaseKey;
        var qrChanged = needsRestart || PcNameField.Trim() != s.PcName;
        s.PcName = string.IsNullOrWhiteSpace(PcNameField) ? Environment.MachineName : PcNameField.Trim();
        s.Port = port;
        s.SupabaseUrl = url;
        s.SupabaseKey = SupabaseKey.Trim();
        s.ReceiveFolder = ReceiveFolder.Trim();
        s.StartWithWindows = StartWithWindows;
        s.AllowPower = AllowPower;
        s.NotifyPowerEvents = NotifyPower;
        s.OpenLinksAutomatically = OpenLinks;
        s.ShareClipboard = ShareClip;
        s.Save();
        App.ApplyStartup(StartWithWindows);
        if (needsRestart) await _host.RestartAsync();
        if (qrChanged) RefreshQr();
        Raise(nameof(PcName));
        RefreshStatus();
        Toast(qrChanged ? "Guardado. Vuelve a escanear el QR desde el móvil." : "Guardado");
    }

    private void BrowseReceive()
    {
        var dlg = new Microsoft.Win32.OpenFolderDialog { Title = "Carpeta donde guardar lo que mandes desde el móvil" };
        if (dlg.ShowDialog() == true) ReceiveFolder = dlg.FolderName;
    }

    // ── Comandos ────────────────────────────────────────────────
    public Command SaveSettingsCommand { get; }
    public Command NewPairingCommand { get; }
    public Command ConfirmNewPairingCommand { get; }
    public Command CancelNewPairingCommand { get; }
    public Command CopyPairCommand { get; }
    public Command RemoveFavoriteCommand { get; }
    public Command UpFavoriteCommand { get; }
    public Command DownFavoriteCommand { get; }
    public Command AddAppCommand { get; }
    public Command BrowseAppCommand { get; }
    public Command RescanAppsCommand { get; }
    public Command AddFolderCommand { get; }
    public Command RemoveFolderCommand { get; }
    public Command BrowseReceiveCommand { get; }
    public Command OpenReceiveCommand { get; }
    public Command LoadProcessesCommand { get; }
    public Command WatchExitCommand { get; }
    public Command WatchIdleCommand { get; }
    public Command RemoveTaskCommand { get; }
    public Command ClearTasksCommand { get; }
    public Command TestNotifyCommand { get; }
}
