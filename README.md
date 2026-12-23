<div align="center">

<img src="movil/assets/logo.png" width="120" alt="control" />

# control

**Tu PC con Windows, en el bolsillo.**
Pantalla en directo, ratón y teclado, sonido, volumen por app, lanzador de programas y juegos, archivos y avisos de descargas. Desde tu móvil Android.

**Gratis · Sin cuentas · Sin anuncios · Código abierto**

[**⬇️ Descargar la última versión**](../../releases/latest) · [**💬 Únete al Discord**](https://discord.gg/8TVdqz3pmb)

</div>

---

## ✨ Qué puedes hacer

| | |
|---|---|
| 🖥️ **Pantalla en directo** | Ves el PC en el móvil a hasta ~25 imágenes por segundo. Cuando la pantalla se queda quieta llega **nítida y sin pérdida** para leer el texto perfecto. Pantalla completa, zoom y varios monitores. |
| 🖱️ **Ratón y teclado** | Toca la imagen o usa el móvil como touchpad. Teclado, atajos (Alt+Tab, Win+D, Ctrl+C…) y pegar lo que copies en el móvil. |
| 🔊 **Sonido del PC en el móvil** | Escucha en el móvil lo que suena en el PC (vídeos, juegos, música). |
| 🎚️ **Volumen por app** | Sube o baja el volumen de cada programa por separado, y controla la música. |
| 🚀 **Lanzador** | Abre tus programas favoritos y tus juegos de Steam y Epic con su portada. |
| ⚡ **Atajos** | Crea botones que hacen varias cosas seguidas: «Modo juego» = abrir Discord + abrir Fortnite + volumen al 60 %. |
| 📁 **Archivos** | Manda fotos, enlaces y archivos al PC (también desde «Compartir») y baja archivos del PC al móvil. |
| ⏳ **Avisos de descargas** | Te avisa cuando termina una descarga o una tarea larga, y puede apagar el PC al acabar. |
| 🔒 **Energía y seguridad** | Bloquear, suspender, apagar, programar acciones, mensaje en la pantalla del PC y alarma si alguien toca tu PC. |
| 📸 **Captura al móvil** | Guarda una captura del PC en la galería del móvil con un toque. |

---

## 📲 Instalación (5 minutos)

### 1. En el PC (Windows 10 u 11)
1. Descarga **`control-pc.zip`** de la [última versión](../../releases/latest) y descomprímelo donde quieras.
2. Abre **`control.exe`**. Aparecerá un icono junto al reloj.
3. Si Windows muestra *«Windows protegió su PC»*: pulsa **Más información › Ejecutar de todas formas** (pasa con todos los programas nuevos que no tienen una firma de pago; el código está aquí para que cualquiera lo revise).
4. Si el Firewall pregunta, deja marcado **Redes privadas** y pulsa **Permitir** (así el móvil puede hablar con el PC en tu Wi-Fi).

### 2. En el móvil (Android 8 o superior)
1. Descarga **`control.apk`** de la [última versión](../../releases/latest) y ábrelo.
2. Android te pedirá permitir instalar apps de esa fuente: acéptalo solo para instalar control.

### 3. Emparejar
1. En el PC: icono de control › **Emparejar móvil**.
2. En el móvil: **Escanear QR del PC**. El móvil y el PC tienen que estar en el **mismo Wi-Fi**.

Listo. Solo se hace una vez.

---

## ❓ ¿Por qué hace falta un programa en el PC?

Un móvil no puede entrar en un ordenador por sí solo, y **eso es bueno**: si se pudiera, cualquiera podría manejar tu PC.

El programa del PC es **la otra mitad de control**: es quien recibe las órdenes del móvil y las hace (mover el ratón, mandar la imagen de la pantalla, cambiar el volumen…). Y **solo obedece al móvil que tú has emparejado** con el código QR.

Todas las apps de este tipo funcionan igual (TeamViewer, Chrome Remote Desktop, AnyDesk, Unified Remote…). La diferencia es que control **no tiene cuentas, ni servidores de terceros en casa, ni anuncios**, y su código está a la vista.

---

## ⚠️ Desventajas y límites (para que sepas lo que hay)

- **Hace falta tener el programa abierto en el PC.** Si cierras control en el PC (o el PC está apagado), el móvil no puede hacer nada. Por defecto arranca solo con Windows, y si se cierra por accidente se vuelve a abrir en un par de minutos. Para eso crea una tarea de Windows llamada `control-vigilante` (sin permisos de administrador), que se quita al desmarcar *Arrancar con Windows* en Ajustes. Hazlo antes de borrar el programa.
- **Solo Windows y Android.** No hay versión para Mac, Linux ni iPhone.
- **Para usuarios nuevos funciona en tu Wi-Fi de casa.** Para usarlo **fuera de casa** necesitas poner tu propio proyecto gratuito de [Supabase](https://supabase.com) en *Ajustes* del programa del PC (URL y clave pública).
- **El sonido del PC en el móvil solo va por Wi-Fi.**
- **No enciende un PC apagado** por sí solo (tu placa base tendría que tener activado Wake-on-LAN, y hay que configurarlo aparte).
- **La imagen no es vídeo de juegos competitivo.** Va muy bien para usar el PC, ver qué pasa o controlar una descarga, pero tiene algo de retraso para jugar en serio desde el móvil.
- **Windows y el antivirus pueden desconfiar** la primera vez porque es un programa nuevo sin firma comercial (ver la instalación).
- **Batería:** por defecto la app **no funciona en segundo plano** (no gasta batería al cerrarla). Si quieres avisos con la app cerrada, se activa en *Ajustes* y gastará algo de batería.
- Es un proyecto de una persona: puede tener fallos. Si encuentras uno, repórtalo desde la app (*Ajustes › Reportar un fallo*).

---

## 🔒 Seguridad y privacidad

control está hecho para que **nadie más que tú** pueda manejar tu PC:

- **Emparejado con llave secreta.** El QR crea una llave de 256 bits que solo tienen tu móvil y tu PC. Se puede cambiar en cualquier momento (*Emparejar › Generar clave nueva*) y el móvil antiguo deja de funcionar.
- **Cada orden va firmada** (HMAC-SHA256) con la hora y un identificador único: el PC rechaza órdenes falsas, copiadas o viejas.
- **Fuera de casa todo va cifrado de punta a punta** (AES-256-GCM). El servidor intermedio solo ve datos cifrados: ni siquiera el creador de control puede ver tu pantalla ni tus órdenes.
- **Sin cuentas ni contraseñas.** No hay registro, ni correo, ni base de datos con tus datos.
- **Sin anuncios ni rastreadores.**
- **Código abierto:** todo lo que hace la app y el programa está en este repositorio para que cualquiera lo revise.
- **Los reportes** que mandas desde la app solo llevan lo que escribes, una captura si tú la añades, el modelo de móvil y la versión (y, para frenar el spam, una huella anónima de la conexión que no permite saber quién eres).

> En casa la imagen de la pantalla y el sonido viajan por tu propio Wi-Fi (no salen a Internet). Como en cualquier programa, mantén tu PC con Windows actualizado y no compartas el QR de emparejar con nadie.

---

## 💬 Ayuda, fallos e ideas

Desde la app: **Ajustes › Reportar un fallo o dar una idea**. Llega directamente al Discord del creador como un ticket, con su número.

También puedes entrar en el servidor de Discord: **[discord.gg/8TVdqz3pmb](https://discord.gg/8TVdqz3pmb)**.

---

## 🛠️ Compilar tú mismo

| Carpeta | Qué es |
|---|---|
| `pc/` | Programa del PC — C# · .NET 10 · WPF (icono en la bandeja, servidor local en el puerto 47800). |
| `movil/` | App Android — Flutter + Kotlin. |

Necesitas el **SDK de .NET 10** y **Flutter**. Después:

- `1-compilar-pc.bat` — compila e instala el programa del PC.
- `2-compilar-movil.bat` — crea `salida\control.apk`.
- `4-probar-todo.bat` — prueba de punta a punta (más de 45 comprobaciones).
- `6-crear-version.bat` — crea `control-pc.zip` (con todo dentro, no hace falta instalar .NET).

Para usarlo fuera de casa con tu propio Supabase, crea `pc/remoto.json` con `{"SupabaseUrl": "...", "SupabaseKey": "..."}` (no se sube a GitHub) o ponlo en *Ajustes* del programa.

---

<div align="center">

Hecho por **ax¡d** · Licencia [MIT](LICENSE)

</div>
