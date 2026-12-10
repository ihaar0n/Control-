import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../link.dart';
import '../theme.dart';

/// Iconos que se pueden poner a un atajo (fijos para que la app los incluya).
const macroIcons = <IconData>[
  Icons.bolt_rounded,
  Icons.sports_esports_rounded,
  Icons.music_note_rounded,
  Icons.work_rounded,
  Icons.movie_rounded,
  Icons.nightlight_round,
  Icons.videocam_rounded,
  Icons.school_rounded,
  Icons.headset_mic_rounded,
  Icons.rocket_launch_rounded,
  Icons.coffee_rounded,
  Icons.edit_rounded,
];

const _macroColors = <Color>[C.blue, C.red, C.ok, C.warn, Color(0xFFB57BFF), Color(0xFF3FD3E0)];

/// Atajos guardados en el móvil. Cada uno es una lista de pasos que hace el PC en orden.
class Macros {
  static const _key = 'macros_v1';

  static Future<List<Map<String, dynamic>>> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<Map<String, dynamic>> list) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode(list));
  }

  static Future<String> run(Map<String, dynamic> m) async {
    final steps = (m['steps'] as List).map((e) => {'c': e['c'], 'a': e['a']}).toList();
    return (await Link.instance.call('macro.run', {'name': m['name'], 'steps': steps})) as String;
  }
}

IconData _stepIcon(String c) => switch (c) {
      'apps.launch' => Icons.apps_rounded,
      'games.launch' => Icons.sports_esports_rounded,
      'send.text' => Icons.public_rounded,
      'input.key' => Icons.keyboard_command_key_rounded,
      'input.text' => Icons.keyboard_rounded,
      'audio.set' => Icons.volume_up_rounded,
      'media' => Icons.music_note_rounded,
      'wait' => Icons.hourglass_bottom_rounded,
      'screen.message' => Icons.chat_bubble_rounded,
      'power' => Icons.power_settings_new_rounded,
      _ => Icons.circle,
    };

/// Pestaña «Atajos» del Lanzador.
class MacrosView extends StatefulWidget {
  const MacrosView({super.key});

  @override
  State<MacrosView> createState() => _MacrosViewState();
}

