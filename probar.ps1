# Prueba de punta a punta de control: firma órdenes igual que el móvil y las manda al programa del PC.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'  # la barra de progreso cambia la pantalla
$out = Join-Path $PSScriptRoot 'salida\prueba.txt'
New-Item -ItemType Directory -Force (Split-Path $out) | Out-Null
Set-Content -Path $out -Value "Prueba $(Get-Date)" -Encoding UTF8
function W($t) { Add-Content -Path $out -Value $t -Encoding UTF8 }

W "=== Bloqueo: configuracion de Windows ==="
$paths = @(
  'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\System',
  'HKLM:\Software\Microsoft\Windows\CurrentVersion\Policies\System',
  'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\LogonUI\SessionData',
  'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization',
  'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
)
foreach ($p in $paths) {
  try {
    $v = Get-ItemProperty -Path $p -ErrorAction Stop
    $props = $v.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { "$($_.Name)=$($_.Value)" }
    W "$p -> $($props -join '; ')"
  } catch { W "$p -> (no existe)" }
}
W "Edicion: $((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').EditionID)"
W "Sesion: $(query session 2>&1 | Out-String)"
W "Tareas que tocan el bloqueo:"
Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { ($_.Actions | Out-String) -match 'AllowLockScreen|LockWorkstation|SessionData' } | ForEach-Object { W "  $($_.TaskPath)$($_.TaskName)" }

$cfg = Join-Path $env:APPDATA 'control\ajustes.json'
if (-not (Test-Path $cfg)) { W "No hay ajustes de control"; exit }
$s = Get-Content $cfg -Raw | ConvertFrom-Json
$hmac = New-Object System.Security.Cryptography.HMACSHA256 (, [Convert]::FromBase64String($s.Secret))
function Sign($t) { -join ($hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes($t)) | ForEach-Object { $_.ToString('x2') }) }

function Call($c, $a) {
  if ($null -eq $a) { $a = @{} }
  $body = @{ id = [guid]::NewGuid().ToString('N'); ts = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds(); t = 'req'; c = $c; a = $a } | ConvertTo-Json -Compress -Depth 6
  $sobre = @{ b = $body; s = (Sign $body) } | ConvertTo-Json -Compress
  $r = Invoke-WebRequest -Uri "http://127.0.0.1:$($s.Port)/api" -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($sobre)) -ContentType 'application/json' -UseBasicParsing -TimeoutSec 30
  $res = $r.Content | ConvertFrom-Json
  if ((Sign $res.b) -ne $res.s) { throw "firma de respuesta incorrecta" }
  return ($res.b | ConvertFrom-Json)
}

function Test($name, $c, $a) {
  try {
    $t0 = Get-Date
    $r = Call $c $a
    $ms = [int]((Get-Date) - $t0).TotalMilliseconds
    if ($r.e) { W "FALLO  $name ($c): $($r.e)" }
    else {
      $txt = ($r.r | ConvertTo-Json -Compress -Depth 4)
      if ($txt.Length -gt 300) { $txt = $txt.Substring(0, 300) + '...' }
      W "OK     $name ($c) ${ms}ms: $txt"
    }
    return $r.r
  } catch { W "ERROR  $name ($c): $($_.Exception.Message)" }
}

