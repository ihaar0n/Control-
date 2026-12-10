using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media.Animation;
using Control.Core;
using Control.Ui.Pages;

namespace Control.Ui;

public sealed record NavEntry(string Key, string Title, string Glyph);

public partial class MainWindow : Window
{
    private readonly MainViewModel _vm;
    private readonly Dictionary<string, Func<UserControl>> _pages;
    private readonly Dictionary<string, UserControl> _cache = [];
    private bool _allowClose;
    private bool _hintShown;

    private static readonly NavEntry[] Entries =
    [
        new("home", "Inicio", ""),
        new("pair", "Emparejar móvil", ""),
        new("launcher", "Lanzador", ""),
        new("tasks", "Tareas y descargas", ""),
        new("settings", "Ajustes", ""),
    ];

    public MainWindow(MainViewModel vm)
    {
        InitializeComponent();
        _vm = vm;
        DataContext = vm;
        _pages = new()
        {
            ["home"] = () => new HomePage(),
            ["pair"] = () => new PairPage(),
            ["launcher"] = () => new LauncherPage(),
            ["tasks"] = () => new TasksPage(),
            ["settings"] = () => new SettingsPage(),
        };
        Nav.ItemsSource = Entries;
        Nav.SelectedIndex = 0;
    }

    public void Navigate(string key)
    {
        var i = Array.FindIndex(Entries, e => e.Key == key);
        if (i >= 0) Nav.SelectedIndex = i;
    }

    private void OnNav(object sender, SelectionChangedEventArgs e)
    {
        if (Nav.SelectedItem is not NavEntry entry) return;
        if (!_cache.TryGetValue(entry.Key, out var page))
        {
            page = _pages[entry.Key]();
            page.DataContext = _vm;
            _cache[entry.Key] = page;
        }

        PageHost.Content = page;
        if (SystemParameters.ClientAreaAnimation)
        {
            var fade = new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(160)) { EasingFunction = new QuarticEase { EasingMode = EasingMode.EaseOut } };
            PageHost.BeginAnimation(OpacityProperty, fade);
        }
    }

    public void AllowClose() => _allowClose = true;

    protected override void OnClosing(CancelEventArgs e)
    {
        // Cerrar la ventana no apaga el mando: sigue en la bandeja.
        if (!_allowClose)
        {
            e.Cancel = true;
            Hide();
            if (!_hintShown)
            {
                _hintShown = true;
                Log.Add("control sigue funcionando junto al reloj. Para salir: clic derecho en el icono › Salir.");
            }
        }

        base.OnClosing(e);
    }
}