class _MacrosViewState extends State<MacrosView> {
  List<Map<String, dynamic>>? _list;
  String? _running;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await Macros.load();
    if (mounted) setState(() => _list = l);
  }

  Future<void> _run(Map<String, dynamic> m) async {
    if (_running != null) return;
    HapticFeedback.mediumImpact();
    setState(() => _running = m['id'] as String);
    try {
      final msg = await Macros.run(m);
      if (mounted) toast(context, msg);
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      await Future.delayed(const Duration(milliseconds: 700));
      if (mounted) setState(() => _running = null);
    }
  }

  Future<void> _edit([Map<String, dynamic>? m]) async {
    HapticFeedback.selectionClick();
    final r = await Navigator.of(context).push<_EditResult>(
      MaterialPageRoute(builder: (_) => MacroEditor(initial: m)),
    );
    if (r == null) return;
    final list = [...?_list];
    if (r.delete) {
      list.removeWhere((x) => x['id'] == m?['id']);
    } else {
      final i = list.indexWhere((x) => x['id'] == r.macro['id']);
      if (i >= 0) {
        list[i] = r.macro;
      } else {
        list.add(r.macro);
      }
    }
    await Macros.save(list);
    if (mounted) setState(() => _list = list);
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    if (list == null) return const SizedBox(height: 120);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 6),
        if (list.isEmpty)
          Reveal(
            child: Glass(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.bolt_rounded, color: C.blueSoft, size: 30),
                const SizedBox(height: 10),
                const Text('Tus atajos', style: T.h3),
                const SizedBox(height: 6),
                const Text(
                  'Un botón que hace varias cosas seguidas en el PC. Por ejemplo «Modo juego»: abrir Discord, abrir Fortnite y poner el volumen al 60 %.',
                  style: T.b,
                ),
                const SizedBox(height: 16),
                PrimaryButton(label: 'Crear mi primer atajo', icon: Icons.add_rounded, onTap: () => _edit()),
              ]),
            ),
          )
        else
          GridView.builder(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: list.length + 1,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.25,
            ),
            itemBuilder: (context, i) {
              if (i == list.length) {
                return Reveal(
                  index: i,
                  child: Glass(
                    onTap: () => _edit(),
                    padding: const EdgeInsets.all(14),
                    child: const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(Icons.add_rounded, color: C.blueSoft, size: 30),
                      SizedBox(height: 6),
                      Text('Nuevo atajo', style: T.cap),
                    ]),
                  ),
                );
              }
              final m = list[i];
              final color = _macroColors[(m['color'] as int? ?? 0) % _macroColors.length];
              final icon = macroIcons[(m['icon'] as int? ?? 0) % macroIcons.length];
              final running = _running == m['id'];
              final n = (m['steps'] as List).length;
              return Reveal(
                index: i,
                child: Pressable(
                  onTap: () => _run(m),
                  onLongPress: () => _edit(m),
                  child: Glass(
                    padding: const EdgeInsets.all(14),
                    borderColor: running ? color : null,
                    glow: running ? color : null,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(color: color.withAlpha(0x2A), borderRadius: BorderRadius.circular(12)),
                          child: running
                              ? Padding(padding: const EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2.4, color: color))
                              : Icon(icon, color: color, size: 22),
                        ),
                        const Spacer(),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _edit(m),
                          child: const Padding(padding: EdgeInsets.all(6), child: Icon(Icons.tune_rounded, color: C.muted, size: 19)),
                        ),
                      ]),
                      const Spacer(),
                      Text(m['name'] as String, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.h3),
                      const SizedBox(height: 2),
                      Text(n == 1 ? '1 paso' : '$n pasos', style: T.cap),
                    ]),
                  ),
                ),
              );
            },
          ),
        const SizedBox(height: 12),
        if (list.isNotEmpty) const Text('Toca para hacerlo en el PC · mantén pulsado para editar', style: T.cap, textAlign: TextAlign.center),
      ]),
    );
  }
}

class _EditResult {
  _EditResult(this.macro, {this.delete = false});
  final Map<String, dynamic> macro;
  final bool delete;
}

/// Crear o cambiar un atajo.
class MacroEditor extends StatefulWidget {
  const MacroEditor({super.key, this.initial});
  final Map<String, dynamic>? initial;

  @override
  State<MacroEditor> createState() => _MacroEditorState();
}

class _MacroEditorState extends State<MacroEditor> {
  late final TextEditingController _name;
  late int _icon;
  late int _color;
  late List<Map<String, dynamic>> _steps;
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    final m = widget.initial;
    _name = TextEditingController(text: m?['name'] as String? ?? '');
    _icon = m?['icon'] as int? ?? 0;
    _color = m?['color'] as int? ?? 0;
    _steps = [for (final s in (m?['steps'] as List? ?? const [])) Map<String, dynamic>.from(s as Map)];
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Map<String, dynamic> _build() => {
        'id': widget.initial?['id'] ?? DateTime.now().microsecondsSinceEpoch.toString(),
        'name': _name.text.trim().isEmpty ? 'Atajo' : _name.text.trim(),
        'icon': _icon,
        'color': _color,
        'steps': _steps,
      };

  void _save() {
    if (_steps.isEmpty) {
      toast(context, 'Añade al menos un paso', error: true);
      return;
    }
    if (_name.text.trim().isEmpty) {
      toast(context, 'Ponle un nombre', error: true);
      return;
    }
    Navigator.of(context).pop(_EditResult(_build()));
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: C.popup,
        title: const Text('¿Borrar este atajo?', style: T.h3),
        content: Text('«${_name.text}» se borrará del móvil.', style: T.b),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Borrar', style: TextStyle(color: C.red))),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.of(context).pop(_EditResult(widget.initial!, delete: true));
  }

