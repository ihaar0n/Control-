import 'package:flutter/material.dart';

import '../link.dart';
import '../screens/settings_sheet.dart';
import '../theme.dart';
import '../screens/report_sheet.dart';

/// Cabecera de cada pantalla: título, nombre del PC y estado de la conexión.
class ScreenHeader extends StatelessWidget {
  const ScreenHeader({super.key, required this.title, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Link.instance,
      builder: (context, _) {
        final l = Link.instance;
        final online = l.pcOnline;
        final color = online ? C.ok : (l.mode == LinkMode.connecting ? C.warn : C.red);
        return Padding(
          padding: EdgeInsets.fromLTRB(20, MediaQuery.of(context).padding.top + 14, 12, 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: T.h1),
                const SizedBox(height: 6),
                Row(children: [
                  PulseDot(color: color, active: online, size: 7),
                  const SizedBox(width: 2),
                  Flexible(
                    child: Text(
                      '${l.pairing?.name ?? 'PC'} · ${l.modeText}',
                      style: T.cap.copyWith(color: C.text2, fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ]),
              ]),
            ),
            if (trailing != null) trailing!,
            // Siempre a la vista: reportar un fallo o dar una idea.
            IconButton(
              onPressed: () => showReportSheet(context, from: title),
              icon: const Icon(Icons.campaign_rounded, color: C.blueSoft),
              tooltip: 'Reportar un fallo o dar una idea',
            ),
            IconButton(
              onPressed: () => showSettingsSheet(context),
              icon: const Icon(Icons.tune_rounded, color: C.text2),
              tooltip: 'Ajustes',
            ),
          ]),
        );
      },
    );
  }
}

/// Aviso grande cuando el PC no responde, con botón para encenderlo.
class OfflineCard extends StatefulWidget {
  const OfflineCard({super.key});

  @override
  State<OfflineCard> createState() => _OfflineCardState();
}

class _OfflineCardState extends State<OfflineCard> {
  bool _waking = false;

  Future<void> _wake() async {
    setState(() => _waking = true);
    try {
      // Fuera de casa: lo pide al «móvil despertador»; en casa: señal directa por el Wi-Fi.
      final relay = Link.instance.mode == LinkMode.remote ? await Link.instance.wakeViaRelay() : null;
      await Link.instance.wake();
      if (mounted) {
        toast(context, relay ?? 'Señal de encendido enviada. Si el PC está preparado, arrancará en unos segundos.');
      }
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } catch (e) {
      if (mounted) toast(context, 'No se pudo enviar la señal: $e', error: true);
    } finally {
      await Future.delayed(const Duration(seconds: 2));
      if (mounted) setState(() => _waking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = Link.instance;
    final noRemote = !(l.pairing?.hasRemote ?? false);
    final canWake = (l.pairing?.mac ?? '').isNotEmpty && l.mode != LinkMode.connecting;
    return Glass(
      borderColor: C.red.withAlpha(0x55),
      child: Column(children: [
        Row(children: [
        const Icon(Icons.power_off_rounded, color: C.red, size: 30),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.mode == LinkMode.connecting ? 'Buscando tu PC…' : 'El PC no responde', style: T.h3),
            const SizedBox(height: 4),
            Text(
              noRemote
                  ? 'No estás en el Wi-Fi de casa. Para usarlo fuera, pon Supabase en Ajustes del PC y vuelve a escanear el QR.'
                  : 'Puede estar apagado, suspendido o sin Internet. Te aviso cuando vuelva.',
              style: T.cap.copyWith(color: C.text2),
            ),
          ]),
        ),
      ]),
        if (canWake) ...[
          const SizedBox(height: 14),
          PrimaryButton(label: 'Encender el PC', icon: Icons.power_settings_new_rounded, busy: _waking, onTap: _wake),
          const SizedBox(height: 6),
          Text(
            l.mode == LinkMode.remote
                ? 'Fuera de casa funciona si tienes un móvil en modo despertador en casa (Ajustes).'
                : 'Funciona con el móvil en el Wi-Fi de casa.',
            style: T.cap,
          ),
        ],
      ]),
    );
  }
}
