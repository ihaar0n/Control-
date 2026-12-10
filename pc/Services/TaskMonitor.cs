using System.Collections.Concurrent;
using System.Diagnostics;
using System.Text.Json.Nodes;
using Control.Core;

namespace Control.Services;

public enum TaskState { Running, Done, Stalled, Failed, Cancelled }

/// <summary>Una tarea vigilada: una descarga, un archivo que crece o un programa.</summary>
public sealed class WatchedTask
{
    public string Id { get; init; } = Guid.NewGuid().ToString("N")[..10];
    public string Kind { get; init; } = "download"; // download | file | process
    public string Title { get; set; } = "";
    public string Detail { get; set; } = "";
    public TaskState State { get; set; } = TaskState.Running;
    public DateTime Started { get; init; } = DateTime.Now;
    public DateTime Changed { get; set; } = DateTime.Now;
    public long Bytes { get; set; }
    public double Speed { get; set; } // bytes/s
    public string? Path { get; set; }

    /// <summary>Qué hacer cuando termine: "", shutdown, restart, sleep, hibernate, lock.</summary>
    public string Then { get; set; } = "";
    internal bool ThenFired { get; set; }

    // Seguimiento interno
    internal string Key { get; init; } = "";
    internal DateTime LastGrowth { get; set; } = DateTime.Now;
    internal int GrowCount { get; set; }
    internal string? ProcessName { get; init; }
    internal string Mode { get; init; } = "exit"; // exit | idle
    internal int IdleMinutes { get; init; } = 2;
    internal bool SeenBusy { get; set; }
    internal DateTime LastBusy { get; set; } = DateTime.Now;
    internal TimeSpan LastCpu { get; set; }
    internal ulong LastIo { get; set; }
    internal DateTime LastSample { get; set; } = DateTime.Now;

    public string StateText => State switch
    {
        TaskState.Running => Kind == "process" ? "Vigilando" : "En curso",
        TaskState.Done => "Terminado",
        TaskState.Stalled => "Parado",
        TaskState.Failed => "Error",
        _ => "Cancelado",
    };

    public string BytesText => Bytes > 0 ? Format.Bytes(Bytes) + (Speed > 1024 && State == TaskState.Running ? $" · {Format.Bytes((long)Speed)}/s" : "") : "";

    public JsonObject ToJson() => new()
    {
        ["id"] = Id,
        ["kind"] = Kind,
        ["title"] = Title,
        ["detail"] = Detail,
        ["state"] = State.ToString().ToLowerInvariant(),
        ["started"] = new DateTimeOffset(Started).ToUnixTimeMilliseconds(),
        ["changed"] = new DateTimeOffset(Changed).ToUnixTimeMilliseconds(),
        ["bytes"] = Bytes,
        ["speed"] = Math.Round(Speed),
        ["then"] = Then,
    };
}

/// <summary>
/// Vigila descargas (archivos temporales de navegadores y gestores), archivos que crecen en las carpetas
/// elegidas y programas (al cerrarse o al dejar de trabajar). Avisa al terminar, al atascarse o al fallar.
/// </summary>
public sealed class TaskMonitor : IDisposable
{
    private static readonly string[] TempExtensions =
        [".crdownload", ".part", ".partial", ".download", ".opdownload", ".!qb", ".!ut", ".tmp.part"];

    private static readonly TimeSpan StallAfter = TimeSpan.FromMinutes(3);
    private static readonly TimeSpan GrowingDone = TimeSpan.FromSeconds(20);
    private const long GrowingMinBytes = 1_000_000;

    private readonly Settings _settings;
    private readonly ConcurrentDictionary<string, WatchedTask> _tasks = new();
    private readonly Timer _timer;
    private readonly Dictionary<string, (long size, DateTime seen)> _sizes = new(StringComparer.OrdinalIgnoreCase);
    private bool _firstScan = true;
    private int _busy;

    /// <summary>(título, texto, tipo: done | error | warn | info)</summary>
    public event Action<string, string, string>? Notify;
    public event Action? Changed;

