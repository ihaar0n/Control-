using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Control.Core;

/// <summary>Un programa favorito del lanzador.</summary>
public sealed class Favorite
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string Path { get; set; } = "";
    public string Args { get; set; } = "";
}

/// <summary>Acción programada (apagar a las 2:00, suspender en 1 h…).</summary>
public sealed class ScheduledItem
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N")[..10];
    public string Action { get; set; } = "shutdown";
    public DateTime At { get; set; }
    public string Reason { get; set; } = "";
    public bool Warned { get; set; }
}

/// <summary>Ajustes guardados en %APPDATA%\control\ajustes.json.</summary>
public sealed class Settings
{
    public string PcName { get; set; } = Environment.MachineName;
    public int Port { get; set; } = 47800;

    /// <summary>Identificador del emparejamiento (nombre del canal de Supabase). No es secreto.</summary>
    public string PairId { get; set; } = "";

    /// <summary>Clave secreta compartida con el móvil (base64, 32 bytes). Firma cada mensaje.</summary>
    public string Secret { get; set; } = "";

    public string SupabaseUrl { get; set; } = "";
    public string SupabaseKey { get; set; } = "";

    public string ReceiveFolder { get; set; } =
        System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads", "control");

    public List<string> WatchFolders { get; set; } =
        [System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads")];

    public List<Favorite> Favorites { get; set; } = [];
    public bool FavoritesSeeded { get; set; }
    public bool StartWithWindows { get; set; } = true;
    public bool AllowPower { get; set; } = true;
    public bool NotifyPowerEvents { get; set; } = true;
    public bool OpenLinksAutomatically { get; set; } = true;
    public bool ShareClipboard { get; set; } = true;
    public bool AlarmArmed { get; set; }
    public bool LockOnIntrusion { get; set; } = true;
    public List<ScheduledItem> Scheduled { get; set; } = [];

    [JsonIgnore]
    public byte[] SecretBytes => Convert.FromBase64String(Secret);

    [JsonIgnore]
    public bool HasSupabase => SupabaseUrl.StartsWith("https://", StringComparison.OrdinalIgnoreCase) && SupabaseKey.Length > 20;

    public static string Folder { get; } =
        System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "control");

    private static string FilePath => System.IO.Path.Combine(Folder, "ajustes.json");

    private static readonly JsonSerializerOptions Options = new() { WriteIndented = true };
    private static readonly object Gate = new();

    public static Settings Load()
    {
        Settings s;
        try
        {
            s = File.Exists(FilePath)
                ? JsonSerializer.Deserialize<Settings>(File.ReadAllText(FilePath), Options) ?? new Settings()
                : new Settings();
        }
        catch
        {
            // Archivo dañado: se guarda una copia y se empieza de cero (nunca se pierde en silencio).
            try { File.Copy(FilePath, FilePath + ".danado", true); } catch { }
            s = new Settings();
        }

        // Si no hay Supabase puesto, se usa el que viene con el programa (remoto.json).
        if (!s.HasSupabase)
        {
            try
            {
                var extra = System.IO.Path.Combine(AppContext.BaseDirectory, "remoto.json");
                if (File.Exists(extra) && JsonSerializer.Deserialize<Settings>(File.ReadAllText(extra)) is { } r && r.HasSupabase)
                {
                    s.SupabaseUrl = r.SupabaseUrl;
                    s.SupabaseKey = r.SupabaseKey;
                }
            }
            catch { }
        }

        if (string.IsNullOrEmpty(s.PairId) || string.IsNullOrEmpty(s.Secret))
        {
            s.NewPairing();
        }

        s.Save();
        return s;
    }

    /// <summary>Genera clave y canal nuevos: el móvil anterior deja de funcionar.</summary>
    public void NewPairing()
    {
        PairId = Convert.ToHexString(RandomNumberGenerator.GetBytes(12)).ToLowerInvariant();
        Secret = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32));
    }

    public void Save()
    {
        lock (Gate)
        {
            Directory.CreateDirectory(Folder);
            var tmp = FilePath + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(this, Options));
            File.Move(tmp, FilePath, true);
        }
    }
}
