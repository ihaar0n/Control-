import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../link.dart';
import '../theme.dart';

/// Tarjeta de Inicio: alarma de intruso, mensaje en la pantalla del PC y avisos guardados.
class SecurityCard extends StatefulWidget {
  const SecurityCard({super.key});

  @override
  State<SecurityCard> createState() => _SecurityCardState();
}

class _SecurityCardState extends State<SecurityCard> {
  bool _busy = false;

  Future<void> _arm(bool on) async {
    HapticFeedback.mediumImpact();
    setState(() => _busy = true);
    try {
      final r = await Link.instance.call('security.arm', {'on': on}) as Map;
      Link.instance.status?['armed'] = r['armed'];
      if (mounted) toast(context, on ? 'Alarma activada. Tienes 15 s para alejarte del PC.' : 'Alarma desactivada');
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final armed = Link.instance.status?['armed'] == true;
    return Glass(
      glow: armed ? C.red : null,
      borderColor: armed ? C.red.withAlpha(0x88) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          AnimatedContainer(
            duration: M.medium,
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: (armed ? C.red : C.blue).withAlpha(0x26),
              boxShadow: armed ? [BoxShadow(color: C.red.withAlpha(0x66), blurRadius: 18)] : null,
            ),
            child: Icon(armed ? Icons.shield_rounded : Icons.shield_outlined, color: armed ? C.red : C.blueSoft),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(armed ? 'Alarma activada' : 'Alarma de intruso', style: T.h3),
              const SizedBox(height: 2),
              Text(
                armed ? 'Si alguien toca el PC te llega una foto y se bloquea.' : 'Actívala al irte para saber si alguien usa tu PC.',
                style: T.cap.copyWith(color: C.text2),
              ),
            ]),
          ),
          _busy
              ? const SizedBox(width: 40, height: 24, child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: C.red))))
              : Switch(value: armed, activeThumbColor: Colors.white, activeTrackColor: C.red, onChanged: _arm),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: GhostButton(
              label: 'Mensaje al PC',
              icon: Icons.chat_bubble_rounded,
              onTap: () => showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (_) => const MessageSheet()),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: GhostButton(
              label: 'Ver avisos',
              icon: Icons.photo_library_rounded,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const IntrusionsPage())),
            ),
          ),
        ]),
      ]),
    );
  }
}

/// Escribir un mensaje que sale en grande en la pantalla del PC.
class MessageSheet extends StatefulWidget {
  const MessageSheet({super.key});

  @override
  State<MessageSheet> createState() => _MessageSheetState();
}

class _MessageSheetState extends State<MessageSheet> {
  final _text = TextEditingController();
  bool _sound = true;
  bool _reply = true;
  int _seconds = 0;
  bool _busy = false;

  static const _quick = ['¡No toques mi PC! 😠', 'Ven a cenar 🍽️', 'Vuelvo en 5 minutos', 'Apaga el PC, por favor', '¿Quién está ahí? 👀'];

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    setState(() => _busy = true);
    try {
      final r = await Link.instance.call('screen.message', {'text': t, 'sound': _sound, 'reply': _reply, 'seconds': _seconds});
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      Navigator.pop(context);
      toast(context, r.toString() + (_reply ? '. Si responden, te llega un aviso.' : ''));
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget toggle(String label, bool v, ValueChanged<bool> f) => Row(children: [
          Expanded(child: Text(label, style: T.b)),
          Switch(value: v, activeThumbColor: Colors.white, activeTrackColor: C.blue, onChanged: f),
        ]);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Mensaje en la pantalla del PC', style: T.h2),
          const SizedBox(height: 4),
          const Text('Sale en grande encima de todo lo que haya abierto.', style: T.cap),
          const SizedBox(height: 14),
          TextField(
            controller: _text,
            autofocus: true,
            maxLength: 300,
            minLines: 2,
            maxLines: 4,
            style: T.b.copyWith(color: C.text, fontSize: 17),
            decoration: const InputDecoration(hintText: 'Escribe el mensaje…'),
            onChanged: (_) => setState(() {}),
          ),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final q in _quick)
              Pressable(
                onTap: () => setState(() => _text.text = q),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(color: C.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
                  child: Text(q, style: const TextStyle(fontFamily: T.body, fontSize: 13, fontWeight: FontWeight.w600, color: C.text2)),
                ),
              ),
          ]),
          const SizedBox(height: 10),
          toggle('Con sonido', _sound, (v) => setState(() => _sound = v)),
          toggle('Dejar que respondan desde el PC', _reply, (v) => setState(() => _reply = v)),
          Row(children: [
            const Expanded(child: Text('Se quita solo', style: T.b)),
            for (final s in const [(0, 'No'), (15, '15 s'), (60, '1 min')])
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: ChoiceChip(
                  label: Text(s.$2),
                  selected: _seconds == s.$1,
                  onSelected: (_) => setState(() => _seconds = s.$1),
                  selectedColor: C.blue.withAlpha(0x55),
                ),
              ),
          ]),
          const SizedBox(height: 16),
          PrimaryButton(label: 'Mostrar en el PC', icon: Icons.send_rounded, busy: _busy, onTap: _text.text.trim().isEmpty ? null : _send),
        ]),
      ),
    );
  }
}

