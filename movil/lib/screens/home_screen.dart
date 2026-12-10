import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../link.dart';
import '../theme.dart';
import '../widgets/header.dart';
import 'security.dart';
import 'report_sheet.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Timer? _tick;
  DateTime? _shutdownAt;
  String _shutdownWhat = '';

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _loadSchedule();
  }

  Future<void> _loadSchedule() async {
    if (!Link.instance.pcOnline) return;
    try {
      Link.instance.schedule = await Link.instance.call('schedule.list') as List;
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _program() async {
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (_) => const _ScheduleSheet());
    _loadSchedule();
  }

  Future<void> _cancelScheduled(Map x) async {
    try {
      Link.instance.schedule = await Link.instance.call('schedule.cancel', {'id': x['id']}) as List;
      if (mounted) {
        setState(() {});
        toast(context, 'Cancelado');
      }
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _power(String action, String label, {bool confirm = false, bool danger = false}) async {
    if (confirm) {
      final ok = await showModalBottomSheet<bool>(
        context: context,
        builder: (c) => _ConfirmSheet(label: label, danger: danger),
      );
      if (ok != true) return;
    }
    HapticFeedback.mediumImpact();
    try {
      final msg = await Link.instance.call('power', {'action': action});
      if (!mounted) return;
      toast(context, msg.toString());
      if (action == 'shutdown' || action == 'restart') {
        setState(() {
          _shutdownAt = DateTime.now().add(const Duration(seconds: 20));
          _shutdownWhat = action == 'shutdown' ? 'Se apagará' : 'Se reiniciará';
        });
      }
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _cancelShutdown() async {
    try {
      await Link.instance.call('power', {'action': 'cancel'});
      if (!mounted) return;
      setState(() => _shutdownAt = null);
      toast(context, 'Cancelado. El PC sigue encendido.');
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Link.instance,
      builder: (context, _) {
        final l = Link.instance;
        final s = l.status;
        final online = l.pcOnline;
        final pending = _shutdownAt != null && _shutdownAt!.isAfter(DateTime.now());
        return RefreshIndicator(
          color: C.blue,
          backgroundColor: C.popup,
          onRefresh: l.refresh,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 120),
            children: [
              const ScreenHeader(title: 'Inicio'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(children: [
                  const SizedBox(height: 6),
                  if (!online) const Reveal(child: OfflineCard()),
                  if (online && s != null) ...[
                    Reveal(index: 0, child: _Hero(status: s)),
                    if (pending) ...[
                      const SizedBox(height: 12),
                      Glass(
                        borderColor: C.red.withAlpha(0x66),
                        glow: C.red,
                        child: Row(children: [
                          const Icon(Icons.timer_rounded, color: C.red),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text('$_shutdownWhat en ${_shutdownAt!.difference(DateTime.now()).inSeconds + 1} s',
                                style: T.h3),
                          ),
                          GhostButton(label: 'Cancelar', onTap: _cancelShutdown, color: C.red),
                        ]),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Reveal(index: 1, child: _Metrics(status: s)),
                    if (s['gpu'] != null || s['cpuTemp'] != null) ...[
                      const SizedBox(height: 12),
                      Reveal(index: 2, child: _HardwareCard(status: s)),
                    ],
                    const SizedBox(height: 22),
                    const Align(alignment: Alignment.centerLeft, child: Text('SEGURIDAD', style: T.label)),
                    const SizedBox(height: 10),
                    const Reveal(index: 3, child: SecurityCard()),
                    const SizedBox(height: 22),
                    Row(children: [
                      const Expanded(child: Text('PROGRAMADO', style: T.label)),
                      TextButton.icon(
                        onPressed: _program,
                        icon: const Icon(Icons.schedule_rounded, size: 18, color: C.blueSoft),
                        label: const Text('Programar', style: TextStyle(color: C.blueSoft, fontWeight: FontWeight.w700)),
                      ),
                    ]),
                    if (l.schedule.isEmpty)
                      Glass(
                        padding: const EdgeInsets.all(14),
                        child: Text('Nada programado. Puedes decir «apagar a las 2:00» o «suspender en 1 hora».', style: T.cap.copyWith(color: C.text2)),
                      ),
                    for (final x in l.schedule)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Glass(
                          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                          borderColor: C.warn.withAlpha(0x55),
                          child: Row(children: [
                            const Icon(Icons.alarm_rounded, color: C.warn),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('${_cap(x['name'] as String)} a las ${_hm(x['at'] as int)}', style: T.h3),
                                Text(
                                  (x['reason'] as String?)?.isNotEmpty == true
                                      ? x['reason'] as String
                                      : 'Dentro de ${fmtDuration(DateTime.fromMillisecondsSinceEpoch(x['at'] as int).difference(DateTime.now()))}',
                                  style: T.cap,
                                ),
                              ]),
                            ),
                            TextButton(onPressed: () => _cancelScheduled(x), child: const Text('Cancelar', style: TextStyle(color: C.red, fontWeight: FontWeight.w700))),
                          ]),
                        ),
                      ),
                  ],
                  const SizedBox(height: 22),
                  Reveal(
                    index: 2,
                    child: Align(alignment: Alignment.centerLeft, child: Text('ENERGÍA', style: T.label)),
                  ),
                  const SizedBox(height: 10),
                  Reveal(
                    index: 3,
                    child: GridView.count(
                      padding: EdgeInsets.zero,
                      crossAxisCount: 3,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 1.05,
                      children: [
                        _PowerTile(icon: Icons.lock_rounded, label: 'Bloquear', onTap: () => _power('lock', 'Bloquear')),
                        _PowerTile(icon: Icons.desktop_access_disabled_rounded, label: 'Apagar pantalla', onTap: () => _power('screenoff', 'Pantalla')),
                        _PowerTile(icon: Icons.bedtime_rounded, label: 'Suspender', onTap: () => _power('sleep', 'Suspender', confirm: true)),
                        _PowerTile(icon: Icons.restart_alt_rounded, label: 'Reiniciar', onTap: () => _power('restart', 'Reiniciar', confirm: true)),
                        _PowerTile(icon: Icons.power_settings_new_rounded, label: 'Apagar', danger: true, onTap: () => _power('shutdown', 'Apagar', confirm: true, danger: true)),
                        _PowerTile(icon: Icons.ac_unit_rounded, label: 'Hibernar', onTap: () => _power('hibernate', 'Hibernar', confirm: true)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Bien visible: cualquiera ve dónde avisar de un fallo o proponer algo.
                  Reveal(index: 4, child: const _FeedbackCard()),
                ]),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Tarjeta para reportar un fallo o dar una idea (llega como ticket al Discord del creador).
class _FeedbackCard extends StatelessWidget {
  const _FeedbackCard();

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: () {
        HapticFeedback.selectionClick();
        showReportSheet(context, from: 'Inicio');
      },
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [C.blue.withAlpha(0x38), C.red.withAlpha(0x26)],
          ),
          border: Border.all(color: C.blue.withAlpha(0x77)),
          boxShadow: [BoxShadow(color: C.blue.withAlpha(0x22), blurRadius: 24, spreadRadius: -6)],
        ),
        child: Row(children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: C.blue.withAlpha(0x33), borderRadius: BorderRadius.circular(14)),
            child: const Icon(Icons.campaign_rounded, color: C.text, size: 26),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('¿Algo falla o tienes una idea?', style: T.h3),
              SizedBox(height: 3),
              Text('Cuéntaselo al creador en 1 minuto. Llega directo como un ticket.', style: T.cap),
            ]),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(color: C.blue, borderRadius: BorderRadius.circular(12)),
            child: const Text('Reportar', style: TextStyle(fontFamily: T.body, fontWeight: FontWeight.w800, fontSize: 13.5, color: Colors.white)),
          ),
        ]),
      ),
    );
  }
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
String _hm(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

class _HardwareCard extends StatelessWidget {
  const _HardwareCard({required this.status});
  final Map<String, dynamic> status;

  Color _tempColor(num? t) => t == null ? C.text : (t >= 85 ? C.red : t >= 70 ? C.warn : C.ok);

  @override
  Widget build(BuildContext context) {
    final gpu = status['gpu'] as Map?;
    final cpuT = status['cpuTemp'] as num?;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.thermostat_rounded, color: C.red, size: 20),
          const SizedBox(width: 8),
          const Text('TEMPERATURAS', style: T.label),
          const Spacer(),
          if (gpu?['name'] != null) Flexible(child: Text(gpu!['name'] as String, style: T.cap, overflow: TextOverflow.ellipsis)),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          if (gpu != null) ...[
            Expanded(child: _Stat(label: 'GRÁFICA', value: gpu['temp'] == null ? '–' : '${(gpu['temp'] as num).round()}°', color: _tempColor(gpu['temp'] as num?))),
            Expanded(child: _Stat(label: 'USO GPU', value: gpu['use'] == null ? '–' : '${(gpu['use'] as num).round()}%')),
            Expanded(
              child: _Stat(
                label: 'VRAM',
                value: gpu['memUsed'] == null ? '–' : '${((gpu['memUsed'] as num) / 1024).toStringAsFixed(1)} GB',
              ),
            ),
          ],
          if (cpuT != null) Expanded(child: _Stat(label: 'PLACA (aprox.)', value: '${cpuT.round()}°', color: _tempColor(cpuT))),
        ]),
        if (gpu?['power'] != null) ...[
          const SizedBox(height: 8),
          Text('La gráfica consume ${(gpu!['power'] as num).round()} W${gpu['fan'] != null ? ' · ventilador ${(gpu['fan'] as num).round()}%' : ''}', style: T.cap),
        ],
      ]),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, this.color = C.text});
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: color),
          duration: M.slow,
          builder: (_, c, _) => Text(value, style: T.metric.copyWith(fontSize: 22, color: c)),
        ),
        const SizedBox(height: 2),
        Text(label, style: T.label.copyWith(fontSize: 10)),
      ]);
}

