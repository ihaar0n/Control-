# Prepara Windows para que el PC se pueda encender desde el móvil (Wake-on-LAN).
# Se ejecuta como administrador. Todo es reversible.
$out = Join-Path $PSScriptRoot 'salida\encendido.txt'
New-Item -ItemType Directory -Force (Split-Path $out) | Out-Null
Set-Content -Path $out -Value "Encendido a distancia $(Get-Date)" -Encoding UTF8
function W($t) { Add-Content -Path $out -Value $t -Encoding UTF8 }

$adapters = Get-NetAdapter -Physical | Where-Object { $_.Status -eq 'Up' }
foreach ($a in $adapters) {
  W "Adaptador: $($a.Name) - $($a.InterfaceDescription) - MAC $($a.MacAddress) - $($a.MediaType)"
  try { Set-NetAdapterPowerManagement -Name $a.Name -WakeOnMagicPacket Enabled -ErrorAction Stop; W "  Despertar con paquete magico: activado" } catch { W "  Despertar con paquete magico: $($_.Exception.Message)" }
  foreach ($kw in '*WakeOnMagicPacket', '*WakeOnPattern') {
    try { Set-NetAdapterAdvancedProperty -Name $a.Name -RegistryKeyword $kw -RegistryValue 1 -ErrorAction Stop; W "  $kw = 1" } catch { W "  $kw no disponible" }
  }
  foreach ($p in Get-NetAdapterAdvancedProperty -Name $a.Name -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'Wake|Activ|Apagado|Shutdown|WOL' }) {
    W "  [$($p.DisplayName)] = $($p.DisplayValue)"
    if ($p.DisplayName -match 'Shutdown Wake|Wake on LAN|Activar en LAN|WOL & Shutdown|Apagado') {
      $on = $p.ValidDisplayValues | Where-Object { $_ -match 'Enabled|Habilitado|Activado|On' } | Select-Object -First 1
      if ($on) { try { Set-NetAdapterAdvancedProperty -Name $a.Name -DisplayName $p.DisplayName -DisplayValue $on -ErrorAction Stop; W "    -> $on" } catch {} }
    }
  }
  try { powercfg /deviceenablewake "$($a.InterfaceDescription)" 2>&1 | Out-Null; W "  Puede despertar el equipo: si" } catch {}
}

# Inicio rápido: impide encender desde apagado completo en muchos PC. Se desactiva (la hibernación sigue funcionando).
$k = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
$prev = (Get-ItemProperty $k -Name HiberbootEnabled -ErrorAction SilentlyContinue).HiberbootEnabled
Set-ItemProperty $k -Name HiberbootEnabled -Value 0 -Type DWord
W "Inicio rapido: antes $prev, ahora 0 (desactivado)"
W ""
W "Dispositivos que pueden despertar el PC:"
(powercfg /devicequery wake_armed) | ForEach-Object { W "  $_" }
W "FIN"
