import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../link.dart';
import '../theme.dart';
import '../widgets/header.dart';

class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key});

  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen> {
  Timer? _poll;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
    // Por Wi-Fi llegan solas; por Internet se piden cada 6 s mientras miras.
    _poll = Timer.periodic(const Duration(seconds: 6), (_) {
      if (Link.instance.mode != LinkMode.wifi) _load();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!Link.instance.pcOnline) return;
    try {
      final r = await Link.instance.call('tasks.list');
      Link.instance.tasks = r as List;
      if (mounted) setState(() => _loaded = true);
    } catch (_) {}
  }

  Future<void> _remove(Map t) async {
    try {
      Link.instance.tasks = await Link.instance.call('tasks.remove', {'id': t['id']}) as List;
      if (mounted) setState(() {});
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _clear() async {
    try {
      Link.instance.tasks = await Link.instance.call('tasks.clear') as List;
      if (mounted) setState(() {});
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _then(Map t) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Cuando termine «${t['title']}»…', style: T.h3, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            const Text('Te aviso 1 minuto antes por si quieres cancelarlo.', style: T.cap),
            const SizedBox(height: 10),
            for (final o in const [
              ('', 'No hacer nada', Icons.do_not_disturb_on_outlined),
              ('shutdown', 'Apagar el PC', Icons.power_settings_new_rounded),
              ('sleep', 'Suspender', Icons.bedtime_rounded),
              ('hibernate', 'Hibernar', Icons.ac_unit_rounded),
              ('lock', 'Bloquear', Icons.lock_rounded),
            ])
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(o.$3, color: (t['then'] ?? '') == o.$1 ? C.blueSoft : C.text2),
                title: Text(o.$2, style: T.b.copyWith(color: C.text, fontWeight: (t['then'] ?? '') == o.$1 ? FontWeight.w800 : FontWeight.w500)),
                trailing: (t['then'] ?? '') == o.$1 ? const Icon(Icons.check_rounded, color: C.blueSoft) : null,
                onTap: () => Navigator.pop(c, o.$1),
              ),
          ]),
        ),
      ),
    );
    if (action == null) return;
    try {
      await Link.instance.call('tasks.then', {'id': t['id'], 'action': action});
      await _load();
      if (mounted) toast(context, action.isEmpty ? 'Sin acción al terminar' : 'Hecho: lo haré cuando termine');
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _watch() async {
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (_) => const _WatchSheet());
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Link.instance,
      builder: (context, _) {
        final tasks = Link.instance.tasks;
        final active = tasks.where((t) => t['state'] == 'running' || t['state'] == 'stalled').toList();
        final done = tasks.where((t) => !(t['state'] == 'running' || t['state'] == 'stalled')).toList();
        return RefreshIndicator(
          color: C.blue,
          backgroundColor: C.popup,
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 120),
            children: [
              ScreenHeader(
                title: 'Tareas',
                trailing: done.isEmpty
                    ? null
                    : IconButton(onPressed: _clear, icon: const Icon(Icons.cleaning_services_rounded, color: C.text2), tooltip: 'Quitar terminadas'),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const SizedBox(height: 6),
                  if (!Link.instance.pcOnline) ...[const OfflineCard(), const SizedBox(height: 12)],
                  Reveal(
                    child: Glass(
                      onTap: Link.instance.pcOnline ? _watch : null,
                      glow: C.red,
                      borderColor: C.red.withAlpha(0x44),
                      child: Row(children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(shape: BoxShape.circle, color: C.red.withAlpha(0x26)),
                          child: const Icon(Icons.visibility_rounded, color: C.red),
                        ),
                        const SizedBox(width: 14),
                        const Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('Vigilar un programa', style: T.h3),
                            SizedBox(height: 3),
                            Text('Steam, Epic, qBittorrent, un render… Te aviso cuando acabe.', style: T.cap),
                          ]),
                        ),
                        const Icon(Icons.chevron_right_rounded, color: C.muted),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 22),
                  const Text('EN CURSO', style: T.label),
                  const SizedBox(height: 10),
                  if (active.isEmpty)
                    Glass(
                      child: Text(
                        _loaded || Link.instance.mode == LinkMode.wifi
                            ? 'Nada en marcha. Las descargas de tu carpeta Descargas aparecen aquí solas.'
                            : 'Cargando…',
                        style: T.b,
                      ),
                    ),
                  for (var i = 0; i < active.length; i++) _TaskCard(key: ValueKey(active[i]['id']), task: active[i] as Map, index: i, onRemove: _remove, onThen: _then),
                  if (done.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    const Text('TERMINADAS', style: T.label),
                    const SizedBox(height: 10),
                    for (var i = 0; i < done.length; i++) _TaskCard(key: ValueKey(done[i]['id']), task: done[i] as Map, index: i, onRemove: _remove, onThen: _then),
                  ],
                ]),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({super.key, required this.task, required this.index, required this.onRemove, required this.onThen});
  final Map task;
  final int index;
  final Future<void> Function(Map) onRemove;
  final Future<void> Function(Map) onThen;

  static String _thenName(String a) => switch (a) {
        'shutdown' => 'apagar el PC',
        'sleep' => 'suspender',
        'hibernate' => 'hibernar',
        'lock' => 'bloquear',
        'restart' => 'reiniciar',
        _ => 'nada',
      };

  @override
  Widget build(BuildContext context) {
    final state = task['state'] as String;
    final (label, color, icon) = switch (state) {
      'running' => (task['kind'] == 'process' ? 'Vigilando' : 'En curso', C.blueSoft, task['kind'] == 'process' ? Icons.visibility_rounded : Icons.downloading_rounded),
      'stalled' => ('Parado', C.warn, Icons.pause_circle_rounded),
      'done' => ('Terminado', C.ok, Icons.check_circle_rounded),
      'cancelled' => ('Cancelado', C.red, Icons.cancel_rounded),
      _ => ('Error', C.red, Icons.error_rounded),
    };
    final bytes = (task['bytes'] as num?) ?? 0;
    final speed = (task['speed'] as num?) ?? 0;
    final running = state == 'running';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Reveal(
        index: index,
        child: Dismissible(
          key: ValueKey('d${task['id']}'),
          direction: DismissDirection.endToStart,
          onDismissed: (_) {
            HapticFeedback.lightImpact();
            onRemove(task);
          },
          background: Container(
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 24),
            decoration: BoxDecoration(color: C.red.withAlpha(0x33), borderRadius: BorderRadius.circular(20)),
            child: const Icon(Icons.delete_outline_rounded, color: C.red),
          ),
          child: Glass(
            borderColor: running ? C.blue.withAlpha(0x55) : null,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(icon, color: color, size: 22),
                const SizedBox(width: 10),
                Expanded(child: Text(task['title'] as String, style: T.h3, maxLines: 2, overflow: TextOverflow.ellipsis)),
                const SizedBox(width: 8),
                Chip2(label, color: color),
              ]),
              const SizedBox(height: 6),
              Text(task['detail'] as String? ?? '', style: T.cap.copyWith(color: C.text2)),
              if (running && task['kind'] != 'process') ...[
                const SizedBox(height: 12),
                const ClipRRect(
                  borderRadius: BorderRadius.all(Radius.circular(6)),
                  child: LinearProgressIndicator(minHeight: 6, color: C.blue, backgroundColor: C.panelHi),
                ),
              ],
              if (running || state == 'stalled') ...[
                const SizedBox(height: 8),
                Pressable(
                  onTap: () => onThen(task),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: ((task['then'] ?? '') as String).isEmpty ? C.panel : C.red.withAlpha(0x22),
                      border: Border.all(color: ((task['then'] ?? '') as String).isEmpty ? C.line : C.red.withAlpha(0x77)),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.flag_rounded, size: 16, color: ((task['then'] ?? '') as String).isEmpty ? C.text2 : C.red),
                      const SizedBox(width: 6),
                      Text('Al terminar: ${_thenName((task['then'] ?? '') as String)}',
                          style: TextStyle(fontFamily: T.body, fontSize: 12.5, fontWeight: FontWeight.w700, color: ((task['then'] ?? '') as String).isEmpty ? C.text2 : C.text)),
                    ]),
                  ),
                ),
              ],
              if (bytes > 0 || speed > 1024) ...[
                const SizedBox(height: 8),
                Row(children: [
                  if (bytes > 0) Text(fmtBytes(bytes), style: T.cap.copyWith(fontWeight: FontWeight.w700, color: C.text)),
                  if (running && speed > 1024) ...[
                    const SizedBox(width: 10),
                    Text('${fmtBytes(speed)}/s', style: T.cap.copyWith(color: C.blueSoft, fontWeight: FontWeight.w700)),
                  ],
                ]),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class _WatchSheet extends StatefulWidget {
  const _WatchSheet();

  @override
  State<_WatchSheet> createState() => _WatchSheetState();
}

class _WatchSheetState extends State<_WatchSheet> {
  List<dynamic> _procs = [];
  bool _loading = true;
  String? _selected;
  String _mode = 'idle';
  int _minutes = 2;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    Link.instance.call('tasks.processes').then((r) {
      if (mounted) {
        setState(() {
          _procs = r as List;
          _loading = false;
        });
      }
    }).catchError((e) {
      if (mounted) {
        setState(() => _loading = false);
        toast(context, e.toString(), error: true);
      }
    });
  }

  Future<void> _go() async {
    if (_selected == null) return;
    setState(() => _busy = true);
    try {
      await Link.instance.call('tasks.watch', {'name': _selected, 'mode': _mode, 'minutes': _minutes});
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      Navigator.pop(context);
      toast(context, _mode == 'idle' ? 'Te avisaré cuando termine' : 'Te avisaré cuando se cierre');
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.86,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Vigilar un programa', style: T.h2),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: _ModeButton(label: 'Cuando termine', sub: 'Descarga o render', selected: _mode == 'idle', onTap: () => setState(() => _mode = 'idle'))),
            const SizedBox(width: 10),
            Expanded(child: _ModeButton(label: 'Cuando se cierre', sub: 'El programa sale', selected: _mode == 'exit', onTap: () => setState(() => _mode = 'exit'))),
          ]),
          AnimatedSize(
            duration: M.medium,
            curve: M.ease,
            child: _mode == 'idle'
                ? Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(children: [
                      Expanded(child: Text('Darlo por terminado tras $_minutes min sin trabajar', style: T.cap.copyWith(color: C.text2))),
                      IconButton(onPressed: _minutes > 1 ? () => setState(() => _minutes--) : null, icon: const Icon(Icons.remove_circle_outline, color: C.text2)),
                      IconButton(onPressed: _minutes < 30 ? () => setState(() => _minutes++) : null, icon: const Icon(Icons.add_circle_outline, color: C.text2)),
                    ]),
                  )
                : const SizedBox(width: double.infinity),
          ),
          const SizedBox(height: 8),
          const Text('PROGRAMAS ABIERTOS', style: T.label),
          const SizedBox(height: 6),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: C.blue))
                : ListView.builder(
                    itemCount: _procs.length,
                    itemBuilder: (_, i) {
                      final p = _procs[i] as Map;
                      final name = p['name'] as String;
                      final sel = _selected == name;
                      return AnimatedContainer(
                        duration: M.fast,
                        margin: const EdgeInsets.only(bottom: 4),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          color: sel ? C.blue.withAlpha(0x2A) : Colors.transparent,
                          border: Border.all(color: sel ? C.blue.withAlpha(0x88) : Colors.transparent),
                        ),
                        child: ListTile(
                          dense: true,
                          onTap: () => setState(() => _selected = name),
                          leading: Icon(p['window'] == true ? Icons.web_asset_rounded : Icons.memory_rounded, color: sel ? C.blueSoft : C.muted),
                          title: Text(name, style: T.b.copyWith(color: C.text, fontWeight: FontWeight.w700)),
                          subtitle: (p['title'] as String).isEmpty ? null : Text(p['title'] as String, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.cap),
                          trailing: Text(fmtBytes(p['mem'] as num), style: T.cap),
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 10),
          PrimaryButton(
            label: _selected == null ? 'Elige un programa' : 'Vigilar $_selected',
            icon: Icons.notifications_active_rounded,
            busy: _busy,
            onTap: _selected == null ? null : _go,
          ),
        ]),
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({required this.label, required this.sub, required this.selected, required this.onTap});
  final String label;
  final String sub;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: M.medium,
        curve: M.ease,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: selected ? C.blue.withAlpha(0x2E) : C.panel,
          border: Border.all(color: selected ? C.blue : C.line, width: selected ? 1.5 : 1),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: T.h3.copyWith(fontSize: 14.5)),
          const SizedBox(height: 2),
          Text(sub, style: T.cap),
        ]),
      ),
    );
  }
}
