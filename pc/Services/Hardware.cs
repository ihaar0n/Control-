using System.Diagnostics;
using System.Globalization;
using System.Management;
using System.Text.Json.Nodes;

namespace Control.Services;

/// <summary>Gráfica (NVIDIA, con nvidia-smi) y temperatura aproximada de la CPU (zonas térmicas de Windows).</summary>
public sealed class Hardware : IDisposable
{
    private readonly Timer _timer;
    private readonly string? _smi;
    private int _busy;

    public JsonObject? Gpu { get; private set; }
    public double? CpuTemp { get; private set; }

    public Hardware()
    {
        _smi = new[]
        {
            Path.Combine(Environment.SystemDirectory, "nvidia-smi.exe"),
            @"C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe",
        }.FirstOrDefault(File.Exists);
        _timer = new Timer(_ => Sample(), null, 1500, 5000);
    }

    private void Sample()
    {
        if (Interlocked.Exchange(ref _busy, 1) == 1) return;
        try
        {
            Gpu = ReadGpu();
            CpuTemp = ReadCpuTemp();
        }
        catch { }
        finally
        {
            Interlocked.Exchange(ref _busy, 0);
        }
    }

    private JsonObject? ReadGpu()
    {
        if (_smi is null) return null;
        var psi = new ProcessStartInfo(_smi, "--query-gpu=name,temperature.gpu,utilization.gpu,memory.used,memory.total,power.draw,fan.speed --format=csv,noheader,nounits")
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
        };
        using var p = Process.Start(psi);
        if (p is null) return null;
        var line = p.StandardOutput.ReadLine();
        p.WaitForExit(3000);
        if (string.IsNullOrWhiteSpace(line)) return null;
        var f = line.Split(',').Select(x => x.Trim()).ToArray();
        double? N(int i) => i < f.Length && double.TryParse(f[i], NumberStyles.Float, CultureInfo.InvariantCulture, out var v) ? v : null;
        return new JsonObject
        {
            ["name"] = f[0],
            ["temp"] = N(1),
            ["use"] = N(2),
            ["memUsed"] = N(3),
            ["memTotal"] = N(4),
            ["power"] = N(5),
            ["fan"] = N(6),
        };
    }

    private static double? ReadCpuTemp()
    {
        try
        {
            using var q = new ManagementObjectSearcher(@"root\CIMV2", "SELECT HighPrecisionTemperature, Temperature FROM Win32_PerfFormattedData_Counters_ThermalZoneInformation");
            double? max = null;
            foreach (ManagementObject o in q.Get())
            {
                double k = 0;
                if (o["HighPrecisionTemperature"] is { } hp && Convert.ToDouble(hp) > 0) k = Convert.ToDouble(hp) / 10.0;
                else if (o["Temperature"] is { } t) k = Convert.ToDouble(t);
                var c = k - 273.15;
                if (c is > 5 and < 125) max = max is null ? c : Math.Max(max.Value, c);
            }

            return max is null ? null : Math.Round(max.Value, 1);
        }
        catch
        {
            return null;
        }
    }

    public void Dispose() => _timer.Dispose();
}
