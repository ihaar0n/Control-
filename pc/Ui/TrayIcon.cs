using System.Windows;
using Forms = System.Windows.Forms;

namespace Control.Ui;

/// <summary>Icono junto al reloj con menú y globos de aviso.</summary>
public sealed class TrayIcon : IDisposable
{
    private readonly Forms.NotifyIcon _icon;
    private Action? _balloonClick;

    public TrayIcon(Action open, Action showQr, Action quit)
    {
        var stream = Application.GetResourceStream(new Uri("pack://application:,,,/Assets/control.ico"))!.Stream;
        _icon = new Forms.NotifyIcon
        {
            Icon = new System.Drawing.Icon(stream),
            Text = "control · mando del PC",
            Visible = true,
        };
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("Abrir control", null, (_, _) => open());
        menu.Items.Add("Mostrar QR para emparejar", null, (_, _) => showQr());
        menu.Items.Add("Soltar ratón y teclado (si se quedan pillados)", null, (_, _) =>
        {
            var n = Control.Services.InputService.ReleaseAll();
            Balloon("control", n > 0 ? "Teclas y ratón soltados." : "No había nada pillado.", null);
        });
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add("Salir (el móvil dejará de controlar el PC)", null, (_, _) => quit());
        _icon.ContextMenuStrip = menu;
        _icon.DoubleClick += (_, _) => open();
        _icon.MouseClick += (_, e) => { if (e.Button == Forms.MouseButtons.Left) open(); };
        _icon.BalloonTipClicked += (_, _) => _balloonClick?.Invoke();
    }

    public void Balloon(string title, string text, Action? onClick)
    {
        _balloonClick = onClick;
        _icon.ShowBalloonTip(4000, title, string.IsNullOrWhiteSpace(text) ? " " : text, Forms.ToolTipIcon.None);
    }

    public void Dispose()
    {
        _icon.Visible = false;
        _icon.Dispose();
    }
}
