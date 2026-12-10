using System.Collections.ObjectModel;
using System.Windows;

namespace Control.Core;

public sealed record LogEntry(DateTime Time, string Text, string Kind)
{
    public string TimeText => Time.ToString("HH:mm");
}

/// <summary>Actividad reciente (lo que se ve en Inicio) y archivo de registro en disco.</summary>
public static class Log
{
    public static ObservableCollection<LogEntry> Recent { get; } = [];

    private static string FilePath => Path.Combine(Settings.Folder, "registro.log");

    /// <param name="kind">info, ok, warn, error</param>
    public static void Add(string text, string kind = "info")
    {
        try
        {
            Directory.CreateDirectory(Settings.Folder);
            File.AppendAllText(FilePath, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} [{kind}] {text}{Environment.NewLine}");
            var fi = new FileInfo(FilePath);
            if (fi.Length > 2_000_000) File.Move(FilePath, FilePath + ".1", true);
        }
        catch { }

        var entry = new LogEntry(DateTime.Now, text, kind);
        var app = Application.Current;
        if (app is null) return;
        app.Dispatcher.BeginInvoke(() =>
        {
            Recent.Insert(0, entry);
            while (Recent.Count > 60) Recent.RemoveAt(Recent.Count - 1);
        });
    }

    public static void Error(string where, Exception ex) => Add($"{where}: {ex.Message}", "error");
}
