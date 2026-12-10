import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../link.dart';
import '../theme.dart';
import '../widgets/header.dart';
import 'screen_session.dart';
import '../pc_sound.dart';

/// Pantalla del PC en vivo + ratón (tocando la imagen o como touchpad) + teclado.
class ScreenScreen extends StatefulWidget {
  const ScreenScreen({super.key});

  @override
  State<ScreenScreen> createState() => _ScreenScreenState();
}

class _ScreenScreenState extends State<ScreenScreen> {
  final _session = ScreenSession();
  final _keysFocus = FocusNode();
  bool _keyboard = false;

  @override
  void dispose() {
    _session.dispose();
    _keysFocus.dispose();
    super.dispose();
  }

  Future<void> _fullscreen() async {
    HapticFeedback.mediumImpact();
    _keysFocus.unfocus();
    await Navigator.of(context).push(PageRouteBuilder(
      opaque: true,
      transitionDuration: M.medium,
      reverseTransitionDuration: M.fast,
      pageBuilder: (_, a, _) => FadeTransition(opacity: a, child: FullScreenView(session: _session)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([Link.instance, _session]),
      builder: (context, _) {
        final s = _session;
        final online = Link.instance.pcOnline;
        return Column(children: [
          ScreenHeader(
            title: 'Pantalla',
            trailing: Padding(
              padding: const EdgeInsets.only(right: 4),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => showQualitySheet(context, s),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Chip2(qualityLabel(s), color: !s.live ? C.warn : (s.hd ? C.blueSoft : C.ok)),
                  const SizedBox(width: 4),
                  const Icon(Icons.tune_rounded, color: C.muted, size: 18),
                ]),
              ),
            ),
          ),
          if (!online)
            const Padding(padding: EdgeInsets.all(16), child: OfflineCard())
          else
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                child: Column(children: [
                  if (s.screens.length > 1)
                    SizedBox(
                      height: 40,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.only(bottom: 6),
                        children: [
                          for (final sc in s.screens)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: _KeyChip(label: (sc['i'] as int) == s.screen ? '● ${sc['name']}' : '${sc['name']}', onTap: () => s.setScreen(sc as Map)),
                            ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: Stack(children: [
                      Positioned.fill(child: RemoteSurface(session: s)),
                      Positioned(
                        right: 10,
                        top: 10,
                        child: _GlassIcon(icon: Icons.fullscreen_rounded, tooltip: 'Pantalla completa', onTap: _fullscreen),
                      ),
                      Positioned(
                        right: 10,
                        top: 62,
                        child: _GlassIcon(icon: Icons.photo_camera_rounded, tooltip: 'Guardar captura en el móvil', onTap: () => captureToPhone(context, s.screen)),
                      ),
                      Positioned(
                        right: 10,
                        top: 114,
                        child: ListenableBuilder(
                          listenable: PcSound.instance,
                          builder: (context, _) => _GlassIcon(
                            icon: PcSound.instance.playing ? Icons.volume_up_rounded : Icons.volume_off_outlined,
                            tooltip: 'Escuchar el PC en el móvil',
                            onTap: () => toggleSound(context),
                          ),
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: _Segment(
                        left: 'Tocar la pantalla',
                        right: 'Touchpad',
                        rightSelected: s.touchpad,
                        onChanged: (v) {
                          HapticFeedback.selectionClick();
                          s.setTouchpad(v);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    _RoundButton(icon: s.live ? Icons.pause_rounded : Icons.play_arrow_rounded, onTap: s.toggleLive),
                    const SizedBox(width: 8),
                    _RoundButton(
                      icon: Icons.keyboard_rounded,
                      active: _keyboard,
                      onTap: () {
                        setState(() => _keyboard = !_keyboard);
                        if (_keyboard) {
                          Future.delayed(const Duration(milliseconds: 100), () => _keysFocus.requestFocus());
                        } else {
                          _keysFocus.unfocus();
                        }
                      },
                    ),
                  ]),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 40,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsets.zero,
                      children: [
                        for (final k in quickKeys)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: _KeyChip(label: k.$1, onTap: () => runQuickKey(context, s, k.$2)),
                          ),
                      ],
                    ),
                  ),
                  AnimatedSize(
                    duration: M.medium,
                    curve: M.ease,
                    child: _keyboard
                        ? Padding(padding: const EdgeInsets.only(top: 8), child: LiveKeyboardField(focus: _keysFocus))
                        : const SizedBox(width: double.infinity),
                  ),
                  SizedBox(height: MediaQuery.of(context).padding.bottom + 96),
                ]),
              ),
            ),
        ]);
      },
    );
  }
}

