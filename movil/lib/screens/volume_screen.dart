import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../link.dart';
import '../theme.dart';
import '../widgets/header.dart';

class VolumeScreen extends StatefulWidget {
  const VolumeScreen({super.key});

  @override
  State<VolumeScreen> createState() => _VolumeScreenState();
}

class _VolumeScreenState extends State<VolumeScreen> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = true;
  Timer? _poll;
  DateTime _lastTouch = DateTime(2000);
  static final Map<String, Uint8List> _icons = {};

  @override
  void initState() {
    super.initState();
    _load();
    // Mientras miras la pantalla, se actualiza (apps que empiezan o dejan de sonar).
    _poll = Timer.periodic(const Duration(seconds: 4), (_) {
      if (DateTime.now().difference(_lastTouch) > const Duration(seconds: 3)) _load(quiet: true);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!Link.instance.pcOnline) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (!quiet) setState(() => _loading = _data == null);
    try {
      final r = await Link.instance.call('audio.list');
      if (!mounted) return;
      setState(() {
        _data = Map<String, dynamic>.from(r as Map);
        _error = null;
        _loading = false;
      });
    } on LinkError catch (e) {
      if (mounted) setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Uint8List? _icon(Map a) {
    final id = a['id'] as String;
    final b = a['icon'] as String?;
    if (b == null) return null;
    return _icons.putIfAbsent(id, () => base64Decode(b));
  }

  Future<void> _media(String key) async {
    HapticFeedback.lightImpact();
    try {
      await Link.instance.call('media', {'key': key});
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final apps = (d?['apps'] as List?) ?? const [];
    return ListenableBuilder(
      listenable: Link.instance,
      builder: (context, _) => RefreshIndicator(
        color: C.blue,
        backgroundColor: C.popup,
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 120),
          children: [
            const ScreenHeader(title: 'Volumen'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(children: [
                const SizedBox(height: 6),
                if (!Link.instance.pcOnline)
                  const OfflineCard()
                else if (_loading)
                  const Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator(color: C.blue))
                else if (_error != null && d == null)
                  Glass(child: Text(_error!, style: T.b))
                else if (d != null) ...[
                  Reveal(
                    index: 0,
                    child: Glass(
                      glow: C.blue,
                      padding: const EdgeInsets.fromLTRB(20, 18, 14, 14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('VOLUMEN GENERAL', style: T.label),
                        const SizedBox(height: 2),
                        Text((d['device'] ?? '') as String, style: T.cap, maxLines: 1, overflow: TextOverflow.ellipsis),
                        _VolumeRow(
                          id: 'master',
                          volume: (d['master'] as num).toDouble(),
                          muted: d['muted'] == true,
                          big: true,
                          onTouch: () => _lastTouch = DateTime.now(),
                        ),
                        const Divider(color: C.line, height: 18),
                        Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                          _MediaButton(icon: Icons.skip_previous_rounded, onTap: () => _media('prev')),
                          _MediaButton(icon: Icons.play_arrow_rounded, big: true, onTap: () => _media('playpause')),
                          _MediaButton(icon: Icons.skip_next_rounded, onTap: () => _media('next')),
                        ]),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Align(alignment: Alignment.centerLeft, child: Text('APPS QUE SUENAN', style: T.label)),
                  const SizedBox(height: 10),
                  if (apps.isEmpty)
                    Glass(child: Text('Ahora mismo ninguna app está usando el sonido.', style: T.b)),
                  for (var i = 0; i < apps.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Reveal(
                        index: i + 1,
                        child: Glass(
                          padding: const EdgeInsets.fromLTRB(16, 14, 10, 8),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              _AppIcon(bytes: _icon(apps[i] as Map)),
                              const SizedBox(width: 12),
                              Expanded(child: Text((apps[i] as Map)['name'] as String, style: T.h3, overflow: TextOverflow.ellipsis)),
                            ]),
                            _VolumeRow(
                              key: ValueKey((apps[i] as Map)['id']),
                              id: (apps[i] as Map)['id'] as String,
                              volume: ((apps[i] as Map)['volume'] as num).toDouble(),
                              muted: (apps[i] as Map)['muted'] == true,
                              onTouch: () => _lastTouch = DateTime.now(),
                            ),
                          ]),
                        ),
                      ),
                    ),
                ],
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppIcon extends StatelessWidget {
  const _AppIcon({required this.bytes});
  final Uint8List? bytes;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      height: 38,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(color: C.panelHi, borderRadius: BorderRadius.circular(11)),
      child: bytes == null ? const Icon(Icons.music_note_rounded, color: C.blueSoft, size: 22) : Image.memory(bytes!, gaplessPlayback: true, filterQuality: FilterQuality.medium),
    );
  }
}

class _MediaButton extends StatelessWidget {
  const _MediaButton({required this.icon, required this.onTap, this.big = false});
  final IconData icon;
  final VoidCallback onTap;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final s = big ? 62.0 : 48.0;
    return Pressable(
      onTap: onTap,
      scale: 0.9,
      child: Container(
        width: s,
        height: s,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: big ? const LinearGradient(colors: [C.blueHi, C.blue]) : null,
          color: big ? null : C.panelHi,
          boxShadow: big ? [BoxShadow(color: C.blue.withAlpha(0x66), blurRadius: 20)] : null,
        ),
        child: Icon(icon, color: Colors.white, size: big ? 34 : 26),
      ),
    );
  }
}

/// Deslizador que manda el volumen al PC sin saturar (máx. cada 120 ms) y silencia con un toque.
class _VolumeRow extends StatefulWidget {
  const _VolumeRow({super.key, required this.id, required this.volume, required this.muted, required this.onTouch, this.big = false});
  final String id;
  final double volume;
  final bool muted;
  final bool big;
  final VoidCallback onTouch;

  @override
  State<_VolumeRow> createState() => _VolumeRowState();
}

class _VolumeRowState extends State<_VolumeRow> {
  late double _v = widget.volume;
  late bool _muted = widget.muted;
  bool _dragging = false;
  DateTime _lastSend = DateTime(2000);
  Timer? _trailing;

  @override
  void didUpdateWidget(covariant _VolumeRow old) {
    super.didUpdateWidget(old);
    if (!_dragging) {
      _v = widget.volume;
      _muted = widget.muted;
    }
  }

  @override
  void dispose() {
    _trailing?.cancel();
    super.dispose();
  }

  void _send({bool force = false}) {
    final now = DateTime.now();
    _trailing?.cancel();
    if (force || now.difference(_lastSend) > const Duration(milliseconds: 120)) {
      _lastSend = now;
      Link.instance.call('audio.set', {'id': widget.id, 'volume': _v}).catchError((_) => null);
    } else {
      _trailing = Timer(const Duration(milliseconds: 130), () => _send(force: true));
    }
  }

  Future<void> _toggleMute() async {
    HapticFeedback.selectionClick();
    widget.onTouch();
    setState(() => _muted = !_muted);
    try {
      await Link.instance.call('audio.set', {'id': widget.id, 'muted': _muted});
    } on LinkError catch (e) {
      if (mounted) {
        setState(() => _muted = !_muted);
        toast(context, e.message, error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pct = (_v * 100).round();
    return Row(children: [
      IconButton(
        onPressed: _toggleMute,
        icon: AnimatedSwitcher(
          duration: M.fast,
          child: Icon(
            _muted ? Icons.volume_off_rounded : (pct == 0 ? Icons.volume_mute_rounded : pct < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded),
            key: ValueKey('$_muted${pct ~/ 50}'),
            color: _muted ? C.red : C.text2,
          ),
        ),
      ),
      Expanded(
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: widget.big ? 10 : 6,
            activeTrackColor: _muted ? C.muted : C.blue,
            thumbShape: RoundSliderThumbShape(enabledThumbRadius: widget.big ? 12 : 9),
          ),
          child: Slider(
            value: _v.clamp(0.0, 1.0),
            onChangeStart: (_) {
              _dragging = true;
              widget.onTouch();
            },
            onChanged: (v) {
              widget.onTouch();
              setState(() => _v = v);
              if ((v * 100).round() % 10 == 0) HapticFeedback.selectionClick();
              _send();
            },
            onChangeEnd: (_) {
              _dragging = false;
              _send(force: true);
            },
          ),
        ),
      ),
      SizedBox(
        width: 46,
        child: Text('$pct%', textAlign: TextAlign.right, style: T.h3.copyWith(fontSize: widget.big ? 18 : 14.5, color: _muted ? C.muted : C.text)),
      ),
      const SizedBox(width: 6),
    ]);
  }
}