/// Historial de la alarma: cuándo, por qué, foto de la webcam y captura.
class IntrusionsPage extends StatefulWidget {
  const IntrusionsPage({super.key});

  @override
  State<IntrusionsPage> createState() => _IntrusionsPageState();
}

class _IntrusionsPageState extends State<IntrusionsPage> {
  List<dynamic>? _events;
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Link.instance.call('security.events') as List;
      if (mounted) setState(() => _events = r);
    } on LinkError catch (e) {
      if (mounted) {
        setState(() => _events = []);
        toast(context, e.message, error: true);
      }
    }
  }

  Future<void> _test() async {
    setState(() => _testing = true);
    try {
      await Link.instance.call('security.test', {}, const Duration(seconds: 30));
      await _load();
      if (mounted) toast(context, 'Prueba hecha: te habrá llegado un aviso con la foto');
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _clear() async {
    try {
      await Link.instance.call('security.clear');
      await _load();
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ev = _events;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: C.bg,
        foregroundColor: C.text,
        title: const Text('Avisos de la alarma', style: T.h3),
        actions: [if (ev != null && ev.isNotEmpty) IconButton(onPressed: _clear, icon: const Icon(Icons.delete_sweep_rounded), tooltip: 'Borrar todo')],
      ),
      body: GlowBackground(
        child: ev == null
            ? const Center(child: CircularProgressIndicator(color: C.blue))
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  Glass(
                    child: Row(children: [
                      const Expanded(child: Text('Haz una prueba: el PC hará una foto y te llegará el aviso, como si alguien lo tocara.', style: T.b)),
                      const SizedBox(width: 10),
                      PrimaryButton(label: 'Probar', expand: false, busy: _testing, onTap: _test),
                    ]),
                  ),
                  const SizedBox(height: 16),
                  if (ev.isEmpty) Padding(padding: const EdgeInsets.all(30), child: Text('Nadie ha tocado tu PC 👌', style: T.b, textAlign: TextAlign.center)),
                  for (var i = 0; i < ev.length; i++) Padding(padding: const EdgeInsets.only(bottom: 12), child: Reveal(index: i, child: _EventCard(e: ev[i] as Map))),
                ],
              ),
      ),
    );
  }
}

class _EventCard extends StatelessWidget {
  const _EventCard({required this.e});
  final Map e;

  @override
  Widget build(BuildContext context) {
    final d = DateTime.fromMillisecondsSinceEpoch(e['when'] as int);
    final when = '${d.day}/${d.month} a las ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return Glass(
      borderColor: C.red.withAlpha(0x55),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.warning_amber_rounded, color: C.red),
          const SizedBox(width: 10),
          Expanded(child: Text(e['reason'] as String, style: T.h3)),
        ]),
        const SizedBox(height: 4),
        Text(when, style: T.cap),
        const SizedBox(height: 12),
        Row(children: [
          if (e['cam'] == true) Expanded(child: _Photo(id: e['id'] as String, kind: 'cam', label: 'Webcam')),
          if (e['cam'] == true && e['screen'] == true) const SizedBox(width: 8),
          if (e['screen'] == true) Expanded(child: _Photo(id: e['id'] as String, kind: 'screen', label: 'Pantalla')),
          if (e['cam'] != true && e['screen'] != true) const Text('Sin fotos (el PC estaba bloqueado y no hay webcam).', style: T.cap),
        ]),
      ]),
    );
  }
}

class _Photo extends StatefulWidget {
  const _Photo({required this.id, required this.kind, required this.label});
  final String id;
  final String kind;
  final String label;

  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> {
  static final Map<String, Uint8List> _cache = {};
  Uint8List? _img;

  @override
  void initState() {
    super.initState();
    final k = '${widget.id}-${widget.kind}';
    _img = _cache[k];
    if (_img == null) {
      Link.instance.call('security.image', {'id': widget.id, 'kind': widget.kind}, const Duration(seconds: 25)).then((r) {
        final b = base64Decode(r as String);
        _cache[k] = b;
        if (mounted) setState(() => _img = b);
      }).catchError((_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _img == null
          ? null
          : () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => Scaffold(
                  backgroundColor: Colors.black,
                  appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: Text(widget.label)),
                  body: Center(child: InteractiveViewer(maxScale: 6, child: Image.memory(_img!))),
                ),
              )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AspectRatio(
            aspectRatio: 4 / 3,
            child: _img == null
                ? Container(color: C.panelHi, child: const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: C.blue))))
                : Image.memory(_img!, fit: BoxFit.cover, gaplessPlayback: true),
          ),
        ),
        const SizedBox(height: 4),
        Text(widget.label, style: T.cap),
      ]),
    );
  }
}
