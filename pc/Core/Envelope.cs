using System.Collections.Concurrent;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;

namespace Control.Core;

/// <summary>
/// Formato de todos los mensajes entre el móvil y el PC (Wi-Fi y Supabase):
/// <c>{"b":"&lt;cuerpo JSON en texto&gt;","s":"&lt;HMAC-SHA256 del cuerpo en hex&gt;"}</c>.
/// Cuerpo: id, ts (ms Unix), t (req | res | evt), c (comando), a (argumentos), r (resultado), e (error).
/// Sin la clave secreta del QR no se puede mandar ninguna orden válida.
/// </summary>
public sealed class Envelope
{
    private static readonly TimeSpan MaxSkew = TimeSpan.FromMinutes(5);
    private readonly byte[] _key;
    private readonly ConcurrentDictionary<string, long> _seen = new();

    private readonly byte[] _encKey;

    public Envelope(byte[] key)
    {
        _key = key;
        // Clave de cifrado separada de la de firma, derivada del mismo secreto del QR.
        _encKey = SHA256.HashData([.. Encoding.UTF8.GetBytes("control-cifrado"), .. key]);
    }

    /// <summary>Cifra con AES-256-GCM: base64(nonce 12 | texto cifrado | etiqueta 16).</summary>
    public string Encrypt(string text)
    {
        var plain = Encoding.UTF8.GetBytes(text);
        var nonce = RandomNumberGenerator.GetBytes(12);
        var cipher = new byte[plain.Length];
        var tag = new byte[16];
        using (var aes = new AesGcm(_encKey, 16))
        {
            aes.Encrypt(nonce, plain, cipher, tag);
        }

        return Convert.ToBase64String([.. nonce, .. cipher, .. tag]);
    }

    /// <summary>Descifra lo que hizo <see cref="Encrypt"/>; null si alguien lo ha tocado o la clave no es la nuestra.</summary>
    public string? Decrypt(string b64)
    {
        try
        {
            var all = Convert.FromBase64String(b64);
            if (all.Length < 28) return null;
            var nonce = all.AsSpan(0, 12);
            var tag = all.AsSpan(all.Length - 16);
            var cipher = all.AsSpan(12, all.Length - 28);
            var plain = new byte[cipher.Length];
            using var aes = new AesGcm(_encKey, 16);
            aes.Decrypt(nonce, cipher, tag, plain);
            return Encoding.UTF8.GetString(plain);
        }
        catch
        {
            return null;
        }
    }

    public static long Now => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();

    public string Seal(JsonObject body)
    {
        body["ts"] ??= Now;
        body["id"] ??= Guid.NewGuid().ToString("N");
        var b = body.ToJsonString();
        return new JsonObject { ["b"] = b, ["s"] = Sign(b) }.ToJsonString();
    }

    public string Sign(string text) =>
        Convert.ToHexString(HMACSHA256.HashData(_key, Encoding.UTF8.GetBytes(text))).ToLowerInvariant();

    public bool Check(string text, string? signature)
    {
        if (string.IsNullOrEmpty(signature) || signature.Length != 64) return false;
        var expected = Encoding.ASCII.GetBytes(Sign(text));
        return CryptographicOperations.FixedTimeEquals(expected, Encoding.ASCII.GetBytes(signature.ToLowerInvariant()));
    }

    /// <summary>Devuelve el cuerpo si la firma es buena, la hora es razonable y no es un mensaje repetido.</summary>
    public JsonObject? Open(string raw)
    {
        try
        {
            if (JsonNode.Parse(raw) is not JsonObject env) return null;
            var b = env["b"]?.GetValue<string>();
            var s = env["s"]?.GetValue<string>();
            if (b is null || !Check(b, s)) return null;
            if (JsonNode.Parse(b) is not JsonObject body) return null;
            var ts = body["ts"]?.GetValue<long>() ?? 0;
            if (Math.Abs(Now - ts) > MaxSkew.TotalMilliseconds) return null;
            var id = body["id"]?.GetValue<string>() ?? "";
            if (id.Length == 0 || !_seen.TryAdd(id, ts)) return null;
            if (_seen.Count > 2000) Purge();
            return body;
        }
        catch
        {
            return null;
        }
    }

    private void Purge()
    {
        var limit = Now - (long)MaxSkew.TotalMilliseconds * 2;
        foreach (var kv in _seen)
        {
            if (kv.Value < limit) _seen.TryRemove(kv.Key, out _);
        }
    }
}
