using System.Diagnostics;
using System.Text.Json.Nodes;

namespace Control.Services;

/// <summary>Explorar las carpetas del PC y leer archivos para bajarlos al móvil.</summary>
public static class FileBrowser
{
    public const int ChunkSize = 96 * 1024;
    public const long RemoteLimit = 10 * 1024 * 1024;

    public static JsonArray Roots()
    {
        var list = new JsonArray();
        void Add(string name, string? path, string icon)
        {
            if (!string.IsNullOrEmpty(path) && Directory.Exists(path)) list.Add(new JsonObject { ["name"] = name, ["path"] = path, ["icon"] = icon });
        }

        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        Add("Escritorio", Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "desktop");
        Add("Descargas", Path.Combine(home, "Downloads"), "download");
        Add("Documentos", Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "doc");
        Add("Imágenes", Environment.GetFolderPath(Environment.SpecialFolder.MyPictures), "image");
        Add("Vídeos", Environment.GetFolderPath(Environment.SpecialFolder.MyVideos), "video");
        Add("Música", Environment.GetFolderPath(Environment.SpecialFolder.MyMusic), "music");
        foreach (var d in DriveInfo.GetDrives())
        {
            try
            {
                if (!d.IsReady) continue;
                var label = string.IsNullOrWhiteSpace(d.VolumeLabel) ? "Disco" : d.VolumeLabel;
                list.Add(new JsonObject
                {
                    ["name"] = $"{label} ({d.Name.TrimEnd('\\')})",
                    ["path"] = d.RootDirectory.FullName,
                    ["icon"] = "drive",
                    ["free"] = d.AvailableFreeSpace,
                    ["total"] = d.TotalSize,
                });
            }
            catch { }
        }

        return list;
    }

    public static JsonObject List(string path)
    {
        var dir = new DirectoryInfo(path);
        if (!dir.Exists) throw new InvalidOperationException("Esa carpeta ya no existe.");
        var items = new JsonArray();
        var opts = new EnumerationOptions { IgnoreInaccessible = true, AttributesToSkip = FileAttributes.System | FileAttributes.Hidden };
        try
        {
            foreach (var d in dir.EnumerateDirectories("*", opts).OrderBy(x => x.Name, StringComparer.CurrentCultureIgnoreCase).Take(1500))
            {
                items.Add(new JsonObject { ["name"] = d.Name, ["dir"] = true, ["mtime"] = new DateTimeOffset(d.LastWriteTime).ToUnixTimeMilliseconds() });
            }

            foreach (var f in dir.EnumerateFiles("*", opts).OrderByDescending(x => x.LastWriteTime).Take(2500))
            {
                items.Add(new JsonObject { ["name"] = f.Name, ["dir"] = false, ["size"] = f.Length, ["mtime"] = new DateTimeOffset(f.LastWriteTime).ToUnixTimeMilliseconds() });
            }
        }
        catch (UnauthorizedAccessException)
        {
            throw new InvalidOperationException("Windows no deja abrir esa carpeta.");
        }

        return new JsonObject { ["path"] = dir.FullName, ["parent"] = dir.Parent?.FullName, ["items"] = items };
    }

    public static FileInfo Check(string path)
    {
        var f = new FileInfo(path);
        if (!f.Exists) throw new InvalidOperationException("Ese archivo ya no existe.");
        return f;
    }

    /// <summary>Trozo de un archivo en base64 (para bajarlo por Internet).</summary>
    public static JsonObject Read(string path, long offset)
    {
        var f = Check(path);
        if (f.Length > RemoteLimit) throw new InvalidOperationException("Fuera de casa el límite es 10 MB por archivo. En el Wi-Fi de casa no hay límite.");
        using var fs = new FileStream(f.FullName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        fs.Seek(offset, SeekOrigin.Begin);
        var buf = new byte[ChunkSize];
        var n = fs.Read(buf, 0, buf.Length);
        return new JsonObject { ["data"] = Convert.ToBase64String(buf, 0, n), ["size"] = f.Length, ["next"] = offset + n };
    }

    public static void OpenOnPc(string path)
    {
        if (!File.Exists(path) && !Directory.Exists(path)) throw new InvalidOperationException("Ya no existe.");
        Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });
    }
}
