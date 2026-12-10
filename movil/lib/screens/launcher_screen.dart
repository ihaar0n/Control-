import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../link.dart';
import '../theme.dart';
import '../widgets/header.dart';
import 'macros_screen.dart';

class LauncherScreen extends StatefulWidget {
  const LauncherScreen({super.key});

  @override
  State<LauncherScreen> createState() => _LauncherScreenState();
}

class _LauncherScreenState extends State<LauncherScreen> {
  static List<dynamic>? _favs;
  static final Map<String, Uint8List> _icons = {};
  bool _loading = false;
  String? _launching;
  static int _tab = 0; // 0 programas · 1 juegos · 2 atajos

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!Link.instance.pcOnline) return;
    setState(() => _loading = _favs == null);
    try {
      final r = await Link.instance.call('apps.favorites');
      if (!mounted) return;
      setState(() {
        _favs = r as List;
        _loading = false;
      });
    } on LinkError catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      toast(context, e.message, error: true);
    }
  }

  Uint8List? _icon(Map f) {
    final b = f['icon'] as String?;
    if (b == null) return null;
    return _icons.putIfAbsent(f['id'] as String, () => base64Decode(b));
  }

  Future<void> _launch(Map f) async {
    HapticFeedback.mediumImpact();
    setState(() => _launching = f['id'] as String);
    try {
      final name = await Link.instance.call('apps.launch', {'id': f['id']});
      if (mounted) toast(context, 'Abriendo $name en el PC');
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      await Future.delayed(const Duration(milliseconds: 500));
      if (mounted) setState(() => _launching = null);
    }
  }

  Future<void> _openAll() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _AllAppsSheet(),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final favs = _favs ?? const [];
    return ListenableBuilder(
      listenable: Link.instance,
      builder: (context, _) => RefreshIndicator(
        color: C.blue,
        backgroundColor: C.popup,
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 120),
          children: [
            ScreenHeader(
              title: 'Lanzador',
              trailing: IconButton(
                onPressed: Link.instance.pcOnline ? _openAll : null,
                icon: const Icon(Icons.add_circle_outline_rounded, color: C.blueSoft),
                tooltip: 'Añadir programas',
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
              child: _Tabs(
                tab: _tab,
                onChanged: (g) {
                  HapticFeedback.selectionClick();
                  setState(() => _tab = g);
                },
              ),
            ),
            if (_tab == 2)
              const MacrosView()
            else if (_tab == 1)
              const _GamesGrid()
            else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(children: [
                const SizedBox(height: 6),
                if (!Link.instance.pcOnline && _favs == null) const OfflineCard(),
                if (_loading) const Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator(color: C.blue)),
                if (_favs != null)
                  GridView.builder(
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: favs.length + 1,
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 0.92,
                    ),
                    itemBuilder: (context, i) {
                      if (i == favs.length) {
                        return Reveal(
                          index: i,
                          child: Glass(
                            onTap: _openAll,
                            padding: const EdgeInsets.all(10),
                            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                              Container(
                                width: 52,
                                height: 52,
                                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: C.blueSoft.withAlpha(0x66), width: 1.5)),
                                child: const Icon(Icons.add_rounded, color: C.blueSoft, size: 28),
                              ),
                              const SizedBox(height: 10),
                              Text('Añadir', style: T.cap.copyWith(color: C.blueSoft, fontWeight: FontWeight.w700)),
                            ]),
                          ),
                        );
                      }
                      final f = favs[i] as Map;
                      final busy = _launching == f['id'];
                      final icon = _icon(f);
                      return Reveal(
                        index: i,
                        child: Glass(
                          onTap: () => _launch(f),
                          padding: const EdgeInsets.all(10),
                          glow: busy ? C.blue : null,
                          borderColor: busy ? C.blue : null,
                          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                            AnimatedScale(
                              scale: busy ? 1.12 : 1,
                              duration: M.medium,
                              curve: M.ease,
                              child: Container(
                                width: 56,
                                height: 56,
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: C.panelHi,
                                  borderRadius: BorderRadius.circular(16),
                                  boxShadow: busy ? [BoxShadow(color: C.blue.withAlpha(0x88), blurRadius: 22)] : null,
                                ),
                                child: icon == null
                                    ? const Icon(Icons.apps_rounded, color: C.blueSoft, size: 30)
                                    : Image.memory(icon, filterQuality: FilterQuality.medium, gaplessPlayback: true),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              f['name'] as String,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontFamily: T.body, fontSize: 12.5, fontWeight: FontWeight.w700, color: C.text, height: 1.15),
                            ),
                          ]),
                        ),
                      );
                    },
                  ),
                if (_favs != null && favs.isEmpty) ...[
                  const SizedBox(height: 14),
                  Text('Toca «Añadir» para elegir los programas del PC que quieres tener aquí.', style: T.b, textAlign: TextAlign.center),
                ],
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

