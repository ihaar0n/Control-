import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../link.dart';
import '../native.dart';
import '../theme.dart';
import '../app_info.dart';
import 'report_sheet.dart';

Future<void> showSettingsSheet(BuildContext context) =>
    showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (_) => const _SettingsSheet());

class _SettingsSheet extends StatefulWidget {
  const _SettingsSheet();

  @override
  State<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<_SettingsSheet> {
  bool _service = false;
  bool _battery = true;
  bool _confirmUnpair = false;
  bool _clip = true;
  bool _relay = false;
  final Map<String, bool> _pres = {};
  static const _presKeys = [
    ('presence', 'Llegar y salir de casa', 'El móvil sabe si estás en el Wi-Fi de casa y avisa al PC.'),
    ('leaveLock', 'Al salir: bloquear el PC', ''),
    ('leaveArm', 'Al salir: activar la alarma', ''),
    ('arriveDisarm', 'Al llegar: desactivar la alarma', ''),
  ];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final prefs = await SharedPreferences.getInstance();
    final b = await Native.batteryUnrestricted();
    if (mounted) {
      setState(() {
        _service = prefs.getBool('bg_on') ?? false;
        _battery = b;
        _clip = prefs.getBool('clip') ?? true;
        for (final k in _presKeys) {
          _pres[k.$1] = prefs.getBool(k.$1) ?? true;
        }
        _relay = prefs.getBool('relay') ?? false;
      });
    }
  }

  Future<void> _toggleService(bool on) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('bg_on', on);
    if (on) await Native.requestNotifications();
    await Link.instance.syncService();
    setState(() => _service = on);
  }

  Future<void> _set(String key, bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, v);
    setState(() {
      if (key == 'clip') _clip = v;
      if (key == 'relay') _relay = v;
      if (_pres.containsKey(key)) _pres[key] = v;
    });
    await Link.instance.syncService();
  }

  Widget _toggle(String title, String sub, bool value, ValueChanged<bool> onChanged) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Glass(
          padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: T.h3),
                const SizedBox(height: 2),
                Text(sub, style: T.cap),
              ]),
            ),
            Switch(value: value, activeThumbColor: Colors.white, activeTrackColor: C.blue, onChanged: onChanged),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l = Link.instance;
    final p = l.pairing;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Ajustes', style: T.h2),
          const SizedBox(height: 16),
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p?.name ?? 'PC', style: T.h3),
              const SizedBox(height: 6),
              Text('Conexión: ${l.modeText}', style: T.cap.copyWith(color: C.text2)),
              Text('En casa: ${p?.hosts.join(', ') ?? '-'} · puerto ${p?.port ?? '-'}', style: T.cap),
              Text(p?.hasRemote == true ? 'Fuera de casa: activado (Supabase)' : 'Fuera de casa: sin configurar en el PC', style: T.cap),
            ]),
          ),
          const SizedBox(height: 12),
          Glass(
            padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
            child: Row(children: [
              const Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Funcionar con la app cerrada', style: T.h3),
                  SizedBox(height: 2),
                  Text('Apagado no gasta batería: control solo funciona mientras lo usas (los botones rápidos y el widget siguen funcionando). Encendido: avisos de descargas, portapapeles, llegar/salir de casa y alarma aunque cierres la app.', style: T.cap),
                ]),
              ),
              Switch(value: _service, activeThumbColor: Colors.white, activeTrackColor: C.blue, onChanged: _toggleService),
            ]),
          ),
          if (_service)
            _toggle('Portapapeles compartido', 'Lo que copias en el PC llega al móvil. Para mandar del móvil al PC: «Pegar en el PC» en Pantalla.', _clip,
                (v) => _set('clip', v)),
          if (_service) ...[
            for (final k in _presKeys)
              if (k.$1 == 'presence' || (_pres['presence'] ?? true))
                _toggle(k.$2, k.$3.isEmpty ? (k.$1.startsWith('leave') ? 'Cuando te vas del Wi-Fi de casa más de 2 minutos.' : 'Cuando vuelves al Wi-Fi de casa.') : k.$3,
                    _pres[k.$1] ?? true, (v) => _set(k.$1, v)),
          ],
          if (_service)
            _toggle('Modo despertador', 'Actívalo en un móvil viejo que se quede enchufado en casa con Wi-Fi: así podrás encender el PC desde fuera.', _relay,
                (v) => _set('relay', v)),
          if (_service && !_battery) ...[
            const SizedBox(height: 12),
            Glass(
              borderColor: C.warn.withAlpha(0x66),
              onTap: () async {
                await Native.askBatteryUnrestricted();
                await Future.delayed(const Duration(seconds: 2));
                _refresh();
              },
              child: const Row(children: [
                Icon(Icons.battery_alert_rounded, color: C.warn),
                SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Que los avisos no se retrasen', style: T.h3),
                    SizedBox(height: 2),
                    Text('Toca para quitar la optimización de batería a control.', style: T.cap),
                  ]),
                ),
              ]),
            ),
          ],
          const SizedBox(height: 12),
          Glass(
            onTap: () => showReportSheet(context, from: 'Ajustes'),
            child: const Row(children: [
              Icon(Icons.support_agent_rounded, color: C.blueSoft),
              SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Reportar un fallo o dar una idea', style: T.h3),
                  SizedBox(height: 2),
                  Text('Llega al Discord del creador como un ticket.', style: T.cap),
                ]),
              ),
              Icon(Icons.chevron_right_rounded, color: C.muted),
            ]),
          ),
          const SizedBox(height: 18),
          AnimatedSwitcher(
            duration: M.medium,
            child: _confirmUnpair
                ? Column(key: const ValueKey('c'), crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Tendrás que volver a escanear el QR para usar este PC.', style: T.b),
                    const SizedBox(height: 10),
                    PrimaryButton(
                      label: 'Desvincular',
                      color: C.red,
                      onTap: () async {
                        Navigator.pop(context);
                        await Link.instance.unpair();
                      },
                    ),
                    Center(child: TextButton(onPressed: () => setState(() => _confirmUnpair = false), child: const Text('Cancelar', style: TextStyle(color: C.text2)))),
                  ])
                : GhostButton(key: const ValueKey('u'), label: 'Desvincular este PC', icon: Icons.link_off_rounded, color: C.red, onTap: () => setState(() => _confirmUnpair = true)),
          ),
          const SizedBox(height: 12),
          Center(child: Text('control ${AppInfo.version} · hecho por ax¡d', style: T.cap)),
        ])),
      ),
    );
  }
}