    /// <summary>Una tarea con acción «al terminar» ha terminado.</summary>
    public event Action<WatchedTask>? Finished;

    public WatchedTask SetThen(string id, string action)
    {
        var t = _tasks.Values.FirstOrDefault(x => x.Id == id) ?? throw new InvalidOperationException("Esa tarea ya no existe.");
        if (action.Length > 0 && !Scheduler.Allowed.Contains(action)) throw new InvalidOperationException("Acción no válida.");
        t.Then = action;
        t.ThenFired = false;
        Log.Add(action.Length > 0 ? $"Cuando termine {t.Title}: {Scheduler.Name(action)}" : $"Sin acción al terminar {t.Title}");
        Changed?.Invoke();
        return t;
    }

    public TaskMonitor(Settings settings)
    {
        _settings = settings;
        _timer = new Timer(_ => Tick(), null, 1000, 3000);
    }

    public IReadOnlyList<WatchedTask> Tasks =>
        _tasks.Values.OrderBy(t => t.State == TaskState.Running || t.State == TaskState.Stalled ? 0 : 1).ThenByDescending(t => t.Changed).ToList();

    public JsonArray ToJson() => new(Tasks.Select(t => (JsonNode)t.ToJson()).ToArray());

    private static bool IsTemp(string path)
    {
        var lower = path.ToLowerInvariant();
        return TempExtensions.Any(lower.EndsWith);
    }

    private static string StripTemp(string path)
    {
        var lower = path.ToLowerInvariant();
        foreach (var ext in TempExtensions)
        {
            if (lower.EndsWith(ext)) return path[..^ext.Length];
        }

        return path;
    }

    private void Tick()
    {
        if (Interlocked.Exchange(ref _busy, 1) == 1) return;
        try
        {
            var changed = ScanFolders();
            changed |= CheckProcesses();
            foreach (var t in _tasks.Values.Where(t => t.State == TaskState.Done && t.Then.Length > 0 && !t.ThenFired).ToList())
            {
                t.ThenFired = true;
                Finished?.Invoke(t);
            }

            Cleanup();
            if (changed) Changed?.Invoke();
        }
        catch (Exception ex)
        {
            Log.Error("Vigilancia de tareas", ex);
        }
        finally
        {
            _firstScan = false;
            Interlocked.Exchange(ref _busy, 0);
        }
    }