class _AllAppsSheet extends StatefulWidget {
  const _AllAppsSheet();

  @override
  State<_AllAppsSheet> createState() => _AllAppsSheetState();
}

class _AllAppsSheetState extends State<_AllAppsSheet> {
  List<dynamic> _apps = [];
  bool _loading = true;
  Timer? _debounce;
  String _q = '';

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() => _loading = true);
    try {
      final r = await Link.instance.call('apps.all', {'q': _q});
      if (mounted) {
        setState(() {
          _apps = r as List;
          _loading = false;
        });
      }
    } on LinkError catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        toast(context, e.message, error: true);
      }
    }
  }

  Future<void> _toggle(Map a) async {
    HapticFeedback.selectionClick();
    final on = a['fav'] != true;
    setState(() => a['fav'] = on);
    try {
      await Link.instance.call('apps.fav', {'id': a['id'], 'on': on});
    } on LinkError catch (e) {
      if (mounted) {
        setState(() => a['fav'] = !on);
        toast(context, e.message, error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height * 0.82;
    return SizedBox(
        height: h,
        child: Padding(
          padding: EdgeInsets.fromLTRB(18, 0, 18, MediaQuery.of(context).viewInsets.bottom),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Programas del PC', style: T.h2),
            const SizedBox(height: 4),
            const Text('Marca con la estrella los que quieres en el lanzador.', style: T.cap),
            const SizedBox(height: 14),
            TextField(
              style: T.b.copyWith(color: C.text),
              decoration: const InputDecoration(hintText: 'Buscar…', prefixIcon: Icon(Icons.search_rounded, color: C.muted)),
              onChanged: (v) {
                _q = v;
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 300), _search);
              },
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: C.blue))
                  : ListView.builder(
                      itemCount: _apps.length,
                      itemBuilder: (_, i) {
                        final a = _apps[i] as Map;
                        final fav = a['fav'] == true;
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          title: Text(a['name'] as String, style: T.b.copyWith(color: C.text)),
                          trailing: IconButton(
                            onPressed: () => _toggle(a),
                            icon: AnimatedSwitcher(
                              duration: M.fast,
                              transitionBuilder: (c, an) => ScaleTransition(scale: an, child: c),
                              child: Icon(
                                fav ? Icons.star_rounded : Icons.star_outline_rounded,
                                key: ValueKey(fav),
                                color: fav ? C.warn : C.muted,
                              ),
                            ),
                          ),
                          onTap: () => _toggle(a),
                        );
                      },
                    ),
            ),
          ]),
        ),
    );
  }
}


class _Tabs extends StatelessWidget {
  const _Tabs({required this.tab, required this.onChanged});
  final int tab;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 52,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: C.panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: C.line)),
      child: LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth / 3;
        return Stack(children: [
          AnimatedPositioned(
            duration: M.medium,
            curve: M.ease,
            left: w * tab,
            top: 0,
            bottom: 0,
            width: w,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                gradient: const LinearGradient(colors: [Color(0x442F7BFF), Color(0x22FF3B4E)]),
                border: Border.all(color: const Color(0x662F7BFF)),
              ),
            ),
          ),
          Row(children: [
            for (final (v, label, icon) in [(0, 'Programas', Icons.apps_rounded), (1, 'Juegos', Icons.sports_esports_rounded), (2, 'Atajos', Icons.bolt_rounded)])
              Expanded(
                // Al tocar cambia al instante (no espera a soltar ni compite con el desplazamiento).
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (_) {
                    if (tab != v) onChanged(v);
                  },
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(icon, size: 19, color: tab == v ? C.text : C.muted),
                    const SizedBox(width: 6),
                    Text(label, style: TextStyle(fontFamily: T.body, fontSize: 14, fontWeight: FontWeight.w700, color: tab == v ? C.text : C.muted)),
                  ]),
                ),
              ),
          ]),
        ]);
      }),
    );
  }
}