/// Programar una acción: qué y cuándo.
class _ScheduleSheet extends StatefulWidget {
  const _ScheduleSheet();

  @override
  State<_ScheduleSheet> createState() => _ScheduleSheetState();
}

class _ScheduleSheetState extends State<_ScheduleSheet> {
  String _action = 'shutdown';
  int? _minutes = 60;
  TimeOfDay? _time;
  bool _busy = false;

  static const _actions = [
    ('shutdown', 'Apagar', Icons.power_settings_new_rounded),
    ('sleep', 'Suspender', Icons.bedtime_rounded),
    ('restart', 'Reiniciar', Icons.restart_alt_rounded),
    ('hibernate', 'Hibernar', Icons.ac_unit_rounded),
    ('lock', 'Bloquear', Icons.lock_rounded),
    ('screenoff', 'Apagar pantalla', Icons.desktop_access_disabled_rounded),
  ];

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(DateTime.now().add(const Duration(hours: 1))),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t != null) {
      setState(() {
        _time = t;
        _minutes = null;
      });
    }
  }

  Future<void> _go() async {
    setState(() => _busy = true);
    try {
      final args = <String, dynamic>{'action': _action};
      if (_time != null) {
        final now = DateTime.now();
        var at = DateTime(now.year, now.month, now.day, _time!.hour, _time!.minute);
        if (at.isBefore(now)) at = at.add(const Duration(days: 1));
        args['at'] = at.millisecondsSinceEpoch;
      } else {
        args['minutes'] = _minutes ?? 60;
      }
      Link.instance.schedule = await Link.instance.call('schedule.add', args) as List;
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      Navigator.pop(context);
      toast(context, 'Programado. Te aviso 1 minuto antes.');
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget chip(String label, bool sel, VoidCallback onTap, {IconData? icon}) => Pressable(
          onTap: onTap,
          child: AnimatedContainer(
            duration: M.fast,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: sel ? C.blue.withAlpha(0x33) : C.panel,
              border: Border.all(color: sel ? C.blue : C.line, width: sel ? 1.5 : 1),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon, size: 18, color: sel ? Colors.white : C.text2), const SizedBox(width: 6)],
              Text(label, style: TextStyle(fontFamily: T.body, fontWeight: FontWeight.w700, color: sel ? Colors.white : C.text2)),
            ]),
          ),
        );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Programar', style: T.h2),
          const SizedBox(height: 14),
          const Text('QUÉ', style: T.label),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final a in _actions) chip(a.$2, _action == a.$1, () => setState(() => _action = a.$1), icon: a.$3),
          ]),
          const SizedBox(height: 18),
          const Text('CUÁNDO', style: T.label),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final m in const [15, 30, 60, 120, 240])
              chip(m < 60 ? 'En $m min' : 'En ${m ~/ 60} h', _minutes == m && _time == null, () => setState(() {
                    _minutes = m;
                    _time = null;
                  })),
            chip(_time == null ? 'A una hora…' : 'A las ${_time!.hour.toString().padLeft(2, '0')}:${_time!.minute.toString().padLeft(2, '0')}', _time != null, _pickTime,
                icon: Icons.access_time_rounded),
          ]),
          const SizedBox(height: 22),
          PrimaryButton(label: 'Programar', icon: Icons.alarm_add_rounded, busy: _busy, onTap: _go),
        ]),
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.status});
  final Map<String, dynamic> status;

  @override
  Widget build(BuildContext context) {
    final l = Link.instance;
    final since = DateTime.fromMillisecondsSinceEpoch((status['awakeSince'] ?? 0) as int);
    final up = DateTime.now().difference(since);
    final idle = Duration(seconds: (status['idleSec'] ?? 0) as int);
    final fg = (status['fgApp'] ?? '') as String;
    final fgTitle = (status['fgTitle'] ?? '') as String;
    return Glass(
      glow: C.blue,
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: const LinearGradient(colors: [C.blue, Color(0xFF13214A), C.red], begin: Alignment.topLeft, end: Alignment.bottomRight),
              boxShadow: [BoxShadow(color: C.blue.withAlpha(0x66), blurRadius: 18)],
            ),
            child: const Icon(Icons.desktop_windows_rounded, color: Colors.white),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((status['name'] ?? 'PC') as String, style: T.h2, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              Row(children: [
                const PulseDot(color: C.ok, size: 7),
                Text('Encendido · ${l.modeText}', style: T.cap.copyWith(color: C.ok, fontWeight: FontWeight.w700)),
              ]),
            ]),
          ),
        ]),
        const SizedBox(height: 18),
        Text('LLEVA ENCENDIDO', style: T.label),
        const SizedBox(height: 4),
        Text(fmtDuration(up), style: T.metric.copyWith(fontSize: 34, color: Colors.white)),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          Chip2(idle.inSeconds > 60 ? 'Sin usar desde hace ${fmtDuration(idle)}' : 'Alguien lo está usando', color: idle.inSeconds > 60 ? C.warn : C.ok),
          if (fg.isNotEmpty) Chip2('En pantalla: $fg'),
        ]),
        if (fgTitle.isNotEmpty && fgTitle != fg) ...[
          const SizedBox(height: 8),
          Text(fgTitle, style: T.cap, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ]),
    );
  }
}

