using System.Diagnostics;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace Control.Services;

public sealed record Game(string Id, string Name, string Store, string LaunchUri, string? Cover, string? IconPath);

/// <summary>Juegos instalados de Steam y Epic Games, con su portada.</summary>
public static partial class GameLibrary
{
    private static List<Game>? _cache;
    private static DateTime _when;
    private static readonly object Gate = new();

    private static readonly HashSet<string> SteamTools =
        ["228980", "1070560", "1391110", "1628350", "1493710", "2180100", "250820", "1113280", "1826330"];

    public static IReadOnlyList<Game> All
    {
        get
        {
            lock (Gate)
            {
                if (_cache is null || DateTime.Now - _when > TimeSpan.FromMinutes(5))
                {
                    var list = new List<Game>();
                    try { list.AddRange(Steam()); } catch (Exception ex) { Core.Log.Error("Juegos de Steam", ex); }
                    try { list.AddRange(Epic()); } catch (Exception ex) { Core.Log.Error("Juegos de Epic", ex); }
                    _cache = list.OrderBy(g => g.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
                    _when = DateTime.Now;
                }

                return _cache;
            }
        }
    }

    [GeneratedRegex("\"path\"\\s+\"([^\"]+)\"", RegexOptions.IgnoreCase)]
    private static partial Regex VdfPath();

    [GeneratedRegex("\"(appid|name|StateFlags)\"\\s+\"([^\"]*)\"", RegexOptions.IgnoreCase)]
    private static partial Regex AcfField();

    private static IEnumerable<Game> Steam()
    {
        var steam = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam", "SteamPath", null) as string;
        if (string.IsNullOrEmpty(steam)) yield break;
        steam = steam.Replace('/', '\\');
        var libs = new List<string> { Path.Combine(steam, "steamapps") };
        var vdf = Path.Combine(steam, "steamapps", "libraryfolders.vdf");
        if (File.Exists(vdf))
        {
            foreach (Match m in VdfPath().Matches(File.ReadAllText(vdf)))
            {
                libs.Add(Path.Combine(m.Groups[1].Value.Replace("\\\\", "\\"), "steamapps"));
            }
        }

        var seen = new HashSet<string>();
        foreach (var lib in libs.Distinct(StringComparer.OrdinalIgnoreCase).Where(Directory.Exists))
        {
            foreach (var acf in Directory.EnumerateFiles(lib, "appmanifest_*.acf"))
            {
                string? id = null, name = null;
                foreach (Match m in AcfField().Matches(File.ReadAllText(acf)))
                {
                    var k = m.Groups[1].Value.ToLowerInvariant();
                    if (k == "appid") id ??= m.Groups[2].Value;
                    if (k == "name") name ??= m.Groups[2].Value;
                }

                if (id is null || name is null || SteamTools.Contains(id) || !seen.Add(id)) continue;
                if (name.Contains("Redistributable", StringComparison.OrdinalIgnoreCase) || name.StartsWith("Proton", StringComparison.OrdinalIgnoreCase)) continue;
                yield return new Game("steam-" + id, name, "Steam", $"steam://rungameid/{id}",
                    $"https://cdn.cloudflare.steamstatic.com/steam/apps/{id}/library_600x900.jpg", null);
            }
        }
    }

    private static IEnumerable<Game> Epic()
    {
        var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Epic", "EpicGamesLauncher", "Data", "Manifests");
        if (!Directory.Exists(dir)) yield break;
        foreach (var f in Directory.EnumerateFiles(dir, "*.item"))
        {
            JsonObject? j;
            try { j = JsonNode.Parse(File.ReadAllText(f)) as JsonObject; } catch { continue; }
            if (j is null) continue;
            if (j["bIsIncompleteInstall"]?.GetValue<bool>() == true) continue;
            var cats = j["AppCategories"] as JsonArray;
            if (cats is not null && !cats.Any(c => c?.GetValue<string>() == "games")) continue;
            var name = j["DisplayName"]?.GetValue<string>();
            var ns = j["CatalogNamespace"]?.GetValue<string>();
            var item = j["CatalogItemId"]?.GetValue<string>();
            var app = j["AppName"]?.GetValue<string>();
            if (name is null || ns is null || item is null || app is null) continue;
            var exe = Path.Combine(j["InstallLocation"]?.GetValue<string>() ?? "", j["LaunchExecutable"]?.GetValue<string>() ?? "");
            yield return new Game("epic-" + app, name, "Epic", $"com.epicgames.launcher://apps/{ns}%3A{item}%3A{app}?action=launch&silent=true", null, File.Exists(exe) ? exe : null);
        }
    }

    public static JsonArray ToJson() => new(All.Select(g => (JsonNode)new JsonObject
    {
        ["id"] = g.Id,
        ["name"] = g.Name,
        ["store"] = g.Store,
        ["cover"] = g.Cover,
        ["icon"] = g.IconPath is null ? null : ShellIcons.Png(g.IconPath),
    }).ToArray());

    public static string Launch(string id)
    {
        var g = All.FirstOrDefault(x => x.Id == id) ?? throw new InvalidOperationException("Ese juego ya no está instalado.");
        Process.Start(new ProcessStartInfo(g.LaunchUri) { UseShellExecute = true });
        return g.Name;
    }

    public static void Refresh()
    {
        lock (Gate) _cache = null;
    }
}