    private bool ScanFolders()
    {
        var changed = false;
        var now = DateTime.Now;
        var present = new Dictionary<string, FileInfo>(StringComparer.OrdinalIgnoreCase);
        foreach (var folder in _settings.WatchFolders.Where(Directory.Exists))
        {
            try
            {
                foreach (var f in new DirectoryInfo(folder).EnumerateFiles("*", new EnumerationOptions { IgnoreInaccessible = true, AttributesToSkip = FileAttributes.System }))
                {
                    present[f.FullName] = f;
                }
            }
            catch { }
        }

        // 1) Descargas con archivo temporal
        foreach (var (path, fi) in present)
        {
            if (!IsTemp(path)) continue;
            var key = "dl:" + path;
            if (!_tasks.TryGetValue(key, out var t))
            {
                t = new WatchedTask
                {
                    Key = key,
                    Kind = "download",
                    Title = System.IO.Path.GetFileName(StripTemp(path)),
                    Detail = "Descargando en " + System.IO.Path.GetFileName(fi.DirectoryName),
                    Path = path,
                    Bytes = fi.Length,
                };
                _tasks[key] = t;
                changed = true;
                if (!_firstScan) Log.Add($"Descarga empezada: {t.Title}");
                continue;
            }

            if (fi.Length != t.Bytes)
            {
                var dt = (now - t.Changed).TotalSeconds;
                if (dt > 0) t.Speed = Math.Max(0, (fi.Length - t.Bytes) / dt);
                t.Bytes = fi.Length;
                t.Changed = now;
                t.LastGrowth = now;
                if (t.State == TaskState.Stalled)
                {
                    t.State = TaskState.Running;
                    t.Detail = "Ha vuelto a avanzar";
                }

                changed = true;
            }
            else if (t.State == TaskState.Running && now - t.LastGrowth > StallAfter)
            {
                t.State = TaskState.Stalled;
                t.Speed = 0;
                t.Changed = now;
                t.Detail = $"Lleva {StallAfter.TotalMinutes:0} min sin avanzar";
                changed = true;
                Notify?.Invoke("Descarga parada", $"{t.Title} lleva {StallAfter.TotalMinutes:0} minutos sin avanzar ({Format.Bytes(t.Bytes)}).", "warn");
            }
        }

        // Temporales que han desaparecido: ¿terminada o cancelada?
        foreach (var t in _tasks.Values.Where(t => t.Kind == "download" && t.State is TaskState.Running or TaskState.Stalled).ToList())
        {
            if (t.Path is null || present.ContainsKey(t.Path)) continue;
            var final = StripTemp(t.Path);
            FileInfo? done = present.TryGetValue(final, out var exact) ? exact : null;
            // Chrome a veces usa "Unconfirmed 123.crdownload": buscamos un archivo nuevo con tamaño parecido.
            done ??= present.Values
                .Where(f => !IsTemp(f.FullName) && now - f.LastWriteTime < TimeSpan.FromSeconds(30) && string.Equals(f.DirectoryName, System.IO.Path.GetDirectoryName(t.Path), StringComparison.OrdinalIgnoreCase))
                .OrderBy(f => Math.Abs(f.Length - t.Bytes))
                .FirstOrDefault(f => f.Length >= t.Bytes * 0.9);
            t.Changed = now;
            t.Speed = 0;
            if (done is not null)
            {
                t.State = TaskState.Done;
                t.Title = done.Name;
                t.Bytes = done.Length;
                t.Path = done.FullName;
                t.Detail = $"Descargado en {Format.Duration(now - t.Started)}";
                Notify?.Invoke("Descarga terminada ✅", $"{done.Name} · {Format.Bytes(done.Length)}", "done");
                Log.Add($"Descarga terminada: {done.Name}", "ok");
            }
            else
            {
                t.State = TaskState.Cancelled;
                t.Detail = "Se canceló o falló";
                Notify?.Invoke("Descarga cancelada o fallida ❌", t.Title, "error");
                Log.Add($"Descarga cancelada o fallida: {t.Title}", "warn");
            }

            changed = true;
        }

        // 2) Archivos que crecen sin temporal (renders, gestores de descargas, exportaciones)
        foreach (var (path, fi) in present)
        {
            if (IsTemp(path)) continue;
            var key = "file:" + path;
            var hadSize = _sizes.TryGetValue(path, out var prev);
            _sizes[path] = (fi.Length, now);
            if (_firstScan || !hadSize) continue;
            var temp = _tasks.Values.Any(t => t.Kind == "download" && t.Path is not null && StripTemp(t.Path).Equals(path, StringComparison.OrdinalIgnoreCase));
            if (temp) continue;

            if (fi.Length > prev.size)
            {
                if (!_tasks.TryGetValue(key, out var t))
                {
                    if (fi.Length < GrowingMinBytes) continue;
                    t = new WatchedTask { Key = key, Kind = "file", Title = fi.Name, Detail = "El archivo está creciendo", Path = path, Bytes = fi.Length };
                    t.GrowCount = 1;
                    _tasks[key] = t;
                    changed = true;
                    continue;
                }

                var dt = (now - t.Changed).TotalSeconds;
                if (dt > 0) t.Speed = (fi.Length - t.Bytes) / dt;
                t.Bytes = fi.Length;
                t.Changed = now;
                t.LastGrowth = now;
                t.GrowCount++;
                if (t.State != TaskState.Running)
                {
                    t.State = TaskState.Running;
                    t.Detail = "El archivo está creciendo";
                }

                changed = true;
            }
            else if (_tasks.TryGetValue(key, out var t) && t.State == TaskState.Running && now - t.LastGrowth > GrowingDone)
            {
                t.Speed = 0;
                t.Changed = now;
                if (t.GrowCount < 2)
                {
                    _tasks.TryRemove(key, out _); // solo creció una vez: no era una tarea larga
                }
                else
                {
                    t.State = TaskState.Done;
                    t.Detail = $"Terminado en {Format.Duration(now - t.Started)}";
                    Notify?.Invoke("Archivo terminado ✅", $"{fi.Name} · {Format.Bytes(fi.Length)}", "done");
                    Log.Add($"Archivo terminado: {fi.Name}", "ok");
                }

                changed = true;
            }
        }

        foreach (var gone in _sizes.Keys.Where(k => !present.ContainsKey(k)).ToList()) _sizes.Remove(gone);
        return changed;
    }