  Future<void> _test() async {
    if (_steps.isEmpty) return;
    setState(() => _testing = true);
    try {
      final msg = await Macros.run(_build());
      if (mounted) toast(context, msg);
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _addStep() async {
    final s = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.popup,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => const _StepPicker(),
    );
    if (s != null) {
      HapticFeedback.selectionClick();
      setState(() => _steps.add(s));
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _macroColors[_color % _macroColors.length];
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: C.bg,
        surfaceTintColor: Colors.transparent,
        title: Text(widget.initial == null ? 'Nuevo atajo' : 'Editar atajo', style: T.h3),
        actions: [
          if (widget.initial != null)
            IconButton(onPressed: _delete, tooltip: 'Borrar atajo', icon: const Icon(Icons.delete_outline_rounded, color: C.red)),
        ],
      ),
      body: GlowBackground(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 140),
          children: [
            TextField(
              controller: _name,
              maxLength: 24,
              textCapitalization: TextCapitalization.sentences,
              style: T.h3,
              decoration: const InputDecoration(hintText: 'Nombre (p. ej. Modo juego)', counterText: ''),
            ),
            const SizedBox(height: 16),
            const Text('ICONO Y COLOR', style: T.label),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (var i = 0; i < macroIcons.length; i++)
                GestureDetector(
                  onTap: () => setState(() => _icon = i),
                  child: AnimatedContainer(
                    duration: M.fast,
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: i == _icon ? color.withAlpha(0x33) : C.panel,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: i == _icon ? color : C.line),
                    ),
                    child: Icon(macroIcons[i], color: i == _icon ? color : C.text2, size: 22),
                  ),
                ),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              for (var i = 0; i < _macroColors.length; i++)
                GestureDetector(
                  onTap: () => setState(() => _color = i),
                  child: AnimatedContainer(
                    duration: M.fast,
                    margin: const EdgeInsets.only(right: 10),
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: _macroColors[i],
                      shape: BoxShape.circle,
                      border: Border.all(color: i == _color ? C.text : Colors.transparent, width: 3),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 22),
            Row(children: [
              const Expanded(child: Text('PASOS (EN ORDEN)', style: T.label)),
              if (_steps.length > 1) const Text('arrastra ≡ para ordenar', style: T.cap),
            ]),
            const SizedBox(height: 10),
            if (_steps.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('Todavía no hay pasos. Añade lo que quieres que haga el PC.', style: T.b),
              ),
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: _steps.length,
              onReorder: (a, b) {
                HapticFeedback.selectionClick();
                setState(() {
                  if (b > a) b--;
                  _steps.insert(b, _steps.removeAt(a));
                });
              },
              itemBuilder: (context, i) {
                final s = _steps[i];
                return Padding(
                  key: ValueKey('${s.hashCode}-$i'),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Glass(
                    padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                    radius: 14,
                    child: Row(children: [
                      Text('${i + 1}', style: T.cap),
                      const SizedBox(width: 10),
                      Icon(_stepIcon(s['c'] as String), color: color, size: 20),
                      const SizedBox(width: 10),
                      Expanded(child: Text(s['label'] as String? ?? s['c'] as String, style: T.b.copyWith(color: C.text))),
                      IconButton(
                        onPressed: () => setState(() => _steps.removeAt(i)),
                        icon: const Icon(Icons.close_rounded, color: C.muted, size: 20),
                        tooltip: 'Quitar paso',
                      ),
                      ReorderableDragStartListener(
                        index: i,
                        child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_handle_rounded, color: C.muted)),
                      ),
                    ]),
                  ),
                );
              },
            ),
            const SizedBox(height: 6),
            GhostButton(label: 'Añadir paso', icon: Icons.add_rounded, onTap: _addStep),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(children: [
            Expanded(
              child: GhostButton(
                label: _testing ? 'Probando…' : 'Probar',
                icon: Icons.play_arrow_rounded,
                color: _steps.isEmpty || _testing ? C.muted : C.text,
                onTap: () {
                  if (_steps.isEmpty || _testing) return;
                  _test();
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: PrimaryButton(label: 'Guardar', icon: Icons.check_rounded, onTap: _save, color: color)),
          ]),
        ),
      ),
    );
  }
}

/// Elegir qué hace un paso.
class _StepPicker extends StatelessWidget {
  const _StepPicker();