/// Pantalla completa en horizontal: solo la imagen del PC y unos botones flotantes que se esconden solos.
class FullScreenView extends StatefulWidget {
  const FullScreenView({super.key, required this.session});
  final ScreenSession session;

  @override
  State<FullScreenView> createState() => _FullScreenViewState();
}

class _FullScreenViewState extends State<FullScreenView> {
  final _keysFocus = FocusNode();
  bool _controls = true;
  bool _keyboard = false;
  bool _keys = false;
  Timer? _hide;

  ScreenSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    _autoHide();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _keysFocus.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  void _autoHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 4), () {
      if (mounted && !_keyboard && !_keys) setState(() => _controls = false);
    });
  }

  void _show() {
    setState(() => _controls = true);
    _autoHide();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: true,
      body: ListenableBuilder(
        listenable: s,
        builder: (context, _) => Stack(children: [
          Positioned.fill(child: RemoteSurface(session: s, rounded: false)),
          // Pestaña para volver a ver los botones
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Center(
              child: AnimatedOpacity(
                duration: M.medium,
                opacity: _controls ? 0 : 1,
                child: IgnorePointer(
                  ignoring: _controls,
                  child: GestureDetector(
                    onTap: _show,
                    child: Container(
                      margin: const EdgeInsets.only(top: 4),
                      width: 90,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: Colors.black.withAlpha(0x88), borderRadius: BorderRadius.circular(11)),
                      child: const Icon(Icons.keyboard_arrow_down_rounded, color: C.text2, size: 20),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Barra flotante
          AnimatedPositioned(
            duration: M.medium,
            curve: M.ease,
            top: _controls ? 10 : -80,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xCC0B1020),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: C.line),
                  boxShadow: [BoxShadow(color: Colors.black.withAlpha(0x88), blurRadius: 20)],
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  _BarButton(icon: Icons.fullscreen_exit_rounded, label: 'Salir', onTap: () => Navigator.pop(context)),
                  _BarButton(
                    icon: s.touchpad ? Icons.touch_app_rounded : Icons.mouse_rounded,
                    label: s.touchpad ? 'Touchpad' : 'Tocar',
                    active: s.touchpad,
                    onTap: () {
                      s.setTouchpad(!s.touchpad);
                      _autoHide();
                    },
                  ),
                  _BarButton(
                    icon: Icons.keyboard_rounded,
                    label: 'Teclado',
                    active: _keyboard,
                    onTap: () {
                      setState(() {
                        _keyboard = !_keyboard;
                        _keys = false;
                      });
                      if (_keyboard) {
                        Future.delayed(const Duration(milliseconds: 120), () => _keysFocus.requestFocus());
                      } else {
                        _keysFocus.unfocus();
                        _autoHide();
                      }
                    },
                  ),
                  _BarButton(
                    icon: Icons.apps_rounded,
                    label: 'Teclas',
                    active: _keys,
                    onTap: () {
                      setState(() {
                        _keys = !_keys;
                        _keyboard = false;
                      });
                      _keysFocus.unfocus();
                      if (!_keys) _autoHide();
                    },
                  ),
                  _BarButton(icon: Icons.mouse_outlined, label: 'Clic der.', onTap: () => runQuickKey(context, s, 'rclick')),
                  _BarButton(icon: s.live ? Icons.pause_rounded : Icons.play_arrow_rounded, label: s.live ? '${s.fps} fps' : 'Pausa', onTap: s.toggleLive),
                  _BarButton(icon: s.hd ? Icons.hd_rounded : Icons.tune_rounded, label: s.hd ? 'HD' : 'Calidad', onTap: () => showQualitySheet(context, s)),
                  ListenableBuilder(
                    listenable: PcSound.instance,
                    builder: (context, _) => _BarButton(
                      icon: PcSound.instance.playing ? Icons.volume_up_rounded : Icons.volume_off_outlined,
                      label: 'Sonido',
                      active: PcSound.instance.playing,
                      onTap: () => toggleSound(context),
                    ),
                  ),
                ]),
              ),
            ),
          ),
          // Teclas rápidas
          if (_keys)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final k in quickKeys)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: _KeyChip(label: k.$1, onTap: () => runQuickKey(context, s, k.$2), dark: true),
                      ),
                  ],
                ),
              ),
            ),
          // Teclado
          if (_keyboard)
            Positioned(
              left: 60,
              right: 60,
              bottom: 8,
              child: Material(color: Colors.transparent, child: LiveKeyboardField(focus: _keysFocus, dense: true)),
            ),
        ]),
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({required this.icon, required this.label, required this.onTap, this.active = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      scale: 0.9,
      child: AnimatedContainer(
        duration: M.fast,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), color: active ? C.blue.withAlpha(0x44) : Colors.transparent),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: active ? Colors.white : C.text, size: 22),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontFamily: T.body, fontSize: 10.5, fontWeight: FontWeight.w700, color: C.text2)),
        ]),
      ),
    );
  }
}