    // ── Programas ──────────────────────────────────────────────

    public static JsonArray RunningApps()
    {
        var list = new List<(string name, string title, long mem)>();
        foreach (var p in Process.GetProcesses())
        {
            try
            {
                if (p.SessionId == 0) continue;
                var title = p.MainWindowTitle;
                list.Add((p.ProcessName, title, p.WorkingSet64));
            }
            catch { }
            finally
            {
                p.Dispose();
            }
        }

        return new JsonArray(list
            .GroupBy(x => x.name, StringComparer.OrdinalIgnoreCase)
            .Select(g => new { name = g.Key, title = g.Select(x => x.title).FirstOrDefault(t => !string.IsNullOrWhiteSpace(t)) ?? "", mem = g.Sum(x => x.mem), windows = g.Any(x => !string.IsNullOrWhiteSpace(x.title)) })
            .OrderByDescending(x => x.windows).ThenByDescending(x => x.mem)
            .Take(60)
            .Select(x => (JsonNode)new JsonObject { ["name"] = x.name, ["title"] = x.title, ["mem"] = x.mem, ["window"] = x.windows })
            .ToArray());
    }

    /// <param name="mode">exit = avisar cuando se cierre; idle = avisar cuando deje de trabajar (CPU y disco/red en reposo).</param>
    public WatchedTask WatchProcess(string processName, string mode, int idleMinutes = 2)
    {
        var name = System.IO.Path.GetFileNameWithoutExtension(processName);
        var procs = Process.GetProcessesByName(name);
        if (procs.Length == 0) throw new InvalidOperationException($"{name} no está abierto ahora mismo.");
        var title = name;
        try { title = SystemStatus.Describe(procs[0]); } catch { }
        foreach (var p in procs) p.Dispose();

        var key = $"proc:{name.ToLowerInvariant()}:{mode}";
        var t = new WatchedTask
        {
            Key = key,
            Kind = "process",
            Title = title,
            Detail = mode == "idle" ? $"Te aviso cuando lleve {idleMinutes} min sin trabajar" : "Te aviso cuando se cierre",
            ProcessName = name,
            Mode = mode,
            IdleMinutes = Math.Clamp(idleMinutes, 1, 60),
        };
        (t.LastCpu, t.LastIo) = Usage(name);
        _tasks[key] = t;
        Log.Add($"Vigilando {title} ({(mode == "idle" ? "cuando termine de trabajar" : "cuando se cierre")})");
        Changed?.Invoke();
        return t;
    }

    public void Remove(string id)
    {
        foreach (var kv in _tasks.Where(kv => kv.Value.Id == id).ToList()) _tasks.TryRemove(kv.Key, out _);
        Changed?.Invoke();
    }

    public void ClearFinished()
    {
        foreach (var kv in _tasks.Where(kv => kv.Value.State is not (TaskState.Running or TaskState.Stalled)).ToList()) _tasks.TryRemove(kv.Key, out _);
        Changed?.Invoke();
    }

    private static (TimeSpan cpu, ulong io) Usage(string name)
    {
        var cpu = TimeSpan.Zero;
        ulong io = 0;
        foreach (var p in Process.GetProcessesByName(name))
        {
            try
            {
                cpu += p.TotalProcessorTime;
                if (Native.GetProcessIoCounters(p.Handle, out var c)) io += c.ReadTransferCount + c.WriteTransferCount + c.OtherTransferCount;
            }
            catch { }
            finally
            {
                p.Dispose();
            }
        }

        return (cpu, io);
    }