  @override
  Widget build(BuildContext context) {
    Future<void> pick(Future<Map<String, dynamic>?> Function() f) async {
      final r = await f();
      if (r != null && context.mounted) Navigator.of(context).pop(r);
    }

    final items = <(IconData, String, String, Future<Map<String, dynamic>?> Function())>[
      (Icons.apps_rounded, 'Abrir un programa', 'De los programas del PC', () => _pickFromPc(context, 'apps.all', 'Programa')),
      (Icons.sports_esports_rounded, 'Abrir un juego', 'Steam y Epic', () => _pickFromPc(context, 'games.list', 'Juego')),
      (Icons.public_rounded, 'Abrir una web', 'En el navegador del PC', () => _askText(context, 'Dirección web', 'https://www.youtube.com', 'url')),
      (Icons.volume_up_rounded, 'Volumen general', 'Ponerlo a un nivel', () => _askVolume(context)),
      (Icons.music_note_rounded, 'Música', 'Pausar, siguiente, anterior', () => _askMedia(context)),
      (Icons.keyboard_command_key_rounded, 'Pulsar teclas', 'Atajo de teclado, p. ej. win+d', () => _askText(context, 'Teclas', 'ctrl+shift+m', 'key')),
      (Icons.keyboard_rounded, 'Escribir un texto', 'Donde esté el cursor', () => _askText(context, 'Texto a escribir', 'Hola!', 'text')),
      (Icons.chat_bubble_rounded, 'Mensaje en la pantalla', 'Se ve unos segundos', () => _askText(context, 'Mensaje', 'Ya voy!', 'msg')),
      (Icons.hourglass_bottom_rounded, 'Esperar', 'Antes del siguiente paso', () => _askWait(context)),
      (Icons.power_settings_new_rounded, 'Energía', 'Bloquear, apagar pantalla, suspender…', () => _askPower(context)),
    ];

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
          children: [
            const Text('Añadir paso', style: T.h2),
            const SizedBox(height: 12),
            for (final (icon, title, sub, f) in items)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Icon(icon, color: C.blueSoft),
                title: Text(title, style: T.h3),
                subtitle: Text(sub, style: T.cap),
                onTap: () => pick(f),
              ),
          ],
        ),
      ),
    );
  }
}

Future<Map<String, dynamic>?> _pickFromPc(BuildContext context, String cmd, String what) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: C.popup,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => _PcListSheet(cmd: cmd, what: what),
  );
}

class _PcListSheet extends StatefulWidget {
  const _PcListSheet({required this.cmd, required this.what});
  final String cmd;
  final String what;

  @override
  State<_PcListSheet> createState() => _PcListSheetState();
}

class _PcListSheetState extends State<_PcListSheet> {
  List<dynamic> _items = [];
  bool _loading = true;
  String? _error;
  String _q = '';
  Timer? _debounce;

  bool get _games => widget.cmd == 'games.list';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final r = await Link.instance.call(widget.cmd, _games ? {} : {'q': _q}, const Duration(seconds: 20));
      if (mounted) {
        setState(() {
          _items = r as List;
          _loading = false;
          _error = null;
        });
      }
    } on LinkError catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.toLowerCase();
    final items = _games ? _items.where((g) => (g['name'] as String).toLowerCase().contains(q)).toList() : _items;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.8,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
            child: TextField(
              autofocus: false,
              style: T.b.copyWith(color: C.text),
              decoration: InputDecoration(hintText: 'Buscar ${widget.what.toLowerCase()}…', prefixIcon: const Icon(Icons.search_rounded, color: C.muted)),
              onChanged: (v) {
                setState(() => _q = v);
                if (!_games) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 350), _load);
                }
              },
            ),
          ),
          Expanded(
            child: _loading && _items.isEmpty
                ? const Center(child: CircularProgressIndicator(color: C.blue))
                : _error != null
                    ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: T.b, textAlign: TextAlign.center)))
                    : ListView.builder(
                        itemCount: items.length,
                        itemBuilder: (context, i) {
                          final it = items[i] as Map;
                          final name = it['name'] as String;
                          return ListTile(
                            leading: Icon(_games ? Icons.sports_esports_rounded : Icons.apps_rounded, color: C.blueSoft),
                            title: Text(name, style: T.b.copyWith(color: C.text)),
                            onTap: () => Navigator.of(context).pop({
                              'c': _games ? 'games.launch' : 'apps.launch',
                              'a': {'id': it['id']},
                              'label': 'Abrir $name',
                            }),
                          );
                        },
                      ),
          ),
        ]),
      ),
    );
  }
}

