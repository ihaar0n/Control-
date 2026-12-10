using System.Collections.Concurrent;
using System.Runtime.InteropServices;

namespace Control.Services;

/// <summary>Icono de un programa o acceso directo como PNG en base64 (48 px), con caché.</summary>
public static class ShellIcons
{
    private static readonly ConcurrentDictionary<string, string?> Cache = new(StringComparer.OrdinalIgnoreCase);

    public static string? Png(string? path) =>
        string.IsNullOrWhiteSpace(path) ? null : Cache.GetOrAdd(path, Extract);

    private static string? Extract(string path)
    {
        IntPtr hIcon = IntPtr.Zero;
        try
        {
            var info = new Native.SHFILEINFO();
            Native.SHGetFileInfo(path, 0, ref info, (uint)Marshal.SizeOf(info), Native.SHGFI_SYSICONINDEX);
            var iid = typeof(Native.IImageList).GUID;
            // 2 = SHIL_EXTRALARGE (48 px)
            if (Native.SHGetImageList(2, ref iid, out var list) != 0) return Fallback(path);
            // 1 = ILD_TRANSPARENT
            list.GetIcon(info.iIcon, 1, ref hIcon);
            if (hIcon == IntPtr.Zero) return Fallback(path);
            using var icon = System.Drawing.Icon.FromHandle(hIcon);
            using var bmp = icon.ToBitmap();
            using var ms = new MemoryStream();
            bmp.Save(ms, System.Drawing.Imaging.ImageFormat.Png);
            return Convert.ToBase64String(ms.ToArray());
        }
        catch
        {
            return Fallback(path);
        }
        finally
        {
            if (hIcon != IntPtr.Zero) Native.DestroyIcon(hIcon);
        }
    }

    private static string? Fallback(string path)
    {
        try
        {
            if (!File.Exists(path)) return null;
            using var icon = System.Drawing.Icon.ExtractAssociatedIcon(path);
            if (icon is null) return null;
            using var bmp = icon.ToBitmap();
            using var ms = new MemoryStream();
            bmp.Save(ms, System.Drawing.Imaging.ImageFormat.Png);
            return Convert.ToBase64String(ms.ToArray());
        }
        catch
        {
            return null;
        }
    }
}