W ""
W "=== Servidor ==="
try { W "ping: $((Invoke-WebRequest "http://127.0.0.1:$($s.Port)/ping" -UseBasicParsing -TimeoutSec 5).Content)" } catch { W "ping ERROR: $($_.Exception.Message)" }
foreach ($ip in (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254*' }).IPAddress) {
  try { $null = Invoke-WebRequest "http://${ip}:$($s.Port)/ping" -UseBasicParsing -TimeoutSec 3; W "ping por $ip OK" } catch { W "ping por $ip FALLO: $($_.Exception.Message)" }
}
$fw = Get-NetFirewallRule -DisplayName 'control (movil)' -ErrorAction SilentlyContinue
W "Regla de firewall: $(if ($fw) { "$($fw.Enabled) perfil $($fw.Profile)" } else { 'no existe' })"
W "Red actual: $((Get-NetConnectionProfile | ForEach-Object { "$($_.Name)=$($_.NetworkCategory)" }) -join ', ')"
W "Supabase configurado: $([bool]($s.SupabaseUrl))"

W ""
W "=== Ordenes ==="
Test 'Saludo' 'hello'
Test 'Estado' 'status'
$audio = Test 'Volumen (lista)' 'audio.list'
if ($audio) {
  $m = [double]$audio.master
  Test 'Volumen general (mismo valor)' 'audio.set' @{ id = 'master'; volume = $m }
  foreach ($app in $audio.apps) { Test "Volumen de $($app.name) (mismo valor)" 'audio.set' @{ id = $app.id; volume = [double]$app.volume } }
}
$fav = Test 'Lanzador (favoritos)' 'apps.favorites'
$all = Test 'Lanzador (todos)' 'apps.all' @{ q = '' }
Test 'Lanzador (buscar)' 'apps.all' @{ q = 'steam' }
if ($fav -and $fav.Count -gt 0) { Test 'Icono' 'apps.icon' @{ id = $fav[0].id } | Out-Null }
Test 'Tareas (lista)' 'tasks.list'
$procs = Test 'Tareas (programas abiertos)' 'tasks.processes'
Test 'Enviar texto (portapapeles)' 'send.text' @{ text = 'prueba de control'; open = $false }
$data = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("archivo de prueba de control`r`n"))
Test 'Archivo por trozos' 'file.chunk' @{ fid = [guid]::NewGuid().ToString('N'); name = 'prueba-control.txt'; i = 0; n = 1; data = $data }
Test 'Orden desconocida (debe fallar)' 'nada'

W ""
W "=== Nuevas funciones ==="
$roots = Test 'Archivos: inicio' 'files.roots'
$dl = Join-Path $env:USERPROFILE 'Downloads\control'
Test 'Archivos: carpeta' 'files.list' @{ path = $dl } | Out-Null
$probe = Join-Path $dl 'prueba-control.txt'
if (Test-Path $probe) {
  $rd = Test 'Archivos: leer trozo' 'files.read' @{ path = $probe; offset = 0 }
  # Bajada directa por Wi-Fi
  try {
    $ts = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds().ToString()
    $p64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($probe)).TrimEnd('=').Replace('+','-').Replace('/','_')
    $sig = Sign "dl:${ts}:$p64"
    $r = Invoke-WebRequest "http://127.0.0.1:$($s.Port)/download?ts=$ts&p=$p64&sig=$sig" -UseBasicParsing -TimeoutSec 10
    W "OK     Bajar archivo por Wi-Fi: $($r.RawContentLength) bytes"
  } catch { W "ERROR  Bajar archivo por Wi-Fi: $($_.Exception.Message)" }
}
$shot = Test 'Pantalla (por Internet)' 'screen.shot' @{ w = 720; q = 45 }
if ($shot) { W "       imagen de $([int]($shot.img.Length * 3 / 4 / 1024)) KB, pantalla $($shot.w)x$($shot.h)" }
try {
  $ts = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds().ToString()
  $sig = Sign "shot:${ts}:1280:55:0"
  $t0 = Get-Date
  $r = Invoke-WebRequest "http://127.0.0.1:$($s.Port)/shot?ts=$ts&w=1280&q=55&sig=$sig" -UseBasicParsing -TimeoutSec 10
  W "OK     Pantalla en vivo por Wi-Fi: $([int]($r.RawContentLength/1024)) KB en $([int]((Get-Date)-$t0).TotalMilliseconds) ms ($($r.Headers['X-Screen-Size']))"
} catch { W "ERROR  Pantalla en vivo por Wi-Fi: $($_.Exception.Message)" }
foreach ($p in @(@(1600,70), @(2560,90))) {
  try {
    $ts = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds().ToString()
    $sig = Sign "shot:${ts}:$($p[0]):$($p[1]):0"
    $t0 = Get-Date
    $r = Invoke-WebRequest "http://127.0.0.1:$($s.Port)/shot?ts=$ts&w=$($p[0])&q=$($p[1])&s=0&sig=$sig" -UseBasicParsing -TimeoutSec 10
    $ms = [int]((Get-Date)-$t0).TotalMilliseconds
    $h = $r.Headers['X-Hash']; if ($h -is [array]) { $h = $h[0] }
    $ts = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds().ToString()
    $sig = Sign "shot:${ts}:$($p[0]):$($p[1]):0"
    $r2 = Invoke-WebRequest "http://127.0.0.1:$($s.Port)/shot?ts=$ts&w=$($p[0])&q=$($p[1])&s=0&sig=$sig&last=$h" -UseBasicParsing -TimeoutSec 10
    W "OK     Pantalla $($p[0]) px calidad $($p[1]): $([int]($r.RawContentLength/1024)) KB en $ms ms"
    W "INFO   Misma pantalla otra vez -> codigo $($r2.StatusCode) (204 = no la vuelve a mandar), diferencia $($r2.Headers['X-Diff']) (tope 14)"
  } catch { W "ERROR  Pantalla $($p[0]): $($_.Exception.Message)" }
}
$big = Test 'Pantalla nitida por Internet (tope 135 KB)' 'screen.shot' @{ w = 1920; q = 80; mb = 135000 }
if ($big) { W "       imagen nitida de $([int]($big.img.Length * 3 / 4 / 1024)) KB" }
# --- Imagen en directo por Wi-Fi (WebSocket) ---
function WsOpen($path, $prefix) {
  $ts = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds().ToString()
  $sig = Sign "${prefix}:${ts}"
  $ws = New-Object System.Net.WebSockets.ClientWebSocket
  $ws.ConnectAsync([Uri]"ws://127.0.0.1:$($s.Port)/${path}?ts=$ts&sig=$sig", [Threading.CancellationToken]::None).Wait(5000) | Out-Null
  return $ws
}
$script:wsbuf = New-Object byte[] (1MB)
function WsRecv($ws, $ms) {
  $buf = $script:wsbuf
  $ms2 = New-Object IO.MemoryStream
  do {
    if ($script:pend) { $t = $script:pend; $script:pend = $null }
    else {
      $seg = New-Object ArraySegment[byte] -ArgumentList (,$buf)
      $t = $ws.ReceiveAsync($seg, [Threading.CancellationToken]::None)
    }
    if (-not $t.Wait($ms)) { $script:pend = $t; return $null }
    $ms2.Write($buf, 0, $t.Result.Count)
  } while (-not $t.Result.EndOfMessage)
  return @{ type = $t.Result.MessageType; data = $ms2.ToArray() }
}
function WsSend($ws, $text) {
  $b = [Text.Encoding]::UTF8.GetBytes($text)
  $ws.SendAsync((New-Object ArraySegment[byte] -ArgumentList (,$b)), 'Text', $true, [Threading.CancellationToken]::None).Wait(3000) | Out-Null
}
try {
  $script:pend = $null
  $ws = WsOpen 'stream' 'stream'
  if ($ws.State -ne 'Open') { throw "no abre ($($ws.State))" }
  WsSend $ws '{"cfg":{"w":1920,"q":80,"fps":30,"sharp":true,"png":true,"sw":3840}}'
  $t0 = Get-Date; $n = 0; $kb = 0; $sharp = $null; $first = $null; $whys = ''

  while (((Get-Date) - $t0).TotalSeconds -lt 6) {
    $m = WsRecv $ws 3000
    if ($null -eq $m) { break }
    $d = $m.data; $hl = $d[0] * 256 + $d[1]
    $h = [Text.Encoding]::UTF8.GetString($d, 2, $hl) | ConvertFrom-Json
    $n++; $kb += ($d.Length - 2 - $hl) / 1KB
    if ($null -eq $first) { $first = $h }
    if ($n -le 12) { $whys += "$($h.why) " }
    if ($h.hd) { $sharp = $h; $sharpKb = [int](($d.Length - 2 - $hl) / 1KB) }
    WsSend $ws '{"ack":1}'
    if ($sharp) { break }
  }
  W "OK     Directo por Wi-Fi: $n imagenes en $([int]((Get-Date)-$t0).TotalMilliseconds) ms, primera $($first.w)x$($first.h) ($($first.fmt), PC $($first.ms) ms)"
  W "INFO   Motivo de cada imagen (casillas cambiadas): $whys"
  if ($sharp) { W "OK     Imagen nitida al quedarse quieta: $($sharp.w)x$($sharp.h) $($sharp.fmt), $sharpKb KB, PC $($sharp.ms) ms" } else { W "INFO   No llego la nitida (la pantalla no se quedo quieta)" }
  # Ritmo con la pantalla cambiando: el raton se mueve
  $t1 = Get-Date; $n2 = 0
  while (((Get-Date) - $t1).TotalSeconds -lt 3) {
    Call 'input.move' @{ dx = (Get-Random -Minimum -40 -Maximum 40); dy = 0 } | Out-Null
    $m = WsRecv $ws 1500
    if ($null -ne $m) { $n2++; WsSend $ws '{"ack":1}' }
  }
  W "OK     Directo con movimiento: $([math]::Round($n2 / 3, 1)) imagenes por segundo"
  $ws.Dispose()
} catch { W "ERROR  Directo por Wi-Fi: $($_.Exception.Message)" }
try {
  $script:pend = $null
  $wa = WsOpen 'audio' 'audio'
  $m = WsRecv $wa 4000
  if ($null -ne $m -and $m.type -eq 'Text') { W "OK     Sonido del PC: $([Text.Encoding]::UTF8.GetString($m.data))" } else { W "ERROR  Sonido del PC: no llego la cabecera" }
  $wa.Dispose()
} catch { W "ERROR  Sonido del PC: $($_.Exception.Message)" }
$st = Test 'Directo por Internet (arrancar)' 'screen.stream' @{ w = 1280; q = 64; mb = 95000; cfg = $true }
Test 'Directo por Internet (parar)' 'screen.stream' @{ on = $false } | Out-Null

