import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../link.dart';
import '../main.dart' show sharedItem;
import '../native.dart';
import '../theme.dart';
import '../widgets/header.dart';

class _Sent {
  _Sent(this.text, this.isFile, this.result);
  final String text;
  final bool isFile;
  final String result;
  final DateTime at = DateTime.now();
}

class SendScreen extends StatefulWidget {
  const SendScreen({super.key, this.embedded = false});

  /// Dentro de «Archivos»: sin cabecera propia.
  final bool embedded;

  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  final _text = TextEditingController();
  static final List<_Sent> _history = [];
  bool _sendingText = false;
  double? _progress;
  String? _fileName;
  bool _open = true;

  @override
  void initState() {
    super.initState();
    sharedItem.addListener(_takeShared);
    _takeShared();
  }

  @override
  void dispose() {
    sharedItem.removeListener(_takeShared);
    _text.dispose();
    super.dispose();
  }

  void _takeShared() {
    final s = sharedItem.value;
    if (s == null) return;
    sharedItem.value = null;
    if (s['type'] == 'text') {
      _text.text = s['value'] ?? '';
      setState(() {});
    } else if (s['type'] == 'file') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _sendFile(s['path']!, s['name'] ?? 'archivo'));
    }
  }

  bool get _isLink {
    final u = Uri.tryParse(_text.text.trim());
    return u != null && (u.scheme == 'http' || u.scheme == 'https') && u.host.isNotEmpty;
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    if (d?.text != null) setState(() => _text.text = d!.text!);
  }

  Future<void> _sendText() async {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    setState(() => _sendingText = true);
    try {
      final r = await Link.instance.call('send.text', {'text': t, if (_isLink) 'open': _open});
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      _history.insert(0, _Sent(t, false, r.toString()));
      _text.clear();
      toast(context, r.toString());
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _sendingText = false);
    }
  }

  Future<void> _pick() async {
    final f = await Native.pickFile();
    if (f == null) return;
    await _sendFile(f['path'] as String, f['name'] as String);
  }

  Future<void> _sendFile(String path, String name) async {
    setState(() {
      _progress = 0;
      _fileName = name;
    });
    try {
      final saved = await Link.instance.sendFile(path, name, (p) {
        if (mounted) setState(() => _progress = p);
      });
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      _history.insert(0, _Sent(name, true, 'Guardado como $saved'));
      toast(context, 'Archivo enviado al PC');
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } catch (e) {
      if (mounted) toast(context, 'No se pudo enviar: $e', error: true);
    } finally {
      // Borra la copia temporal si venía de "Compartir".
      try {
        if (path.contains('/cache/')) await File(path).delete();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _progress = null;
          _fileName = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Link.instance,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.only(bottom: 120),
        children: [
          if (!widget.embedded) const ScreenHeader(title: 'Enviar al PC'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(height: 6),
              if (!Link.instance.pcOnline) ...[const OfflineCard(), const SizedBox(height: 12)],
              Reveal(
                index: 0,
                child: Glass(
                  glow: C.blue,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const Icon(Icons.link_rounded, color: C.blueSoft),
                      const SizedBox(width: 10),
                      const Expanded(child: Text('Enlace o texto', style: T.h3)),
                      TextButton.icon(
                        onPressed: _paste,
                        icon: const Icon(Icons.content_paste_rounded, size: 18, color: C.blueSoft),
                        label: const Text('Pegar', style: TextStyle(color: C.blueSoft, fontWeight: FontWeight.w700)),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _text,
                      minLines: 2,
                      maxLines: 6,
                      style: T.b.copyWith(color: C.text),
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(hintText: 'Un enlace de YouTube, una dirección, una contraseña de Wi-Fi…'),
                    ),
                    AnimatedSize(
                      duration: M.medium,
                      curve: M.ease,
                      child: _isLink
                          ? Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Row(children: [
                                Switch(value: _open, activeThumbColor: Colors.white, activeTrackColor: C.blue, onChanged: (v) => setState(() => _open = v)),
                                const SizedBox(width: 6),
                                const Expanded(child: Text('Abrirlo en el navegador del PC', style: T.b)),
                              ]),
                            )
                          : Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text('El texto se copiará al portapapeles del PC.', style: T.cap),
                            ),
                    ),
                    const SizedBox(height: 14),
                    PrimaryButton(
                      label: _isLink && _open ? 'Abrir en el PC' : 'Enviar',
                      icon: Icons.send_rounded,
                      busy: _sendingText,
                      onTap: _text.text.trim().isEmpty ? null : _sendText,
                    ),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              Reveal(
                index: 1,
                child: Glass(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Row(children: [
                      Icon(Icons.attach_file_rounded, color: C.blueSoft),
                      SizedBox(width: 10),
                      Text('Archivo', style: T.h3),
                    ]),
                    const SizedBox(height: 6),
                    Text(
                      Link.instance.mode == LinkMode.wifi
                          ? 'En el Wi-Fi de casa: sin límite de tamaño.'
                          : 'Fuera de casa: hasta 10 MB (fotos, PDF, documentos).',
                      style: T.cap,
                    ),
                    const SizedBox(height: 14),
                    AnimatedSwitcher(
                      duration: M.medium,
                      child: _progress == null
                          ? GhostButton(key: const ValueKey('pick'), label: 'Elegir archivo', icon: Icons.folder_open_rounded, onTap: _pick)
                          : Column(key: const ValueKey('prog'), crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(_fileName ?? '', style: T.b.copyWith(color: C.text), maxLines: 1, overflow: TextOverflow.ellipsis),
                              const SizedBox(height: 10),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: TweenAnimationBuilder<double>(
                                  tween: Tween(end: _progress),
                                  duration: M.fast,
                                  builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 10, color: C.blue, backgroundColor: C.panelHi),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text('${((_progress ?? 0) * 100).round()}%', style: T.cap),
                            ]),
                    ),
                    const SizedBox(height: 8),
                    const Text('Consejo: en cualquier app, toca «Compartir» › control para mandarlo directo.', style: T.cap),
                  ]),
                ),
              ),
              if (_history.isNotEmpty) ...[
                const SizedBox(height: 22),
                const Text('ENVIADO HOY', style: T.label),
                const SizedBox(height: 10),
                for (final h in _history.take(12))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Glass(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: Row(children: [
                        Icon(h.isFile ? Icons.insert_drive_file_rounded : Icons.link_rounded, color: C.blueSoft, size: 20),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(h.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.b.copyWith(color: C.text)),
                            Text(h.result, style: T.cap),
                          ]),
                        ),
                        Text('${h.at.hour.toString().padLeft(2, '0')}:${h.at.minute.toString().padLeft(2, '0')}', style: T.cap),
                      ]),
                    ),
                  ),
              ],
            ]),
          ),
        ],
      ),
    );
  }
}
