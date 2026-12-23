using System.Diagnostics;
using System.Security;
using System.Security.Principal;
using Control.Core;

namespace Control.Services;

/// <summary>
/// Vigilante: una tarea de Windows (sin permisos de administrador) comprueba cada 2 minutos que control
/// sigue abierto y lo vuelve a abrir en la bandeja si se ha cerrado solo.
/// Si el usuario elige «Salir», se respeta hasta que lo abra o reinicie el PC.
/// </summary>
public static class Watchdog
{
    private const string TaskName = "control-vigilante";
    private static string QuitFlag => Path.Combine(Settings.Folder, "salido");

    public static bool QuitByUser => File.Exists(QuitFlag);

    public static void MarkQuit()
    {
        try { File.WriteAllText(QuitFlag, DateTime.Now.ToString("s")); } catch { }
    }

    public static void MarkRunning()
    {
        try { File.Delete(QuitFlag); } catch { }
    }

    /// <summary>Lo ejecuta la tarea: abre control si no está y termina enseguida.</summary>
    public static void Check(string mutexName)
    {
        if (QuitByUser) return;
        if (Mutex.TryOpenExisting(mutexName, out var m))
        {
            m.Dispose();
            return;
        }

        if (Environment.ProcessPath is not { } exe) return;
        Log.Add("control se había cerrado solo: el vigilante lo vuelve a abrir", "warn");
        Process.Start(new ProcessStartInfo(exe, "--tray") { UseShellExecute = true, WorkingDirectory = Path.GetDirectoryName(exe)! });
    }

    public static void Apply(bool enabled) => Task.Run(() =>
    {
        try
        {
            if (!enabled)
            {
                Run("/Delete", "/TN", TaskName, "/F");
                return;
            }

            if (Environment.ProcessPath is not { } exe) return;
            var user = SecurityElement.Escape(WindowsIdentity.GetCurrent().Name);
            var xml = $"""
                <?xml version="1.0" encoding="UTF-16"?>
                <Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
                  <RegistrationInfo><Description>Vuelve a abrir control si se cierra solo.</Description></RegistrationInfo>
                  <Triggers>
                    <TimeTrigger>
                      <Repetition><Interval>PT2M</Interval><StopAtDurationEnd>false</StopAtDurationEnd></Repetition>
                      <StartBoundary>2026-01-01T00:00:00</StartBoundary>
                      <Enabled>true</Enabled>
                    </TimeTrigger>
                  </Triggers>
                  <Principals>
                    <Principal id="Author"><UserId>{user}</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal>
                  </Principals>
                  <Settings>
                    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
                    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
                    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
                    <AllowHardTerminate>false</AllowHardTerminate>
                    <StartWhenAvailable>true</StartWhenAvailable>
                    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
                    <Priority>5</Priority>
                  </Settings>
                  <Actions Context="Author">
                    <Exec><Command>{SecurityElement.Escape(exe)}</Command><Arguments>--vigilar</Arguments></Exec>
                  </Actions>
                </Task>
                """;
            var file = Path.Combine(Path.GetTempPath(), "control-vigilante.xml");
            File.WriteAllText(file, xml, System.Text.Encoding.Unicode);
            var error = Run("/Create", "/TN", TaskName, "/XML", file, "/F");
            try { File.Delete(file); } catch { }
            Log.Add(error is null ? "Vigilante activo: si control se cierra solo, se vuelve a abrir" : "Vigilante: " + error, error is null ? "ok" : "error");
        }
        catch (Exception ex)
        {
            Log.Error("Vigilante", ex);
        }
    });

    private static string? Run(params string[] args)
    {
        var info = new ProcessStartInfo("schtasks.exe") { UseShellExecute = false, CreateNoWindow = true, RedirectStandardError = true };
        foreach (var a in args) info.ArgumentList.Add(a);
        using var p = Process.Start(info)!;
        var error = p.StandardError.ReadToEnd();
        p.WaitForExit();
        return p.ExitCode == 0 ? null : error.Trim();
    }
}