/// Juegos de Steam y Epic instalados en el PC, con portada.
class _GamesGrid extends StatefulWidget {
  const _GamesGrid();

  @override
  State<_GamesGrid> createState() => _GamesGridState();
}

class _GamesGridState extends State<_GamesGrid> {
  static List<dynamic>? _list;
  static final Map<String, Uint8List> _icons = {};
  bool _loading = false;
  String? _launching;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool refresh = false}) async {
    if (!Link.instance.pcOnline) return;
    setState(() => _loading = _list == null || refresh);
    try {
      final r = await Link.instance.call('games.list', {'refresh': refresh}, const Duration(seconds: 20));
      if (mounted) setState(() => _list = r as List);
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _launch(Map g) async {
    HapticFeedback.mediumImpact();
    setState(() => _launching = g['id'] as String);
    try {
      final name = await Link.instance.call('games.launch', {'id': g['id']});
      if (mounted) toast(context, 'Abriendo $name en el PC');
    } on LinkError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      await Future.delayed(const Duration(milliseconds: 600));
      if (mounted) setState(() => _launching = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _list ?? const [];
    if (!Link.instance.pcOnline && _list == null) return const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: OfflineCard());
    if (_loading && _list == null) return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator(color: C.blue)));
    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text('No he encontrado juegos de Steam ni de Epic Games en el PC.', style: T.b, textAlign: TextAlign.center),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(children: [
        Row(children: [
          Text('${list.length} JUEGOS', style: T.label),
          const Spacer(),
          TextButton.icon(
            onPressed: () => _load(refresh: true),
            icon: const Icon(Icons.refresh_rounded, size: 18, color: C.blueSoft),
            label: const Text('Actualizar', style: TextStyle(color: C.blueSoft, fontWeight: FontWeight.w700)),
          ),
        ]),
        GridView.builder(
          padding: EdgeInsets.zero,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: list.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 0.58),
          itemBuilder: (context, i) {
            final g = list[i] as Map;
            final busy = _launching == g['id'];
            final cover = g['cover'] as String?;
            final iconB64 = g['icon'] as String?;
            final icon = iconB64 == null ? null : _icons.putIfAbsent(g['id'] as String, () => base64Decode(iconB64));
            return Reveal(
              index: i < 9 ? i : 9,
              child: Pressable(
                onTap: () => _launch(g),
                child: AnimatedContainer(
                  duration: M.medium,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: busy ? C.blue : const Color(0x1EFFFFFF), width: busy ? 2 : 1),
                    boxShadow: busy ? [BoxShadow(color: C.blue.withAlpha(0x88), blurRadius: 24)] : null,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(fit: StackFit.expand, children: [
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(colors: [Color(0xFF13214A), Color(0xFF080B14), Color(0xFF3A1320)], begin: Alignment.topLeft, end: Alignment.bottomRight),
                      ),
                    ),
                    if (cover != null)
                      Image.network(
                        cover,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => _Fallback(name: g['name'] as String, icon: icon),
                        frameBuilder: (_, child, frame, sync) => AnimatedOpacity(opacity: frame == null && !sync ? 0 : 1, duration: M.slow, child: child),
                      )
                    else
                      _Fallback(name: g['name'] as String, icon: icon),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(8, 18, 8, 8),
                        decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00000000), Color(0xDD000000)])),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text(g['name'] as String,
                              maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: T.body, fontSize: 11.5, fontWeight: FontWeight.w800, color: Colors.white, height: 1.1)),
                          const SizedBox(height: 2),
                          Text(g['store'] as String, style: TextStyle(fontFamily: T.body, fontSize: 10, fontWeight: FontWeight.w700, color: g['store'] == 'Steam' ? C.blueSoft : C.text2)),
                        ]),
                      ),
                    ),
                    if (busy) const Center(child: CircularProgressIndicator(color: Colors.white)),
                  ]),
                ),
              ),
            );
          },
        ),
      ]),
    );
  }
}

class _Fallback extends StatelessWidget {
  const _Fallback({required this.name, required this.icon});
  final String name;
  final Uint8List? icon;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 30),
          child: icon != null
              ? Image.memory(icon!, width: 52, height: 52, filterQuality: FilterQuality.medium)
              : Text(name.isEmpty ? '?' : name[0], style: const TextStyle(fontFamily: T.display, fontSize: 40, fontWeight: FontWeight.w800, color: C.blueSoft)),
        ),
      );
}
