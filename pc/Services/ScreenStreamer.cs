using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Text.Json.Nodes;

namespace Control.Services;

/// <summary>Cómo quiere el móvil la imagen en directo.</summary>
public sealed class StreamConfig
{
    public int Width { get; init; } = 1920;
    public int Quality { get; init; } = 75;
    public int Screen { get; init; }
    public int MaxBytes { get; init; }
    public int Fps { get; init; } = 30;
    public int Inflight { get; init; } = 2;

    /// <summary>Cuando la pantalla se queda quieta, mandar una imagen nítida.</summary>
    public bool Sharpen { get; init; } = true;
    public int SharpWidth { get; init; } = 3840;
    public int SharpQuality { get; init; } = 92;

    /// <summary>La imagen nítida en PNG (sin pérdida). Solo por Wi-Fi.</summary>
    public bool Png { get; init; }

    public static StreamConfig From(JsonObject a, bool remote) => new()
    {
        Width = Math.Clamp(a["w"]?.GetValue<int>() ?? 1920, 320, 3840),
        Quality = Math.Clamp(a["q"]?.GetValue<int>() ?? 75, 25, 95),
        Screen = a["screen"]?.GetValue<int>() ?? 0,
        MaxBytes = remote ? Math.Clamp(a["mb"]?.GetValue<int>() ?? 90000, 20000, 130000) : 0,
        Fps = Math.Clamp(a["fps"]?.GetValue<int>() ?? (remote ? 10 : 30), 1, 60),
        Inflight = remote ? 1 : 2,
        Sharpen = a["sharp"]?.GetValue<bool>() ?? true,
        SharpWidth = Math.Clamp(a["sw"]?.GetValue<int>() ?? (remote ? 1920 : 3840), 320, 3840),
        SharpQuality = Math.Clamp(a["sq"]?.GetValue<int>() ?? (remote ? 80 : 92), 25, 95),
        Png = !remote && (a["png"]?.GetValue<bool>() ?? true),
    };
}

/// <summary>Una imagen lista para mandar.</summary>
public sealed record StreamFrame(int Seq, byte[] Data, string Format, int Width, int Height, int ScreenWidth, int ScreenHeight, bool Sharp, int EncodeMs)
{
    /// <summary>Por qué se mandó (diagnóstico): casillas cambiadas y si se movió el ratón.</summary>
    public string Why { get; init; } = "";

    public JsonObject Header() => new()
    {
        ["seq"] = Seq,
        ["fmt"] = Format,
        ["w"] = Width,
        ["h"] = Height,
        ["sw"] = ScreenWidth,
        ["sh"] = ScreenHeight,
        ["hd"] = Sharp,
        ["ms"] = EncodeMs,
        ["why"] = Why,
    };
}

/// <summary>
/// Imagen en directo: captura la pantalla sin parar y manda una imagen solo cuando cambia de verdad.
/// No manda más de lo que el móvil puede mostrar (espera a que confirme cada imagen) y, cuando la pantalla
/// se queda quieta, manda una versión nítida a resolución completa para leer el texto perfectamente.
/// </summary>
public sealed class ScreenStreamer : IDisposable
{
    private readonly Func<StreamFrame, Task> _send;
    private readonly TimeSpan _keepAlive;
    private readonly CancellationTokenSource _cts = new();
    private volatile StreamConfig _cfg;
    private volatile bool _force = true;
    private int _inflight;
    private int _seq;
    private int _generation;
    private long _lastKeep = Environment.TickCount64;

    /// <param name="keepAlive">Si es mayor que cero, se para solo cuando el móvil deja de pedir imagen ese tiempo.</param>
    public ScreenStreamer(StreamConfig cfg, Func<StreamFrame, Task> send, TimeSpan keepAlive = default)
    {
        _cfg = cfg;
        _send = send;
        _keepAlive = keepAlive;
        new Thread(Loop) { IsBackground = true, Name = "control-stream", Priority = ThreadPriority.AboveNormal }.Start();
    }

    public bool Stopped => _cts.IsCancellationRequested;

    public void Configure(StreamConfig cfg)
    {
        _cfg = cfg;
        _force = true;
        KeepAlive();
    }

    public void KeepAlive() => Interlocked.Exchange(ref _lastKeep, Environment.TickCount64);

    /// <summary>El móvil ya ha mostrado una imagen: se puede mandar otra.</summary>
    public void Ack()
    {
        if (Interlocked.Decrement(ref _inflight) < 0) Interlocked.Exchange(ref _inflight, 0);
        KeepAlive();
    }

    public void Dispose() => _cts.Cancel();

