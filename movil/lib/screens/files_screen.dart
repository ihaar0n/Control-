import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../link.dart';
import '../native.dart';
import '../theme.dart';
import '../widgets/header.dart';
import 'send_screen.dart';

/// Archivos: mandar al PC o explorar el PC y bajar al móvil.
class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key, this.startOnSend = false});
  final bool startOnSend;

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  late bool _send = widget.startOnSend;

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      const ScreenHeader(title: 'Archivos'),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
        child: Container(
          height: 46,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(color: C.panel, borderRadius: BorderRadius.circular(15), border: Border.all(color: C.line)),
          child: LayoutBuilder(builder: (context, c) {
            final w = c.maxWidth / 2;
            return Stack(children: [
              AnimatedPositioned(
                duration: M.medium,
                curve: M.ease,
                left: _send ? w : 0,
                top: 0,
                bottom: 0,
                width: w,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    gradient: const LinearGradient(colors: [Color(0x442F7BFF), Color(0x22FF3B4E)]),
                    border: Border.all(color: const Color(0x662F7BFF)),
                  ),
                ),
              ),
              Row(children: [
                for (final (v, label, icon) in [(false, 'Bajar del PC', Icons.download_rounded), (true, 'Enviar al PC', Icons.upload_rounded)])
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _send = v);
                      },
                      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(icon, size: 18, color: _send == v ? C.text : C.muted),
                        const SizedBox(width: 6),
                        Text(label,
                            style: TextStyle(fontFamily: T.body, fontSize: 13.5, fontWeight: FontWeight.w700, color: _send == v ? C.text : C.muted)),
                      ]),
                    ),
                  ),
              ]),
            ]);
          }),
        ),
      ),
      Expanded(
        child: IndexedStack(index: _send ? 1 : 0, children: const [_PcBrowser(), SendScreen(embedded: true)]),
      ),
    ]);
  }
}

class _PcBrowser extends StatefulWidget {
  const _PcBrowser();

  @override
  State<_PcBrowser> createState() => _PcBrowserState();
}

class _PcBrowserState extends State<_PcBrowser> {
  String? _path;
  String? _parent;
  List<dynamic> _items = [];
  bool _loading = false;

  // descarga en curso
  String? _dlName;
  double _dlProgress = 0;

  @override
  void initState() {
    super.initState();
    _open(null);
  }