    private bool CheckProcesses()
    {
        var changed = false;
        var now = DateTime.Now;
        foreach (var t in _tasks.Values.Where(t => t.Kind == "process" && t.State == TaskState.Running).ToList())
        {
            var alive = Process.GetProcessesByName(t.ProcessName!);
            var running = alive.Length > 0;
            foreach (var p in alive) p.Dispose();

            if (!running)
            {
                t.State = TaskState.Done;
                t.Changed = now;
                t.Detail = $"Se cerró tras {Format.Duration(now - t.Started)}";
                Notify?.Invoke($"{t.Title} se ha cerrado", t.Mode == "idle" ? "Se cerró antes de quedarse en reposo." : $"Vigilado durante {Format.Duration(now - t.Started)}.", "done");
                Log.Add($"{t.Title} se ha cerrado", "ok");
                changed = true;
                continue;
            }

            if (t.Mode != "idle") continue;
            var (cpu, io) = Usage(t.ProcessName!);
            var secs = Math.Max(0.5, (now - t.LastSample).TotalSeconds);
            var cpuPct = Math.Max(0, (cpu - t.LastCpu).TotalSeconds / secs / Environment.ProcessorCount * 100);
            var ioRate = io >= t.LastIo ? (io - t.LastIo) / secs : 0;
            t.LastCpu = cpu;
            t.LastIo = io;
            t.LastSample = now;
            t.Speed = ioRate;
            var busy = cpuPct > 3 || ioRate > 300_000;
            if (busy)
            {
                t.SeenBusy = true;
                t.LastBusy = now;
                t.Detail = $"Trabajando · CPU {cpuPct:0}% · {Format.Bytes((long)ioRate)}/s";
                changed = true;
            }
            else if (t.SeenBusy && now - t.LastBusy > TimeSpan.FromMinutes(t.IdleMinutes))
            {
                t.State = TaskState.Done;
                t.Changed = now;
                t.Speed = 0;
                t.Detail = $"Terminó de trabajar tras {Format.Duration(now - t.Started)}";
                Notify?.Invoke($"{t.Title} ha terminado ✅", $"Lleva {t.IdleMinutes} min sin trabajar: la descarga o el render ha acabado.", "done");
                Log.Add($"{t.Title} ha terminado de trabajar", "ok");
                changed = true;
            }
            else if (!t.SeenBusy)
            {
                t.Detail = "Esperando a que empiece a trabajar";
            }
            else
            {
                t.Detail = $"En reposo desde hace {Format.Duration(now - t.LastBusy)}";
                changed = true;
            }
        }

        return changed;
    }

    private void Cleanup()
    {
        var limit = DateTime.Now - TimeSpan.FromHours(12);
        foreach (var kv in _tasks.Where(kv => kv.Value.State is not (TaskState.Running or TaskState.Stalled) && kv.Value.Changed < limit).ToList())
        {
            _tasks.TryRemove(kv.Key, out _);
        }
    }

    public void Dispose() => _timer.Dispose();
}

public static class Format
{
    public static string Bytes(long b)
    {
        string[] u = ["B", "KB", "MB", "GB", "TB"];
        double v = b;
        var i = 0;
        while (v >= 1024 && i < u.Length - 1) { v /= 1024; i++; }
        return i == 0 ? $"{v:0} {u[i]}" : $"{v:0.0} {u[i]}";
    }

    public static string Duration(TimeSpan t) =>
        t.TotalDays >= 1 ? $"{(int)t.TotalDays} d {t.Hours} h"
        : t.TotalHours >= 1 ? $"{(int)t.TotalHours} h {t.Minutes} min"
        : t.TotalMinutes >= 1 ? $"{(int)t.TotalMinutes} min"
        : $"{Math.Max(1, (int)t.TotalSeconds)} s";
}
