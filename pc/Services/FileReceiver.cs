using System.Collections.Concurrent;
using Control.Core;

namespace Control.Services;

/// <summary>Guarda en la carpeta de recibidos lo que llega del móvil (entero por Wi-Fi o a trozos por Supabase).</summary>
public sealed class FileReceiver
{
    private readonly Settings _settings;
    private readonly ConcurrentDictionary<string, (string temp, string name, int next, DateTime last)> _partial = new();

    public const long RemoteLimit = 10 * 1024 * 1024;

    public event Action<string>? Received;

    public FileReceiver(Settings settings) => _settings = settings;

    private static string Clean(string name)
    {
        var n = System.IO.Path.GetFileName(name.Trim());
        foreach (var c in System.IO.Path.GetInvalidFileNameChars()) n = n.Replace(c, '_');
        return string.IsNullOrWhiteSpace(n) ? $"archivo_{DateTime.Now:yyyyMMdd_HHmmss}" : n;
    }

    private string Unique(string name)
    {
        Directory.CreateDirectory(_settings.ReceiveFolder);
        var path = System.IO.Path.Combine(_settings.ReceiveFolder, name);
        var stem = System.IO.Path.GetFileNameWithoutExtension(name);
        var ext = System.IO.Path.GetExtension(name);
        for (var i = 2; File.Exists(path); i++) path = System.IO.Path.Combine(_settings.ReceiveFolder, $"{stem} ({i}){ext}");
        return path;
    }

    public async Task<string> SaveStream(string name, Stream body, CancellationToken ct)
    {
        var path = Unique(Clean(name));
        var temp = path + ".control-part";
        await using (var fs = File.Create(temp))
        {
            await body.CopyToAsync(fs, ct);
        }

        File.Move(temp, path);
        Done(path);
        return path;
    }

    /// <summary>Trozo i de n (base64). Devuelve la ruta final al recibir el último.</summary>
    public string? Chunk(string fileId, string name, int index, int count, string base64)
    {
        if (count * 120_000L > RemoteLimit * 1.5) throw new InvalidOperationException("Fuera de casa el límite es 10 MB por archivo.");
        var bytes = Convert.FromBase64String(base64);
        var state = _partial.GetOrAdd(fileId, _ =>
        {
            var p = Unique(Clean(name));
            return (p + ".control-part", p, 0, DateTime.Now);
        });
        if (index != state.next)
        {
            if (index < state.next) return null; // repetido
            throw new InvalidOperationException("Falta un trozo del archivo; vuelve a enviarlo.");
        }

        using (var fs = new FileStream(state.temp, index == 0 ? FileMode.Create : FileMode.Append))
        {
            fs.Write(bytes);
        }

        _partial[fileId] = (state.temp, state.name, index + 1, DateTime.Now);
        if (index + 1 < count) return null;
        _partial.TryRemove(fileId, out _);
        File.Move(state.temp, state.name);
        Done(state.name);
        return state.name;
    }

    private void Done(string path)
    {
        Log.Add($"Archivo recibido: {System.IO.Path.GetFileName(path)}", "ok");
        Received?.Invoke(path);
    }
}
