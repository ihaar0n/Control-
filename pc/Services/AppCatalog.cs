using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using Control.Core;

namespace Control.Services;

public sealed record AppEntry(string Id, string Name, string Path);

/// <summary>Programas instalados (accesos directos del menú Inicio y del Escritorio) y favoritos del lanzador.</summary>
public sealed class AppCatalog
{
    private readonly Settings _settings;
    private List<AppEntry>? _all;
    private DateTime _scanned;
    private readonly object _gate = new();

    private static readonly string[] Skip =
        ["uninstall", "desinstalar", "readme", "léeme", "leeme", "help", "ayuda", "manual", "license", "licencia", "website", "sitio web", "documentation", "release notes"];

    private static readonly string[] Suggested =
        ["steam", "discord", "spotify", "google chrome", "epic games", "obs studio", "capcut", "premiere", "after effects", "davinci", "brave", "firefox", "whatsapp", "visual studio code"];

    public event Action? FavoritesChanged;

    public AppCatalog(Settings settings) => _settings = settings;

    public static string IdFor(string path) =>
        Convert.ToHexString(SHA1.HashData(Encoding.UTF8.GetBytes(path.ToLowerInvariant())))[..12].ToLowerInvariant();

    public IReadOnlyList<AppEntry> All
    {
        get
        {
            lock (_gate)
            {
                if (_all is null || DateTime.Now - _scanned > TimeSpan.FromMinutes(10))
                {
                    _all = Scan();
                    _scanned = DateTime.Now;
                }

                return _all;
            }
        }
    }

    private static List<AppEntry> Scan()
    {
        var roots = new[]
        {
            Environment.GetFolderPath(Environment.SpecialFolder.CommonStartMenu),
            Environment.GetFolderPath(Environment.SpecialFolder.StartMenu),
            Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
            Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory),
        };
        var byName = new Dictionary<string, AppEntry>(StringComparer.OrdinalIgnoreCase);
        foreach (var root in roots.Where(Directory.Exists))
        {
            IEnumerable<string> files;
            try
            {
                files = Directory.EnumerateFiles(root, "*.*", new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true, MaxRecursionDepth = 4 });
            }
            catch
            {
                continue;
            }

            foreach (var f in files)
            {
                var ext = System.IO.Path.GetExtension(f).ToLowerInvariant();
                if (ext is not (".lnk" or ".url" or ".exe")) continue;
                var name = System.IO.Path.GetFileNameWithoutExtension(f).Trim();
                var lower = name.ToLowerInvariant();
                if (Skip.Any(lower.Contains)) continue;
                byName.TryAdd(name, new AppEntry(IdFor(f), name, f));
            }
        }

        return byName.Values.OrderBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
    }

    public void Refresh()
    {
        lock (_gate) _all = null;
    }

    /// <summary>La primera vez propone como favoritos los programas típicos que encuentre (máximo 8).</summary>
    public void SeedFavorites()
    {
        if (_settings.FavoritesSeeded) return;
        foreach (var s in Suggested)
        {
            if (_settings.Favorites.Count >= 8) break;
            var hit = All.FirstOrDefault(a => a.Name.Contains(s, StringComparison.OrdinalIgnoreCase));
            if (hit is not null && _settings.Favorites.All(f => f.Id != hit.Id))
            {
                _settings.Favorites.Add(new Favorite { Id = hit.Id, Name = hit.Name, Path = hit.Path });
            }
        }

        _settings.FavoritesSeeded = true;
        _settings.Save();
    }

    public void AddFavorite(string name, string path, string args = "")
    {
        var id = args.Length == 0 ? IdFor(path) : IdFor(path + "|" + args);
        if (_settings.Favorites.Any(f => f.Id == id)) return;
        _settings.Favorites.Add(new Favorite { Id = id, Name = name, Path = path, Args = args });
        _settings.Save();
        FavoritesChanged?.Invoke();
    }

    public void RemoveFavorite(string id)
    {
        _settings.Favorites.RemoveAll(f => f.Id == id);
        _settings.Save();
        FavoritesChanged?.Invoke();
    }

    public void MoveFavorite(string id, int delta)
    {
        var list = _settings.Favorites;
        var i = list.FindIndex(f => f.Id == id);
        var j = i + delta;
        if (i < 0 || j < 0 || j >= list.Count) return;
        (list[i], list[j]) = (list[j], list[i]);
        _settings.Save();
        FavoritesChanged?.Invoke();
    }

    public JsonArray FavoritesJson() => new(_settings.Favorites.Select(f => (JsonNode)new JsonObject
    {
        ["id"] = f.Id,
        ["name"] = f.Name,
        ["icon"] = ShellIcons.Png(f.Path),
    }).ToArray());

    public JsonArray AllJson(string? query)
    {
        var q = (query ?? "").Trim();
        var favIds = _settings.Favorites.Select(f => f.Id).ToHashSet();
        return new JsonArray(All
            .Where(a => q.Length == 0 || a.Name.Contains(q, StringComparison.CurrentCultureIgnoreCase))
            .Take(q.Length == 0 ? 400 : 80)
            .Select(a => (JsonNode)new JsonObject { ["id"] = a.Id, ["name"] = a.Name, ["fav"] = favIds.Contains(a.Id) })
            .ToArray());
    }

    public JsonNode? Icon(string id)
    {
        var path = _settings.Favorites.FirstOrDefault(f => f.Id == id)?.Path ?? All.FirstOrDefault(a => a.Id == id)?.Path;
        return ShellIcons.Png(path);
    }

    /// <summary>Abre un favorito o cualquier programa de la lista.</summary>
    public string Launch(string id)
    {
        var fav = _settings.Favorites.FirstOrDefault(f => f.Id == id);
        var (name, path, args) = fav is not null
            ? (fav.Name, fav.Path, fav.Args)
            : All.FirstOrDefault(a => a.Id == id) is { } a ? (a.Name, a.Path, "") : throw new InvalidOperationException("Ese programa ya no existe.");
        if (!File.Exists(path) && !Directory.Exists(path)) throw new InvalidOperationException($"No encuentro {name} en el PC.");
        Process.Start(new ProcessStartInfo(path, args) { UseShellExecute = true, WorkingDirectory = System.IO.Path.GetDirectoryName(path) ?? "" });
        return name;
    }

    public void ToggleFavorite(string id, bool on)
    {
        if (on)
        {
            var a = All.FirstOrDefault(x => x.Id == id) ?? throw new InvalidOperationException("Ese programa ya no existe.");
            if (_settings.Favorites.Any(f => f.Id == id)) return;
            _settings.Favorites.Add(new Favorite { Id = a.Id, Name = a.Name, Path = a.Path });
            _settings.Save();
            FavoritesChanged?.Invoke();
        }
        else
        {
            RemoveFavorite(id);
        }
    }
}