  Future<void> _open(String? path) async {
    if (!Link.instance.pcOnline) {
      return;
    }
    setState(() => _loading = true);
    try {
      if (path == null) {
        final r = await Link.instance.call('files.roots') as List;
        setState(() {
          _path = null;
          _parent = null;
          _items = r;
        });
      } else {
        final r = await Link.instance.call('files.list', {'path': path}) as Map;
        setState(() {
          _path = r['path'] as String;
          _parent = r['parent'] as String?;
          _items = r['items'] as List;
        });
      }
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _back() {
    if (_path == null) return;
    // Al subir desde la raíz de un disco o carpeta especial, vuelve a «Inicio».
    _open(_parent);
  }

  IconData _iconFor(Map it) {
    if (it['dir'] == true) return Icons.folder_rounded;
    final n = (it['name'] as String).toLowerCase();
    final ext = n.contains('.') ? n.substring(n.lastIndexOf('.') + 1) : '';
    return switch (ext) {
      'mp4' || 'mkv' || 'mov' || 'avi' || 'webm' => Icons.movie_rounded,
      'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'bmp' || 'heic' => Icons.image_rounded,
      'mp3' || 'wav' || 'flac' || 'm4a' || 'ogg' => Icons.music_note_rounded,
      'pdf' => Icons.picture_as_pdf_rounded,
      'zip' || 'rar' || '7z' => Icons.folder_zip_rounded,
      'exe' || 'msi' => Icons.terminal_rounded,
      'apk' => Icons.android_rounded,
      'txt' || 'md' || 'doc' || 'docx' => Icons.description_rounded,
      _ => Icons.insert_drive_file_rounded,
    };
  }

  IconData _rootIcon(String? k) => switch (k) {
        'desktop' => Icons.desktop_windows_rounded,
        'download' => Icons.download_rounded,
        'doc' => Icons.description_rounded,
        'image' => Icons.image_rounded,
        'video' => Icons.movie_rounded,
        'music' => Icons.music_note_rounded,
        _ => Icons.storage_rounded,
      };

  String _join(String dir, String name) => dir.endsWith('\\') ? '$dir$name' : '$dir\\$name';

  Future<void> _fileSheet(Map it) async {
    final full = _join(_path!, it['name'] as String);
    final size = (it['size'] as num?)?.toInt() ?? 0;
    await showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(_iconFor(it), color: C.blueSoft, size: 30),
              const SizedBox(width: 12),
              Expanded(child: Text(it['name'] as String, style: T.h3, maxLines: 2, overflow: TextOverflow.ellipsis)),
            ]),
            const SizedBox(height: 6),
            Text(fmtBytes(size), style: T.cap),
            const SizedBox(height: 20),
            PrimaryButton(
              label: 'Bajar al móvil',
              icon: Icons.download_rounded,
              onTap: () {
                Navigator.pop(c);
                _download(full, it['name'] as String, size);
              },
            ),
            const SizedBox(height: 10),
            Center(
              child: GhostButton(
                label: 'Abrir en el PC',
                icon: Icons.open_in_new_rounded,
                onTap: () async {
                  Navigator.pop(c);
                  try {
                    await Link.instance.call('files.open', {'path': full});
                    if (mounted) toast(context, 'Abierto en el PC');
                  } on LinkError catch (e) {
                    if (mounted) toast(context, e.message, error: true);
                  }
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _download(String full, String name, int size) async {
    if (_dlName != null) {
      toast(context, 'Espera a que termine la descarga en curso', error: true);
      return;
    }
    setState(() {
      _dlName = name;
      _dlProgress = 0;
    });
    try {
      final tmp = await Native.tempDir();
      final local = await Link.instance.downloadFile(full, name, size, tmp, (p) {
        if (mounted) setState(() => _dlProgress = p);
      });
      final uri = await Native.saveToDownloads(local, name);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('$name guardado en Descargas/control'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: C.line)),
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 96),
        action: SnackBarAction(label: 'Abrir', textColor: C.blueSoft, onPressed: () => Native.openFile(uri, name).catchError((_) {})),
        duration: const Duration(seconds: 6),
      ));
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } catch (e) {
      if (mounted) toast(context, 'No se pudo bajar: $e', error: true);
    } finally {
      if (mounted) setState(() => _dlName = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Link.instance,
      builder: (context, _) {
        if (!Link.instance.pcOnline) {
          return const Padding(padding: EdgeInsets.all(16), child: Align(alignment: Alignment.topCenter, child: OfflineCard()));
        }
        return PopScope(
          canPop: _path == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _back();
          },
          child: Column(children: [
            // Ruta actual
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 16, 4),
              child: Row(children: [
                AnimatedOpacity(
                  duration: M.fast,
                  opacity: _path == null ? 0.3 : 1,
                  child: IconButton(onPressed: _path == null ? null : _back, icon: const Icon(Icons.arrow_back_rounded, color: C.text)),
                ),
                Expanded(
                  child: Text(
                    _path ?? 'Tu PC',
                    style: T.b.copyWith(color: C.text, fontWeight: FontWeight.w700),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (_path != null)
                  IconButton(onPressed: () => _open(null), icon: const Icon(Icons.home_rounded, color: C.text2), tooltip: 'Inicio'),
              ]),
            ),
            if (_dlName != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Glass(
                  glow: C.blue,
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Bajando $_dlName', style: T.b.copyWith(color: C.text), maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(value: _dlProgress, minHeight: 8, color: C.blue, backgroundColor: C.panelHi),
                    ),
                    const SizedBox(height: 4),
                    Text('${(_dlProgress * 100).round()}%', style: T.cap),
                  ]),
                ),
              ),
            Expanded(
              child: _loading && _items.isEmpty
                  ? const Center(child: CircularProgressIndicator(color: C.blue))
                  : RefreshIndicator(
                      color: C.blue,
                      backgroundColor: C.popup,
                      onRefresh: () => _open(_path),
                      child: AnimatedSwitcher(
                        duration: M.medium,
                        child: ListView.builder(
                          key: ValueKey(_path ?? 'roots'),
                          padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(context).padding.bottom + 100),
                          itemCount: _items.isEmpty ? 1 : _items.length,
                          itemBuilder: (context, i) {
                            if (_items.isEmpty) {
                              return Padding(padding: const EdgeInsets.all(30), child: Text('Carpeta vacía', style: T.b, textAlign: TextAlign.center));
                            }
                            final it = _items[i] as Map;
                            final isRoot = _path == null;
                            final isDir = isRoot || it['dir'] == true;
                            final sub = isRoot
                                ? (it['free'] != null ? '${fmtBytes(it['free'] as num)} libres de ${fmtBytes(it['total'] as num)}' : (it['path'] as String))
                                : isDir
                                    ? null
                                    : '${fmtBytes((it['size'] as num?) ?? 0)} · ${_date((it['mtime'] as num?)?.toInt())}';
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Reveal(
                                index: i < 8 ? i : 8,
                                child: Glass(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                  radius: 16,
                                  onTap: () {
                                    if (isRoot) {
                                      _open(it['path'] as String);
                                    } else if (isDir) {
                                      _open(_join(_path!, it['name'] as String));
                                    } else {
                                      _fileSheet(it);
                                    }
                                  },
                                  child: Row(children: [
                                    Icon(isRoot ? _rootIcon(it['icon'] as String?) : _iconFor(it), color: isDir ? C.blueSoft : C.text2, size: 24),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                        Text(it['name'] as String, style: T.b.copyWith(color: C.text, fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
                                        if (sub != null) Text(sub, style: T.cap, maxLines: 1, overflow: TextOverflow.ellipsis),
                                      ]),
                                    ),
                                    if (isDir) const Icon(Icons.chevron_right_rounded, color: C.muted),
                                  ]),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
            ),
          ]),
        );
      },
    );
  }

  String _date(int? ms) {
    if (ms == null) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month && d.day == now.day) {
      return 'hoy ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    }
    return '${d.day}/${d.month}/${d.year}';
  }
}