    private void Loop()
    {
        Bitmap? full = null;
        Graphics? g = null;
        var bounds = Rectangle.Empty;
        byte[]? lastThumb = null;
        var sharpSent = false;
        var lastChange = Stopwatch.StartNew();
        var sinceMinor = Stopwatch.StartNew();
        var lastCursor = System.Drawing.Point.Empty;
        var sinceLocked = false;

        try
        {
            while (!_cts.IsCancellationRequested)
            {
                var cfg = _cfg;
                var tick = Stopwatch.StartNew();

                if (_keepAlive > TimeSpan.Zero && Environment.TickCount64 - Interlocked.Read(ref _lastKeep) > _keepAlive.TotalMilliseconds) break;

                // No mandar más de lo que el móvil puede mostrar.
                var waited = Stopwatch.StartNew();
                while (Volatile.Read(ref _inflight) >= cfg.Inflight && !_cts.IsCancellationRequested)
                {
                    if (waited.ElapsedMilliseconds > 2500)
                    {
                        Interlocked.Exchange(ref _inflight, 0); // se perdió una confirmación
                        break;
                    }

                    Thread.Sleep(3);
                }

                try
                {
                    if (Native.IsLocked())
                    {
                        if (!sinceLocked) Emit(new StreamFrame(Next(), [], "locked", 0, 0, 0, 0, false, 0));
                        sinceLocked = true;
                        lastThumb = null;
                        Thread.Sleep(700);
                        continue;
                    }

                    sinceLocked = false;
                    var b = ScreenService.BoundsOf(cfg.Screen);
                    if (full is null || b != bounds)
                    {
                        g?.Dispose();
                        full?.Dispose();
                        full = new Bitmap(b.Width, b.Height, PixelFormat.Format24bppRgb);
                        g = Graphics.FromImage(full);
                        bounds = b;
                        lastThumb = null;
                    }

                    g!.CopyFromScreen(b.Left, b.Top, 0, 0, b.Size, CopyPixelOperation.SourceCopy);
                    // La huella se saca sin el puntero: el ratón se trata aparte (siempre fluido).
                    var thumb = ScreenService.Thumb(full);
                    ScreenService.DrawCursor(g, b);
                    var cursor = System.Windows.Forms.Cursor.Position;
                    var cursorMoved = cursor != lastCursor;
                    lastCursor = cursor;
                    var force = _force;
                    var cells = lastThumb is null ? int.MaxValue : ScreenService.ChangedCells(lastThumb, thumb);
                    var changed = force || cells > 0 || cursorMoved;
                    var settled = lastChange.ElapsedMilliseconds > 380;
                    // Cambio pequeño (una letra, un icono que se mueve…) con la pantalla quieta y sin mover el ratón.
                    var minor = cfg.Sharpen && changed && !force && !cursorMoved && settled && cells <= 300;

                    if (minor && sinceMinor.ElapsedMilliseconds < 250)
                    {
                        // Se manda en la próxima vuelta (como mucho 4 veces por segundo), sin bajar la calidad.
                    }
                    else if (minor)
                    {
                        // Cambio pequeño con la pantalla quieta (una letra, el cursor de texto, el ratón un poco):
                        // se manda ya en calidad nítida para no perder la nitidez.
                        Interlocked.Increment(ref _generation);
                        var sw = Stopwatch.StartNew();
                        var (data, w, h) = cfg.Png
                            ? ScreenService.EncodePng(full, cfg.SharpWidth)
                            : ScreenService.EncodeCapped(full, cfg.SharpWidth, cfg.SharpQuality, cfg.MaxBytes);
                        Emit(new StreamFrame(Next(), data, cfg.Png ? "png" : "jpeg", w, h, b.Width, b.Height, true, (int)sw.ElapsedMilliseconds));
                        lastThumb = thumb;
                        sharpSent = true;
                        sinceMinor.Restart();
                    }
                    else if (changed)
                    {
                        _force = false;
                        Interlocked.Increment(ref _generation);
                        var sw = Stopwatch.StartNew();
                        var (data, w, h) = ScreenService.EncodeCapped(full, cfg.Width, cfg.Quality, cfg.MaxBytes);
                        Emit(new StreamFrame(Next(), data, "jpeg", w, h, b.Width, b.Height, false, (int)sw.ElapsedMilliseconds)
                        {
                            Why = force ? "nuevo" : cursorMoved ? "raton" : $"{cells}",
                        });
                        lastThumb = thumb;
                        sharpSent = false;
                        lastChange.Restart();
                    }
                    else if (cfg.Sharpen && !sharpSent && settled)
                    {
                        // Pantalla quieta: imagen nítida. Se prepara aparte para no frenar la imagen en directo.
                        sharpSent = true;
                        var gen = Volatile.Read(ref _generation);
                        var copy = (Bitmap)full.Clone();
                        var screenW = b.Width;
                        var screenH = b.Height;
                        _ = Task.Run(() =>
                        {
                            try
                            {
                                var sw = Stopwatch.StartNew();
                                var (data, w, h) = cfg.Png
                                    ? ScreenService.EncodePng(copy, cfg.SharpWidth)
                                    : ScreenService.EncodeCapped(copy, cfg.SharpWidth, cfg.SharpQuality, cfg.MaxBytes);
                                // Si mientras tanto la pantalla cambió, esta ya no vale.
                                if (gen == Volatile.Read(ref _generation) && !_cts.IsCancellationRequested)
                                    Emit(new StreamFrame(Next(), data, cfg.Png ? "png" : "jpeg", w, h, screenW, screenH, true, (int)sw.ElapsedMilliseconds));
                            }
                            catch
                            {
                                // sin imagen nítida esta vez
                            }
                            finally
                            {
                                copy.Dispose();
                            }
                        });
                    }

                    // Ritmo: como mucho las imágenes por segundo pedidas; quieta, se mira menos a menudo.
                    var target = changed ? 1000 / cfg.Fps : Math.Max(1000 / cfg.Fps, lastChange.ElapsedMilliseconds > 3000 ? 120 : 45);
                    var rest = target - (int)tick.ElapsedMilliseconds;
                    if (rest > 0) Thread.Sleep(rest);
                }
                catch
                {
                    Thread.Sleep(300);
                }
            }
        }
        finally
        {
            g?.Dispose();
            full?.Dispose();
            _cts.Cancel();
        }
    }

    private int Next() => Interlocked.Increment(ref _seq);

    private void Emit(StreamFrame f)
    {
        Interlocked.Increment(ref _inflight);
        _send(f).ContinueWith(t =>
        {
            if (t.IsFaulted || t.IsCanceled) _cts.Cancel();
        }, TaskScheduler.Default);
    }
}