class _Metrics extends StatelessWidget {
  const _Metrics({required this.status});
  final Map<String, dynamic> status;

  @override
  Widget build(BuildContext context) {
    final cpu = (status['cpu'] as num?)?.toDouble();
    final ram = (status['ram'] as num?)?.toDouble();
    final dFree = (status['diskFree'] as num?)?.toDouble();
    final dTotal = (status['diskTotal'] as num?)?.toDouble();
    final disk = dFree != null && dTotal != null && dTotal > 0 ? 100 * (1 - dFree / dTotal) : null;
    return Row(children: [
      Expanded(child: _Ring(label: 'CPU', value: cpu, color: C.blue)),
      const SizedBox(width: 10),
      Expanded(child: _Ring(label: 'RAM', value: ram, color: C.blueSoft, sub: status['ramTotal'] != null ? fmtBytes(status['ramTotal'] as num) : null)),
      const SizedBox(width: 10),
      Expanded(child: _Ring(label: 'DISCO', value: disk, color: C.red, sub: dFree != null ? '${fmtBytes(dFree)} libres' : null)),
    ]);
  }
}

class _Ring extends StatelessWidget {
  const _Ring({required this.label, required this.value, required this.color, this.sub});
  final String label;
  final double? value;
  final Color color;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    return Glass(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
      child: Column(children: [
        SizedBox(
          width: 70,
          height: 70,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: (value ?? 0) / 100),
            duration: const Duration(milliseconds: 700),
            curve: M.ease,
            builder: (_, v, _) => CustomPaint(
              painter: _RingPainter(v, color),
              child: Center(
                child: Text(value == null ? '–' : '${(v * 100).round()}%', style: T.h3.copyWith(fontSize: 17)),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(label, style: T.label),
        if (sub != null) ...[
          const SizedBox(height: 3),
          Text(sub!, style: T.cap.copyWith(fontSize: 11), textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ]),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.v, this.color);
  final double v;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 5;
    final bg = Paint()
      ..color = const Color(0x1FFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7;
    canvas.drawCircle(c, r, bg);
    final fg = Paint()
      ..shader = SweepGradient(colors: [color.withAlpha(0x88), color], startAngle: 0, endAngle: math.pi * 2, transform: const GradientRotation(-math.pi / 2))
          .createShader(Rect.fromCircle(center: c, radius: r))
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 7;
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2, math.pi * 2 * v.clamp(0.0, 1.0), false, fg);
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.v != v || old.color != color;
}

class _PowerTile extends StatelessWidget {
  const _PowerTile({required this.icon, required this.label, required this.onTap, this.danger = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = danger ? C.red : C.text;
    return Glass(
      onTap: onTap,
      padding: const EdgeInsets.all(10),
      borderColor: danger ? C.red.withAlpha(0x55) : null,
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: (danger ? C.red : C.blue).withAlpha(0x22),
          ),
          child: Icon(icon, color: color, size: 23),
        ),
        const SizedBox(height: 8),
        Text(label, textAlign: TextAlign.center, style: TextStyle(fontFamily: T.body, fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
      ]),
    );
  }
}

class _ConfirmSheet extends StatelessWidget {
  const _ConfirmSheet({required this.label, required this.danger});
  final String label;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final extra = switch (label) {
      'Apagar' => 'Tendrás 20 segundos para cancelarlo desde aquí.',
      'Reiniciar' => 'Tendrás 20 segundos para cancelarlo desde aquí.',
      _ => 'Lo que tengas abierto seguirá ahí al volver.',
    };
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('¿$label el PC?', style: T.h2),
          const SizedBox(height: 8),
          Text(extra, style: T.b),
          const SizedBox(height: 22),
          PrimaryButton(label: label, color: danger ? C.red : C.blue, onTap: () => Navigator.pop(context, true)),
          const SizedBox(height: 10),
          Center(child: TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar', style: TextStyle(color: C.text2)))),
        ]),
      ),
    );
  }
}
