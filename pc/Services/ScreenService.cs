using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using Forms = System.Windows.Forms;

namespace Control.Services;

/// <summary>Captura de la pantalla principal en JPEG, reducida para que vaya rápida al móvil.</summary>
public static class ScreenService
{
    private static readonly ImageCodecInfo Jpeg = ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == ImageFormat.Jpeg.Guid);
    private static readonly object Gate = new();

    public static Rectangle Bounds => Forms.Screen.PrimaryScreen?.Bounds ?? new Rectangle(0, 0, 1920, 1080);

    /// <summary>Monitores: primero el principal.</summary>
    public static Forms.Screen[] Screens => Forms.Screen.AllScreens.OrderByDescending(s => s.Primary).ThenBy(s => s.Bounds.Left).ToArray();

    public static Rectangle BoundsOf(int index)
    {
        var all = Screens;
        return all.Length == 0 ? Bounds : all[Math.Clamp(index, 0, all.Length - 1)].Bounds;
    }

    public static System.Text.Json.Nodes.JsonArray List() => new(Screens.Select((s, i) => (System.Text.Json.Nodes.JsonNode)new System.Text.Json.Nodes.JsonObject
    {
        ["i"] = i,
        ["name"] = s.Primary ? $"Principal ({s.Bounds.Width}×{s.Bounds.Height})" : $"Monitor {i + 1} ({s.Bounds.Width}×{s.Bounds.Height})",
        ["w"] = s.Bounds.Width,
        ["h"] = s.Bounds.Height,
        ["primary"] = s.Primary,
    }).ToArray());

    /// <summary>Huella corta de una imagen, para no mandar otra igual.</summary>
    public static string Hash(byte[] data) => Convert.ToHexString(System.Security.Cryptography.SHA1.HashData(data))[..12];

    /// <returns>JPEG y tamaño real de la pantalla.</returns>
    /// <param name="maxBytes">Si es mayor que 0, baja la calidad (y si hace falta el tamaño) hasta que quepa.</param>
    public static (byte[] jpeg, int width, int height) Capture(int maxWidth, int quality, int screen = 0, int maxBytes = 0)
    {
        var r = CaptureEx(maxWidth, quality, screen, maxBytes, null);
        return (r.jpeg!, r.width, r.height);
    }

    // Miniaturas en gris de las últimas capturas, para saber si la pantalla ha cambiado «de verdad»
    // (el parpadeo del cursor de texto o el reloj no cuentan).
    private const int TW = 160, TH = 90;

    /// <summary>Mayor diferencia entre la última captura y la que se comparó (para diagnóstico).</summary>
    public static int LastDiff { get; private set; } = -1;
    private static readonly Dictionary<string, byte[]> Thumbs = [];
    private static readonly Queue<string> ThumbOrder = new();

    /// <summary>Como <see cref="Capture"/>, pero si se pasa la huella de la última imagen y la pantalla
    /// está prácticamente igual, devuelve same=true y no codifica nada.</summary>
    public static (byte[]? jpeg, int width, int height, string hash, bool same) CaptureEx(int maxWidth, int quality, int screen, int maxBytes, string? last)
    {
        lock (Gate)
        {
            if (Native.IsLocked()) throw new InvalidOperationException("El PC está bloqueado: la pantalla no se puede ver hasta que lo desbloquees.");
            var b = BoundsOf(screen);
            using var full = new Bitmap(b.Width, b.Height, PixelFormat.Format24bppRgb);
            using (var g = Graphics.FromImage(full))
            {
                g.CopyFromScreen(b.Left, b.Top, 0, 0, b.Size, CopyPixelOperation.SourceCopy);
                DrawCursor(g, b);
            }

            var thumb = Thumb(full);
            LastDiff = -1;
            if (last != null && Thumbs.TryGetValue(last, out var prev))
            {
                LastDiff = ChangedCells(prev, thumb);
                if (LastDiff == 0) return (null, b.Width, b.Height, last, true);
            }

            maxWidth = Math.Clamp(maxWidth, 240, 3840);
            quality = Math.Clamp(quality, 20, 95);
            var scale = Math.Min(1.0, (double)maxWidth / b.Width);
            while (true)
            {
                var jpeg = Encode(full, scale, quality);
                if (maxBytes <= 0 || jpeg.Length <= maxBytes || (quality <= 30 && scale <= 0.25))
                {
                    var hash = Hash(jpeg);
                    if (!Thumbs.ContainsKey(hash))
                    {
                        Thumbs[hash] = thumb;
                        ThumbOrder.Enqueue(hash);
                        while (ThumbOrder.Count > 16) Thumbs.Remove(ThumbOrder.Dequeue());
                    }

                    return (jpeg, b.Width, b.Height, hash, false);
                }

                // Demasiado grande para mandarlo por Internet: primero menos calidad, luego más pequeña.
                if (quality > 40) quality -= 12;
                else scale *= 0.8;
            }
        }
    }

    internal static byte[] Thumb(Bitmap full)
    {
        using var t = new Bitmap(TW, TH, PixelFormat.Format24bppRgb);
        using (var g = Graphics.FromImage(t))
        {
            g.InterpolationMode = InterpolationMode.HighQualityBilinear;
            g.DrawImage(full, new Rectangle(0, 0, TW, TH));
        }

        var data = t.LockBits(new Rectangle(0, 0, TW, TH), ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
        try
        {
            var raw = new byte[data.Stride * TH];
            Marshal.Copy(data.Scan0, raw, 0, raw.Length);
            var gray = new byte[TW * TH];
            for (var y = 0; y < TH; y++)
                for (var x = 0; x < TW; x++)
                {
                    var i = y * data.Stride + x * 3;
                    gray[y * TW + x] = (byte)((raw[i] * 29 + raw[i + 1] * 150 + raw[i + 2] * 77) >> 8);
                }

            return gray;
        }
        finally
        {
            t.UnlockBits(data);
        }
    }

    /// <summary>Iguales salvo cambios minúsculos (un cursor de texto que parpadea cambia muy poco una casilla).</summary>
    /// <summary>Cuántas casillas (de 160×90) han cambiado de verdad. 0 = pantalla igual.</summary>
    internal static int ChangedCells(byte[] a, byte[] b, int threshold = 20)
    {
        if (a.Length != b.Length) return a.Length;
        var n = 0;
        for (var i = 0; i < a.Length; i++)
            if (Math.Abs(a[i] - b[i]) > threshold) n++;
        return n;
    }

    internal static int MaxDiff(byte[] a, byte[] b)
    {
        var m = 0;
        for (var i = 0; i < a.Length; i++) m = Math.Max(m, Math.Abs(a[i] - b[i]));
        return m;
    }

    internal static byte[] Encode(Bitmap full, double scale, int quality)
    {
        using var ms = new MemoryStream();
        using var p = new EncoderParameters(1);
        p.Param[0] = new EncoderParameter(Encoder.Quality, (long)quality);
        if (scale >= 0.999)
        {
            full.Save(ms, Jpeg, p);
            return ms.ToArray();
        }

        var w = Math.Max(1, (int)(full.Width * scale));
        var h = Math.Max(1, (int)(full.Height * scale));
        using var small = new Bitmap(w, h, PixelFormat.Format24bppRgb);
        using (var g2 = Graphics.FromImage(small))
        {
            // Reducción de buena calidad: el texto se lee mejor que con el escalado normal.
            g2.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g2.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g2.CompositingQuality = CompositingQuality.HighSpeed;
            using var attrs = new ImageAttributes();
            attrs.SetWrapMode(WrapMode.TileFlipXY);
            g2.DrawImage(full, new Rectangle(0, 0, w, h), 0, 0, full.Width, full.Height, GraphicsUnit.Pixel, attrs);
        }

        small.Save(ms, Jpeg, p);
        return ms.ToArray();
    }

    /// <summary>JPEG de como mucho <paramref name="maxWidth"/> px; si <paramref name="maxBytes"/> &gt; 0, baja calidad y tamaño hasta que quepa.</summary>
    internal static (byte[] data, int width, int height) EncodeCapped(Bitmap full, int maxWidth, int quality, int maxBytes)
    {
        maxWidth = Math.Clamp(maxWidth, 240, 3840);
        quality = Math.Clamp(quality, 20, 95);
        var scale = Math.Min(1.0, (double)maxWidth / full.Width);
        while (true)
        {
            var jpeg = Encode(full, scale, quality);
            if (maxBytes <= 0 || jpeg.Length <= maxBytes || (quality <= 30 && scale <= 0.25))
                return (jpeg, Math.Max(1, (int)(full.Width * Math.Min(1, scale))), Math.Max(1, (int)(full.Height * Math.Min(1, scale))));
            if (quality > 40) quality -= 12;
            else scale *= 0.8;
        }
    }

    /// <summary>PNG (sin pérdida: el texto se ve perfecto). Solo para la imagen nítida por Wi-Fi.</summary>
    internal static (byte[] data, int width, int height) EncodePng(Bitmap full, int maxWidth)
    {
        using var ms = new MemoryStream();
        if (full.Width <= maxWidth)
        {
            full.Save(ms, ImageFormat.Png);
            return (ms.ToArray(), full.Width, full.Height);
        }

        var scale = (double)maxWidth / full.Width;
        var w = Math.Max(1, (int)(full.Width * scale));
        var h = Math.Max(1, (int)(full.Height * scale));
        using var small = new Bitmap(w, h, PixelFormat.Format24bppRgb);
        using (var g2 = Graphics.FromImage(small))
        {
            g2.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g2.PixelOffsetMode = PixelOffsetMode.HighQuality;
            using var attrs = new ImageAttributes();
            attrs.SetWrapMode(WrapMode.TileFlipXY);
            g2.DrawImage(full, new Rectangle(0, 0, w, h), 0, 0, full.Width, full.Height, GraphicsUnit.Pixel, attrs);
        }

        small.Save(ms, ImageFormat.Png);
        return (ms.ToArray(), w, h);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int X; public int Y; }

    [StructLayout(LayoutKind.Sequential)]
    private struct CURSORINFO { public int cbSize; public int flags; public IntPtr hCursor; public POINT pt; }

    [StructLayout(LayoutKind.Sequential)]
    private struct ICONINFO { public int fIcon; public int xHotspot; public int yHotspot; public IntPtr hbmMask; public IntPtr hbmColor; }

    [DllImport("user32.dll")]
    private static extern bool GetCursorInfo(ref CURSORINFO ci);

    [DllImport("user32.dll")]
    private static extern bool GetIconInfo(IntPtr icon, out ICONINFO info);

    [DllImport("user32.dll")]
    private static extern bool DrawIconEx(IntPtr hdc, int x, int y, IntPtr icon, int cx, int cy, int step, IntPtr brush, int flags);

    [DllImport("gdi32.dll")]
    private static extern bool DeleteObject(IntPtr obj);

    /// <summary>El puntero no sale en las capturas de Windows: se dibuja el de verdad, con un halo para verlo en el móvil.</summary>
    internal static void DrawCursor(Graphics g, Rectangle b)
    {
        var pos = Forms.Cursor.Position;
        if (!b.Contains(pos)) return;
        var x = pos.X - b.Left;
        var y = pos.Y - b.Top;
        var r = Math.Max(9, b.Width / 180);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        using (var fill = new SolidBrush(Color.FromArgb(90, 47, 123, 255)))
            g.FillEllipse(fill, x - r, y - r, r * 2, r * 2);

        try
        {
            var ci = new CURSORINFO { cbSize = Marshal.SizeOf<CURSORINFO>() };
            if (!GetCursorInfo(ref ci) || (ci.flags & 1) == 0 || ci.hCursor == IntPtr.Zero)
            {
                // Puntero oculto (p. ej. en un juego): solo el círculo.
                using var pen = new Pen(Color.White, Math.Max(2, r / 4f));
                g.DrawEllipse(pen, x - r, y - r, r * 2, r * 2);
                return;
            }

            var hx = 0;
            var hy = 0;
            if (GetIconInfo(ci.hCursor, out var ii))
            {
                hx = ii.xHotspot;
                hy = ii.yHotspot;
                if (ii.hbmMask != IntPtr.Zero) DeleteObject(ii.hbmMask);
                if (ii.hbmColor != IntPtr.Zero) DeleteObject(ii.hbmColor);
            }

            var hdc = g.GetHdc();
            try
            {
                DrawIconEx(hdc, x - hx, y - hy, ci.hCursor, 0, 0, 0, IntPtr.Zero, 3); // DI_NORMAL
            }
            finally
            {
                g.ReleaseHdc(hdc);
            }
        }
        catch
        {
            // si falla, queda el círculo
        }
    }
}
