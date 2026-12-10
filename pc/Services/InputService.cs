using System.Runtime.InteropServices;
using Control.Core;

namespace Control.Services;

/// <summary>Ratón y teclado del PC desde el móvil (SendInput, como un ratón/teclado de verdad).</summary>
public static class InputService
{
    [StructLayout(LayoutKind.Sequential)]
    private struct MOUSEINPUT { public int dx; public int dy; public uint mouseData; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }

    [StructLayout(LayoutKind.Sequential)]
    private struct KEYBDINPUT { public ushort wVk; public ushort wScan; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }

    [StructLayout(LayoutKind.Sequential)]
    private struct HARDWAREINPUT { public uint uMsg; public ushort wParamL; public ushort wParamH; }

    [StructLayout(LayoutKind.Explicit)]
    private struct InputUnion
    {
        [FieldOffset(0)] public MOUSEINPUT mi;
        [FieldOffset(0)] public KEYBDINPUT ki;
        [FieldOffset(0)] public HARDWAREINPUT hi;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct INPUT { public uint type; public InputUnion u; }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint SendInput(uint count, INPUT[] inputs, int size);

    private const uint MOUSE = 0, KEYBOARD = 1;
    private const uint MOVE = 0x0001, LDOWN = 0x0002, LUP = 0x0004, RDOWN = 0x0008, RUP = 0x0010, MDOWN = 0x0020, MUP = 0x0040, WHEEL = 0x0800, HWHEEL = 0x01000, ABSOLUTE = 0x8000, VIRTUALDESK = 0x4000;
    private const uint KEYUP = 0x0002, UNICODE = 0x0004, EXTENDED = 0x0001;

    /// <summary>Última vez que el móvil movió el ratón o pulsó teclas (la alarma lo ignora).</summary>
    public static DateTime LastInjected { get; private set; }

    [DllImport("user32.dll")]
    private static extern short GetAsyncKeyState(int vk);

    private static bool IsDown(int vk) => (GetAsyncKeyState(vk) & 0x8000) != 0;

    // Teclas que, si se quedan «pulsadas», dejan el PC inservible (Ctrl, Alt, Shift, Windows).
    private static readonly ushort[] Modifiers = [0x10, 0x11, 0x12, 0x5B, 0x5C, 0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5];
    private static readonly object Gate = new();
    private static bool _held;
    private static DateTime _heldTouch;
    private static DateTime _comboAt;
    private static ushort[] _comboMods = [];
    private static readonly System.Threading.Timer Guard = new(_ => Watch(), null, 1000, 1000);

    private static void Send(params INPUT[] inputs)
    {
        if (inputs.Length == 0) return;
        _ = Guard; // arranca el vigilante
        LastInjected = DateTime.Now;
        var sent = SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<INPUT>());
        if (sent < inputs.Length)
        {
            // Windows cortó la orden a medias (p. ej. se abrió una ventana de administrador):
            // suelta todo para que no se quede ninguna tecla ni botón pulsado.
            ReleaseAll();
            throw new InvalidOperationException("Windows no ha aceptado la orden (puede que haya una ventana de administrador o el PC esté bloqueado).");
        }
    }

