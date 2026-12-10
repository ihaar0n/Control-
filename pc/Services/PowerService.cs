using System.Diagnostics;

namespace Control.Services;

/// <summary>Apagar, reiniciar, suspender, bloquear, apagar pantalla y teclas multimedia.</summary>
public static class PowerService
{
    /// <summary>Segundos de margen al apagar o reiniciar (se puede cancelar desde el móvil).</summary>
    public const int Delay = 20;

    public static string Run(string action)
    {
        switch (action)
        {
            case "shutdown":
                Shutdown($"/s /t {Delay} /c \"control: apagando desde el móvil\"");
                return $"El PC se apagará en {Delay} s.";
            case "restart":
                Shutdown($"/r /t {Delay} /c \"control: reiniciando desde el móvil\"");
                return $"El PC se reiniciará en {Delay} s.";
            case "cancel":
                Shutdown("/a");
                return "Apagado cancelado.";
            case "sleep":
                // Se deja tiempo para que la respuesta llegue al móvil antes de dormir.
                Task.Delay(1500).ContinueWith(_ => Native.SetSuspendState(false, false, false));
                return "Suspendiendo el PC.";
            case "hibernate":
                Task.Delay(1500).ContinueWith(_ => Native.SetSuspendState(true, false, false));
                return "Hibernando el PC.";
            case "lock":
                return Lock();
            case "screenoff":
                // WM_SYSCOMMAND / SC_MONITORPOWER = 2 (apagar). Se mueve el ratón o una tecla para encender.
                Native.PostMessage(new IntPtr(0xFFFF), 0x0112, new IntPtr(0xF170), new IntPtr(2));
                return "Pantalla apagada.";
            default:
                throw new InvalidOperationException("Acción de energía desconocida.");
        }
    }

    /// <summary>Bloquea de verdad y comprueba que ha funcionado; si Windows lo impide, dice por qué.</summary>
    private static string Lock()
    {
        if (LockDisabledByPolicy())
        {
            throw new InvalidOperationException("Windows tiene el bloqueo desactivado (DisableLockWorkstation). Tampoco funcionará Win+L hasta reactivarlo.");
        }

        // Se llama desde la ventana principal: así va seguro en el escritorio interactivo del usuario.
        var error = System.Windows.Application.Current.Dispatcher.Invoke(() =>
            Native.LockWorkStation() ? 0 : System.Runtime.InteropServices.Marshal.GetLastWin32Error());
        if (WaitLocked()) return "PC bloqueado.";

        Control.Core.Log.Add($"LockWorkStation no bloqueó (código {error}); probando con rundll32", "warn");
        using (var p = Process.Start(new ProcessStartInfo("rundll32.exe", "user32.dll,LockWorkStation") { UseShellExecute = false, CreateNoWindow = true }))
        {
            p?.WaitForExit(3000);
        }

        if (WaitLocked()) return "PC bloqueado.";

        // Último recurso (Windows Pro): desconectar la sesión de consola lleva a la pantalla de bloqueo
        // y deja todo abierto, igual que Win+L.
        var tsdiscon = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "tsdiscon.exe");
        if (File.Exists(tsdiscon))
        {
            Control.Core.Log.Add("Bloqueando con tsdiscon", "warn");
            using var t = Process.Start(new ProcessStartInfo(tsdiscon) { UseShellExecute = false, CreateNoWindow = true });
            t?.WaitForExit(3000);
            if (WaitLocked()) return "PC bloqueado.";
        }

        throw new InvalidOperationException($"Windows no ha dejado bloquear el PC (código {error}). Prueba Win+L en el PC: si tampoco bloquea, el bloqueo está desactivado en Windows.");
    }

    /// <summary>Espera hasta 2 s a que la sesión aparezca bloqueada.</summary>
    private static bool WaitLocked()
    {
        for (var i = 0; i < 8; i++)
        {
            Thread.Sleep(250);
            if (Native.IsLocked()) return true;
        }

        return false;
    }

    private static bool LockDisabledByPolicy()
    {
        const string key = @"Software\Microsoft\Windows\CurrentVersion\Policies\System";
        foreach (var root in new[] { Microsoft.Win32.Registry.CurrentUser, Microsoft.Win32.Registry.LocalMachine })
        {
            try
            {
                using var k = root.OpenSubKey(key);
                if (k?.GetValue("DisableLockWorkstation") is int v && v == 1) return true;
            }
            catch { }
        }

        return false;
    }

    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    private static extern uint SetThreadExecutionState(uint flags);

    /// <summary>Enciende la pantalla si estaba apagada o en reposo (sin pulsar nada en el PC).</summary>
    public static void WakeScreen()
    {
        SetThreadExecutionState(0x00000002 | 0x00000001); // ES_DISPLAY_REQUIRED | ES_SYSTEM_REQUIRED
        // Un movimiento de 1 píxel ida y vuelta despierta los monitores en todos los equipos.
        InputService.MoveBy(1, 0);
        InputService.MoveBy(-1, 0);
    }

    private static void Shutdown(string args)
    {
        var psi = new ProcessStartInfo("shutdown.exe", args) { CreateNoWindow = true, UseShellExecute = false };
        using var p = Process.Start(psi);
        p?.WaitForExit(5000);
    }

    public static string Media(string key)
    {
        byte vk = key switch
        {
            "playpause" => 0xB3,
            "next" => 0xB0,
            "prev" => 0xB1,
            "stop" => 0xB2,
            "volup" => 0xAF,
            "voldown" => 0xAE,
            "mute" => 0xAD,
            _ => throw new InvalidOperationException("Tecla desconocida."),
        };
        Native.keybd_event(vk, 0, 1, UIntPtr.Zero);       // KEYEVENTF_EXTENDEDKEY
        Native.keybd_event(vk, 0, 1 | 2, UIntPtr.Zero);   // + KEYEVENTF_KEYUP
        return "ok";
    }
}