Future<Map<String, dynamic>?> _askText(BuildContext context, String title, String hint, String kind) async {
  final c = TextEditingController();
  final text = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      backgroundColor: C.popup,
      title: Text(title, style: T.h3),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
          controller: c,
          autofocus: true,
          style: T.b.copyWith(color: C.text),
          keyboardType: kind == 'url' ? TextInputType.url : TextInputType.text,
          decoration: InputDecoration(hintText: hint),
        ),
        if (kind == 'key') ...[
          const SizedBox(height: 10),
          const Text('Une teclas con +: ctrl, alt, shift, win, enter, esc, tab, f1…f12, letras y números.', style: T.cap),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
        TextButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Añadir')),
      ],
    ),
  );
  if (text == null || text.isEmpty) return null;
  switch (kind) {
    case 'url':
      final url = text.startsWith('http') ? text : 'https://$text';
      return {'c': 'send.text', 'a': {'text': url, 'open': true}, 'label': 'Abrir $url'};
    case 'key':
      return {'c': 'input.key', 'a': {'combo': text.toLowerCase().replaceAll(' ', '')}, 'label': 'Pulsar ${text.toLowerCase()}'};
    case 'msg':
      return {'c': 'screen.message', 'a': {'text': text, 'seconds': 8, 'sound': false, 'reply': false}, 'label': 'Mensaje: «$text»'};
    default:
      return {'c': 'input.text', 'a': {'text': text}, 'label': 'Escribir «$text»'};
  }
}

Future<Map<String, dynamic>?> _askVolume(BuildContext context) async {
  var v = 50.0;
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) => AlertDialog(
        backgroundColor: C.popup,
        title: Text('Volumen general: ${v.round()} %', style: T.h3),
        content: Slider(value: v, min: 0, max: 100, divisions: 20, activeColor: C.blue, onChanged: (x) => set(() => v = x)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Añadir')),
        ],
      ),
    ),
  );
  if (ok != true) return null;
  return {'c': 'audio.set', 'a': {'id': 'master', 'volume': v / 100, 'muted': false}, 'label': 'Volumen al ${v.round()} %'};
}

Future<Map<String, dynamic>?> _choose(BuildContext context, String title, List<(String, String, Map<String, dynamic>)> options) {
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (d) => SimpleDialog(
      backgroundColor: C.popup,
      title: Text(title, style: T.h3),
      children: [
        for (final (label, c, a) in options)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(d, {'c': c, 'a': a, 'label': label}),
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(label, style: T.b.copyWith(color: C.text))),
          ),
      ],
    ),
  );
}

Future<Map<String, dynamic>?> _askMedia(BuildContext context) => _choose(context, 'Música', [
      ('Pausar / reanudar', 'media', {'key': 'playpause'}),
      ('Siguiente canción', 'media', {'key': 'next'}),
      ('Canción anterior', 'media', {'key': 'prev'}),
      ('Silenciar / quitar silencio', 'media', {'key': 'mute'}),
    ]);

Future<Map<String, dynamic>?> _askWait(BuildContext context) => _choose(context, 'Esperar', [
      ('Esperar 2 segundos', 'wait', {'s': 2}),
      ('Esperar 5 segundos', 'wait', {'s': 5}),
      ('Esperar 10 segundos', 'wait', {'s': 10}),
      ('Esperar 30 segundos', 'wait', {'s': 30}),
      ('Esperar 1 minuto', 'wait', {'s': 60}),
    ]);

Future<Map<String, dynamic>?> _askPower(BuildContext context) => _choose(context, 'Energía', [
      ('Bloquear el PC', 'power', {'action': 'lock'}),
      ('Apagar la pantalla', 'power', {'action': 'screenoff'}),
      ('Suspender el PC', 'power', {'action': 'sleep'}),
      ('Apagar el PC', 'power', {'action': 'shutdown'}),
    ]);