class _GlassIcon extends StatelessWidget {
  const _GlassIcon({required this.icon, required this.onTap, required this.tooltip});
  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Pressable(
        onTap: onTap,
        scale: 0.9,
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.black.withAlpha(0xAA),
            border: Border.all(color: C.line),
          ),
          child: Icon(icon, color: Colors.white, size: 24),
        ),
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({required this.left, required this.right, required this.rightSelected, required this.onChanged});
  final String left;
  final String right;
  final bool rightSelected;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: C.panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: C.line)),
      child: LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth / 2;
        return Stack(children: [
          AnimatedPositioned(
            duration: M.medium,
            curve: M.ease,
            left: rightSelected ? w : 0,
            top: 0,
            bottom: 0,
            width: w,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: (rightSelected ? C.red : C.blue).withAlpha(0x33),
                border: Border.all(color: (rightSelected ? C.red : C.blue).withAlpha(0x88)),
              ),
            ),
          ),
          Row(children: [
            for (final (i, t) in [(false, left), (true, right)])
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(i),
                  child: Center(
                    child: Text(t,
                        style: TextStyle(fontFamily: T.body, fontSize: 13, fontWeight: FontWeight.w700, color: rightSelected == i ? C.text : C.muted)),
                  ),
                ),
              ),
          ]),
        ]);
      }),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.onTap, this.active = false});
  final IconData icon;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      scale: 0.9,
      child: AnimatedContainer(
        duration: M.fast,
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: active ? C.blue : C.panelHi,
          boxShadow: active ? [BoxShadow(color: C.blue.withAlpha(0x66), blurRadius: 14)] : null,
        ),
        child: Icon(icon, color: Colors.white, size: 22),
      ),
    );
  }
}

class _KeyChip extends StatelessWidget {
  const _KeyChip({required this.label, required this.onTap, this.dark = false});
  final String label;
  final VoidCallback onTap;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      scale: 0.92,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: dark ? const Color(0xCC0B1020) : C.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
        child: Text(label, style: const TextStyle(fontFamily: T.body, fontSize: 13, fontWeight: FontWeight.w700, color: C.text)),
      ),
    );
  }
}
