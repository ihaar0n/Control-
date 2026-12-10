using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace Control.Services;

/// <summary>Avisa cuando cambia el texto del portapapeles del PC, y lo cambia cuando llega del móvil.</summary>
public sealed class ClipboardSync : IDisposable
{
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool AddClipboardFormatListener(IntPtr hwnd);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RemoveClipboardFormatListener(IntPtr hwnd);

    private const int WM_CLIPBOARDUPDATE = 0x031D;
    private HwndSource? _source;
    private string _last = "";
    private DateTime _ignoreUntil;

    public event Action<string>? Copied;

    /// <summary>Debe crearse en el hilo de la ventana (UI).</summary>
    public void Start()
    {
        var p = new HwndSourceParameters("control-portapapeles") { Width = 0, Height = 0, WindowStyle = 0, ParentWindow = new IntPtr(-3) }; // HWND_MESSAGE
        _source = new HwndSource(p);
        _source.AddHook(Hook);
        AddClipboardFormatListener(_source.Handle);
    }

    private IntPtr Hook(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WM_CLIPBOARDUPDATE && DateTime.Now > _ignoreUntil)
        {
            try
            {
                if (Clipboard.ContainsText())
                {
                    var t = Clipboard.GetText();
                    if (!string.IsNullOrWhiteSpace(t) && t != _last && t.Length <= 20000)
                    {
                        _last = t;
                        Copied?.Invoke(t);
                    }
                }
            }
            catch { }
        }

        return IntPtr.Zero;
    }

    /// <summary>Pone texto del móvil en el portapapeles del PC sin volver a mandarlo al móvil.</summary>
    public void Set(string text)
    {
        _last = text;
        _ignoreUntil = DateTime.Now.AddMilliseconds(800);
        for (var i = 0; i < 5; i++)
        {
            try
            {
                Clipboard.SetText(text);
                return;
            }
            catch
            {
                Thread.Sleep(60); // otro programa lo tiene abierto
            }
        }
    }

    public void Dispose()
    {
        if (_source is null) return;
        RemoveClipboardFormatListener(_source.Handle);
        _source.Dispose();
    }
}