Test 'Raton (mover 0)' 'input.move' @{ dx = 0; dy = 0 } | Out-Null
Test 'Teclado (Mayus)' 'input.key' @{ combo = 'shift' } | Out-Null
Test 'Teclado (tecla mala, debe fallar)' 'input.key' @{ combo = 'teclarara' } | Out-Null
Test 'Soltar teclas y raton' 'input.release' @{} | Out-Null
Test 'Atajo (solo esperar)' 'macro.run' @{ name = 'prueba'; steps = @(@{ c = 'wait'; a = @{ s = 1 } }) } | Out-Null
Test 'Atajo prohibido (debe fallar al hacerlo)' 'macro.run' @{ name = 'malo'; steps = @(@{ c = 'files.read'; a = @{ path = 'C:\' } }) } | Out-Null
$st = Call 'status' @{}
W "Encender a distancia: MAC $($st.r.mac), difusion $($st.r.bcast)"

W ""
W "=== Mas funciones ==="
Test 'Programado (lista)' 'schedule.list' | Out-Null
$future = [DateTimeOffset]::Now.AddHours(5).ToUnixTimeMilliseconds()
$sch = Test 'Programar bloqueo dentro de 5 h' 'schedule.add' @{ action = 'lock'; at = $future; reason = 'prueba' }
if ($sch) { foreach ($x in $sch) { if ($x.reason -eq 'prueba') { Test 'Cancelar lo programado' 'schedule.cancel' @{ id = $x.id } | Out-Null } } }
$g = Test 'Juegos (Steam y Epic)' 'games.list'
if ($g) { W "       $($g.Count) juegos: $((($g | Select-Object -First 6).name) -join ', ')" }
Test 'Monitores' 'screen.list' | Out-Null
$st = Call 'status' @{}
W "Grafica: $($st.r.gpu | ConvertTo-Json -Compress)"
W "Temperatura CPU (aprox.): $($st.r.cpuTemp)"
Test 'Alarma (estado)' 'security.status' | Out-Null
Test 'Alarma (avisos)' 'security.events' | Out-Null
Test 'Portapapeles al PC' 'clip.set' @{ text = 'prueba de portapapeles de control' } | Out-Null

W ""
W "=== Fuera de casa (Supabase, cifrado) ==="
$exe = Join-Path $env:LOCALAPPDATA 'Programs\control\control.exe'
$remote = Join-Path $PSScriptRoot 'salida\prueba-remota.txt'
Remove-Item $remote -ErrorAction SilentlyContinue
$p = Start-Process -FilePath $exe -ArgumentList '--prueba-remota', "`"$remote`"" -PassThru -WindowStyle Hidden
$null = $p.WaitForExit(90000)
if (Test-Path $remote) { Get-Content $remote -Encoding UTF8 | ForEach-Object { W $_ } } else { W "ERROR  La prueba remota no ha terminado" }

W ""
W "=== Registro del programa ==="
$log = Join-Path $env:APPDATA 'control\registro.log'
if (Test-Path $log) { Get-Content $log -Tail 40 -Encoding UTF8 | ForEach-Object { W $_ } }
W "FIN"