    private static void SendQuiet(INPUT[] inputs)
    {
        if (inputs.Length > 0) SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<INPUT>());
    }

    /// <summary>Suelta cualquier tecla especial o botón del ratón que se haya quedado pulsado.</summary>
    public static int ReleaseAll()
    {
        lock (Gate)
        {
            var list = new List<INPUT>();
            foreach (var vk in Modifiers)
                if (IsDown(vk)) list.Add(Key(vk, true, vk is 0x5B or 0x5C or 0xA3 or 0xA5));
            if (_held || IsDown(0x01)) list.Add(Mouse(LUP));
            if (IsDown(0x02)) list.Add(Mouse(RUP));
            if (IsDown(0x04)) list.Add(Mouse(MUP));
            _held = false;
            _comboMods = [];
            SendQuiet([.. list]);
            return list.Count;
        }
    }

    /// <summary>Cada segundo: si el móvil dejó el botón pulsado o una tecla especial enganchada, la suelta.</summary>
    private static void Watch()
    {
        try
        {
            lock (Gate)
            {
                if (_held && DateTime.Now - _heldTouch > TimeSpan.FromSeconds(4))
                {
                    _held = false;
                    SendQuiet([Mouse(LUP)]);
                    Log.Add("Se soltó el clic del ratón que el móvil dejó pulsado", "warn");
                }

                if (_comboMods.Length > 0)
                {
                    if (DateTime.Now - _comboAt > TimeSpan.FromSeconds(60)) { _comboMods = []; return; }
                    var stuck = _comboMods.Where(vk => IsDown(vk)).ToArray();
                    if (stuck.Length > 0 && DateTime.Now - _comboAt > TimeSpan.FromMilliseconds(600))
                        SendQuiet([.. stuck.Select(vk => Key(vk, true, vk is 0x5B or 0x5C))]);
                }
            }
        }
        catch
        {
            // el vigilante nunca debe tumbar el programa
        }
    }

    private static INPUT Mouse(uint flags, int dx = 0, int dy = 0, uint data = 0) =>
        new() { type = MOUSE, u = new InputUnion { mi = new MOUSEINPUT { dx = dx, dy = dy, dwFlags = flags, mouseData = data } } };

    private static INPUT Key(ushort vk, bool up, bool extended = false) =>
        new() { type = KEYBOARD, u = new InputUnion { ki = new KEYBDINPUT { wVk = vk, dwFlags = (up ? KEYUP : 0) | (extended ? EXTENDED : 0) } } };

    private static INPUT Char(char c, bool up) =>
        new() { type = KEYBOARD, u = new InputUnion { ki = new KEYBDINPUT { wScan = c, dwFlags = UNICODE | (up ? KEYUP : 0) } } };

    /// <summary>Mueve el ratón en píxeles relativos (modo touchpad).</summary>
    public static void MoveBy(int dx, int dy)
    {
        _heldTouch = DateTime.Now;
        Send(Mouse(MOVE, dx, dy));
    }

    /// <summary>Lleva el ratón a una posición (0–1 en cada eje) del monitor indicado.</summary>
    public static void MoveTo(double fx, double fy, int screen = 0)
    {
        var b = ScreenService.BoundsOf(screen);
        var vs = System.Windows.Forms.SystemInformation.VirtualScreen;
        var px = b.Left + Math.Clamp(fx, 0, 1) * (b.Width - 1);
        var py = b.Top + Math.Clamp(fy, 0, 1) * (b.Height - 1);
        var x = (int)Math.Round((px - vs.Left) * 65535.0 / Math.Max(1, vs.Width - 1));
        var y = (int)Math.Round((py - vs.Top) * 65535.0 / Math.Max(1, vs.Height - 1));
        _heldTouch = DateTime.Now;
        Send(Mouse(MOVE | ABSOLUTE | VIRTUALDESK, x, y));
    }

    public static void Click(string button, bool twice)
    {
        var (down, up) = button switch
        {
            "right" => (RDOWN, RUP),
            "middle" => (MDOWN, MUP),
            _ => (LDOWN, LUP),
        };
        var list = new List<INPUT> { Mouse(down), Mouse(up) };
        if (twice) list.AddRange([Mouse(down), Mouse(up)]);
        Send([.. list]);
    }

    /// <summary>Mantener o soltar el botón izquierdo (para arrastrar).</summary>
    public static void Hold(bool down)
    {
        lock (Gate)
        {
            _held = down;
            _heldTouch = DateTime.Now;
        }

        Send(Mouse(down ? LDOWN : LUP));
    }

    public static void Scroll(int notchesY, int notchesX)
    {
        var list = new List<INPUT>();
        if (notchesY != 0) list.Add(Mouse(WHEEL, data: unchecked((uint)(notchesY * 120))));
        if (notchesX != 0) list.Add(Mouse(HWHEEL, data: unchecked((uint)(notchesX * 120))));
        Send([.. list]);
    }

    /// <summary>Escribe texto tal cual (acentos, ñ y emojis incluidos).</summary>
    public static void Type(string text)
    {
        var list = new List<INPUT>();
        foreach (var c in text.Replace("\r\n", "\n"))
        {
            if (c == '\n')
            {
                list.Add(Key(0x0D, false));
                list.Add(Key(0x0D, true));
                continue;
            }

            list.Add(Char(c, false));
            list.Add(Char(c, true));
        }

        Send([.. list]);
    }

    private static readonly Dictionary<string, (ushort vk, bool ext)> Keys = new(StringComparer.OrdinalIgnoreCase)
    {
        ["ctrl"] = (0x11, false), ["alt"] = (0x12, false), ["shift"] = (0x10, false), ["win"] = (0x5B, true),
        ["enter"] = (0x0D, false), ["esc"] = (0x1B, false), ["tab"] = (0x09, false), ["space"] = (0x20, false),
        ["backspace"] = (0x08, false), ["delete"] = (0x2E, true), ["insert"] = (0x2D, true),
        ["home"] = (0x24, true), ["end"] = (0x23, true), ["pageup"] = (0x21, true), ["pagedown"] = (0x22, true),
        ["left"] = (0x25, true), ["up"] = (0x26, true), ["right"] = (0x27, true), ["down"] = (0x28, true),
        ["printscreen"] = (0x2C, true), ["capslock"] = (0x14, false),
        ["volup"] = (0xAF, true), ["voldown"] = (0xAE, true), ["mute"] = (0xAD, true),
        ["playpause"] = (0xB3, true), ["next"] = (0xB0, true), ["prev"] = (0xB1, true),
    };

    /// <summary>Pulsa una tecla o combinación: "enter", "ctrl+c", "alt+tab", "win+d", "f5", "ctrl+shift+esc".</summary>
    public static void Combo(string combo)
    {
        if (combo.Replace(" ", "").Equals("ctrl+shift+esc", StringComparison.OrdinalIgnoreCase))
        {
            // El Administrador de tareas es una ventana de administrador: si se abre con teclas,
            // Windows no deja soltarlas luego y Ctrl+Shift se quedan pillados. Se abre directamente.
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("taskmgr.exe") { UseShellExecute = true });
            LastInjected = DateTime.Now;
            return;
        }

        var parts = combo.Split('+', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (parts.Length == 0) throw new InvalidOperationException("Tecla vacía.");
        var keys = new List<(ushort vk, bool ext)>();
        foreach (var p in parts)
        {
            if (Keys.TryGetValue(p, out var k)) keys.Add(k);
            else if (p.Length > 1 && (p[0] == 'f' || p[0] == 'F') && int.TryParse(p[1..], out var n) && n is >= 1 and <= 24) keys.Add(((ushort)(0x6F + n), false));
            else if (p.Length == 1 && char.IsLetterOrDigit(p[0])) keys.Add((char.ToUpperInvariant(p[0]), false));
            else throw new InvalidOperationException($"No conozco la tecla «{p}».");
        }

        var list = new List<INPUT>();
        foreach (var (vk, ext) in keys) list.Add(Key(vk, false, ext));
        for (var i = keys.Count - 1; i >= 0; i--) list.Add(Key(keys[i].vk, true, keys[i].ext));
        var mods = keys.Select(k => k.vk).Where(vk => Modifiers.Contains(vk)).ToArray();
        if (mods.Length > 0)
        {
            lock (Gate)
            {
                _comboMods = mods;
                _comboAt = DateTime.Now;
            }
        }

        Send([.. list]);
    }
}
