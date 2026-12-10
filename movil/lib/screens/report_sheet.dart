import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../app_info.dart';
import '../link.dart';
import '../native.dart';
import '../theme.dart';

/// Mandar un error, una idea u otra cosa al Discord del creador (llega como ticket).
/// [from] es la pantalla desde la que se abre (para saber dónde pasó).
Future<void> showReportSheet(BuildContext context, {String? from}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.popup,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _ReportSheet(from: from),
    );

class _ReportSheet extends StatefulWidget {
  const _ReportSheet({this.from});
  final String? from;

  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  final _text = TextEditingController();
  String _kind = 'error';
  Uint8List? _image;
  bool _sending = false;
  String? _device;

  @override
  void initState() {
    super.initState();
    Native.deviceInfo().then((d) {
      if (mounted) setState(() => _device = d);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    HapticFeedback.selectionClick();
    try {
      final f = await Native.pickImage();
      if (f == null) return;
      final bytes = await Native.compressImage(f['path'] as String);
      if (mounted) setState(() => _image = bytes);
    } catch (e) {
      if (mounted) toast(context, 'No se pudo usar esa imagen', error: true);
    }
  }

  Future<String> _installId() async {
    final p = await SharedPreferences.getInstance();
    var id = p.getString('install_id');
    if (id == null) {
      final r = Random.secure();
      id = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await p.setString('install_id', id);
    }
    return id;
  }

  /// Contexto útil para entender el fallo (nada personal).
  Future<Map<String, dynamic>> _context() async {
    final l = Link.instance;
    final p = await SharedPreferences.getInstance();
    return {
      if (widget.from != null) 'seccion': widget.from,
      'conexion': switch (l.mode) { LinkMode.wifi => 'Wi-Fi', LinkMode.remote => 'Internet', LinkMode.connecting => 'Conectando', LinkMode.offline => 'Sin conexión' },
      'emparejado': l.paired,
      'pcOnline': l.pcOnline,
      'segundoPlano': p.getBool('bg_on') ?? false,
      'idioma': Platform.localeName,
    };
  }

  Future<void> _send() async {
    final msg = _text.text.trim();
    if (msg.length < 3) {
      toast(context, 'Cuéntanos un poco más', error: true);
      return;
    }
    setState(() => _sending = true);
    try {
      final r = await http
          .post(
            Uri.parse('${AppInfo.reportUrl}/functions/v1/report'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${AppInfo.reportKey}',
              'apikey': AppInfo.reportKey,
            },
            body: jsonEncode({
              'kind': _kind,
              'message': msg,
              'device': _device ?? Platform.operatingSystem,
              'version': AppInfo.version,
              'install': await _installId(),
              'info': await _context(),
              if (_image != null) 'image': base64Encode(_image!),
            }),
          )
          .timeout(const Duration(seconds: 30));
      final j = r.body.isEmpty ? {} : jsonDecode(r.body) as Map;
      if (!mounted) return;
      if (r.statusCode == 200 && j['ok'] == true) {
        HapticFeedback.mediumImpact();
        Navigator.pop(context);
        toast(context, '¡Enviado! Tu ticket es ${j['ticket']}. Gracias 🙌');
      } else {
        toast(context, (j['error'] as String?) ?? 'No se pudo enviar (${r.statusCode})', error: true);
      }
    } catch (_) {
      if (mounted) toast(context, 'Sin conexión a Internet. Prueba otra vez.', error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const kinds = [
      ('error', 'Algo falla', Icons.bug_report_rounded, C.red),
      ('idea', 'Una idea', Icons.lightbulb_rounded, C.blue),
      ('otro', 'Otra cosa', Icons.chat_bubble_rounded, C.blueSoft),
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            const Text('Reportar o sugerir', style: T.h2),
            const SizedBox(height: 4),
            const Text('Llega al Discord del creador como un ticket. No se manda nada personal.', style: T.cap),
            const SizedBox(height: 16),
            Row(children: [
              for (final (id, label, icon, color) in kinds)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: id == 'otro' ? 0 : 8),
                    child: Pressable(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _kind = id);
                      },
                      child: AnimatedContainer(
                        duration: M.fast,
                        curve: M.ease,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        decoration: BoxDecoration(
                          color: _kind == id ? color.withAlpha(0x2A) : C.panel,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: _kind == id ? color : C.line),
                        ),
                        child: Column(children: [
                          Icon(icon, color: _kind == id ? color : C.muted),
                          const SizedBox(height: 6),
                          Text(label, style: T.cap.copyWith(color: _kind == id ? C.text : C.text2, fontWeight: FontWeight.w700)),
                        ]),
                      ),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 14),
            TextField(
              controller: _text,
              minLines: 4,
              maxLines: 8,
              maxLength: 2000,
              textCapitalization: TextCapitalization.sentences,
              style: T.b.copyWith(color: C.text),
              decoration: InputDecoration(
                hintText: _kind == 'error'
                    ? '¿Qué ha pasado? ¿Qué estabas haciendo? Cuanto más detalle, antes se arregla.'
                    : _kind == 'idea'
                        ? '¿Qué te gustaría que hiciera control?'
                        : 'Escribe lo que quieras contar',
              ),
            ),
            const SizedBox(height: 4),
            if (_image != null)
              Stack(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.memory(_image!, height: 140, width: double.infinity, fit: BoxFit.cover),
                ),
                Positioned(
                  right: 6,
                  top: 6,
                  child: IconButton.filledTonal(
                    onPressed: () => setState(() => _image = null),
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'Quitar captura',
                  ),
                ),
              ])
            else
              GhostButton(label: 'Añadir captura (opcional)', icon: Icons.add_photo_alternate_rounded, onTap: _pickImage),
            const SizedBox(height: 12),
            Row(children: [
              const Icon(Icons.info_outline_rounded, size: 16, color: C.muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text('Se envía también: ${_device ?? 'tu modelo de móvil'} · control ${AppInfo.version} · estado de la conexión con el PC. Nada personal.', style: T.cap),
              ),
            ]),
            const SizedBox(height: 16),
            PrimaryButton(label: 'Enviar', icon: Icons.send_rounded, busy: _sending, onTap: _sending ? null : _send),
          ]),
        ),
      ),
    );
  }
}
