import 'dart:ui';

import 'package:flutter/material.dart';

/// Colores de control: negro azulado, azul principal y rojo para lo activo y lo peligroso.
class C {
  static const bg = Color(0xFF05070D);
  static const panel = Color(0x0FFFFFFF);
  static const panelHi = Color(0x1AFFFFFF);
  static const line = Color(0x17FFFFFF);
  static const text = Color(0xFFF4F6FB);
  static const text2 = Color(0xFFAAB3C5);
  static const muted = Color(0xFF717C93);
  static const blue = Color(0xFF2F7BFF);
  static const blueHi = Color(0xFF4C8DFF);
  static const blueSoft = Color(0xFF78AFFF);
  static const red = Color(0xFFFF3B4E);
  static const ok = Color(0xFF2FD38C);
  static const warn = Color(0xFFFFB547);
  static const popup = Color(0xFF111827);
}

class T {
  static const display = 'Bricolage';
  static const body = 'Figtree';

  static const h1 = TextStyle(fontFamily: display, fontSize: 30, fontWeight: FontWeight.w800, color: C.text, height: 1.1, letterSpacing: -0.6);
  static const h2 = TextStyle(fontFamily: display, fontSize: 21, fontWeight: FontWeight.w700, color: C.text, letterSpacing: -0.3);
  static const h3 = TextStyle(fontFamily: body, fontSize: 16, fontWeight: FontWeight.w700, color: C.text);
  static const b = TextStyle(fontFamily: body, fontSize: 15, color: C.text2, height: 1.4);
  static const cap = TextStyle(fontFamily: body, fontSize: 12.5, color: C.muted, height: 1.3);
  static const label = TextStyle(fontFamily: body, fontSize: 11, fontWeight: FontWeight.w700, color: C.muted, letterSpacing: 1.1);
  static const metric = TextStyle(fontFamily: display, fontSize: 28, fontWeight: FontWeight.w700, color: C.text, letterSpacing: -0.5);
}

/// Curvas y tiempos: salida exponencial, sin rebotes.
class M {
  static const ease = Curves.easeOutQuart;
  static const fast = Duration(milliseconds: 140);
  static const medium = Duration(milliseconds: 240);
  static const slow = Duration(milliseconds: 380);
}

ThemeData buildTheme() {
  final base = ThemeData(useMaterial3: true, brightness: Brightness.dark);
  return base.copyWith(
    scaffoldBackgroundColor: C.bg,
    colorScheme: const ColorScheme.dark(primary: C.blue, secondary: C.red, surface: C.popup, error: C.red),
    textTheme: base.textTheme.apply(fontFamily: T.body, bodyColor: C.text, displayColor: C.text),
    splashFactory: InkSparkle.splashFactory,
    sliderTheme: const SliderThemeData(
      activeTrackColor: C.blue,
      inactiveTrackColor: Color(0x22FFFFFF),
      thumbColor: Colors.white,
      overlayColor: Color(0x332F7BFF),
      trackHeight: 6,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: C.popup,
      contentTextStyle: TextStyle(fontFamily: T.body, color: C.text, fontSize: 14.5, fontWeight: FontWeight.w600),
      behavior: SnackBarBehavior.floating,
    ),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: C.popup, showDragHandle: true, dragHandleColor: C.muted),
    dialogTheme: const DialogThemeData(backgroundColor: C.popup),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: C.panel,
      hintStyle: T.b.copyWith(color: C.muted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: C.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: C.line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: C.blueSoft, width: 1.4)),
    ),
  );
}

/// Fondo con brillo azul arriba a la izquierda y rojo abajo a la derecha.
class GlowBackground extends StatelessWidget {
  const GlowBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      const Positioned.fill(child: ColoredBox(color: C.bg)),
      const Positioned(
        left: -160,
        top: -200,
        child: _Glow(color: C.blue, size: 520, alpha: 0x3A),
      ),
      const Positioned(
        right: -180,
        bottom: -220,
        child: _Glow(color: C.red, size: 520, alpha: 0x2A),
      ),
      Positioned.fill(child: child),
    ]);
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.color, required this.size, required this.alpha});
  final Color color;
  final double size;
  final int alpha;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [color.withAlpha(alpha), color.withAlpha(0)]),
        ),
      ),
    );
  }
}

/// Panel de cristal con borde que brilla.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.padding = const EdgeInsets.all(18), this.radius = 20, this.onTap, this.glow, this.borderColor});
  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final VoidCallback? onTap;
  final Color? glow;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    Widget content = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x16FFFFFF), Color(0x08FFFFFF)],
        ),
        border: Border.all(color: borderColor ?? const Color(0x1EFFFFFF)),
        boxShadow: glow == null ? null : [BoxShadow(color: glow!.withAlpha(0x40), blurRadius: 34, spreadRadius: -6)],
      ),
      child: child,
    );
    content = ClipRRect(
      borderRadius: r,
      child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14), child: content),
    );
    if (onTap == null) return content;
    return Pressable(onTap: onTap!, child: content);
  }
}

/// Se encoge un poco al pulsar (0.97) y vuelve con salida suave.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, required this.onTap, this.onLongPress, this.scale = 0.97});
  final Widget child;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final double scale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: _down ? const Duration(milliseconds: 80) : const Duration(milliseconds: 180),
        curve: M.ease,
        child: widget.child,
      ),
    );
  }
}

/// Entrada escalonada: aparece y sube 14 px. [index] marca el orden.
class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.child, this.index = 0});
  final Widget child;
  final int index;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  late final Animation<double> _a = CurvedAnimation(parent: _c, curve: M.ease);

  @override
  void initState() {
    super.initState();
    Future.delayed(Duration(milliseconds: 50 * widget.index.clamp(0, 7)), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) return widget.child;
    return AnimatedBuilder(
      animation: _a,
      builder: (_, child) => Opacity(
        opacity: _a.value,
        child: Transform.translate(offset: Offset(0, 14 * (1 - _a.value)), child: child),
      ),
      child: widget.child,
    );
  }
}

/// Botón principal azul con halo.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({super.key, required this.label, required this.onTap, this.icon, this.color = C.blue, this.busy = false, this.expand = true});
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final Color color;
  final bool busy;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !busy;
    final child = AnimatedOpacity(
      duration: M.fast,
      opacity: enabled ? 1 : 0.5,
      child: Container(
        height: 54,
        padding: const EdgeInsets.symmetric(horizontal: 22),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(colors: [Color.lerp(color, Colors.white, 0.12)!, color], begin: Alignment.topLeft, end: Alignment.bottomRight),
          boxShadow: [BoxShadow(color: color.withAlpha(0x66), blurRadius: 24, spreadRadius: -4, offset: const Offset(0, 6))],
        ),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (busy)
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
            else if (icon != null)
              Icon(icon, color: Colors.white, size: 21),
            if (busy || icon != null) const SizedBox(width: 10),
            Text(label, style: const TextStyle(fontFamily: T.body, fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white)),
          ],
        ),
      ),
    );
    return Pressable(onTap: enabled ? onTap! : () {}, child: child);
  }
}

class GhostButton extends StatelessWidget {
  const GhostButton({super.key, required this.label, required this.onTap, this.icon, this.color = C.text});
  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: C.panel, border: Border.all(color: C.line)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 19, color: color), const SizedBox(width: 8)],
          Text(label, style: TextStyle(fontFamily: T.body, fontSize: 14.5, fontWeight: FontWeight.w700, color: color)),
        ]),
      ),
    );
  }
}

/// Punto de estado que late suavemente cuando está activo.
class PulseDot extends StatefulWidget {
  const PulseDot({super.key, required this.color, this.active = true, this.size = 10});
  final Color color;
  final bool active;
  final double size;

  @override
  State<PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void initState() {
    super.initState();
    if (widget.active) _c.repeat();
  }

  @override
  void didUpdateWidget(covariant PulseDot old) {
    super.didUpdateWidget(old);
    if (widget.active && !_c.isAnimating) _c.repeat();
    if (!widget.active) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return SizedBox(
      width: s * 2.6,
      height: s * 2.6,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Stack(alignment: Alignment.center, children: [
          if (widget.active)
            Container(
              width: s + s * 1.6 * _c.value,
              height: s + s * 1.6 * _c.value,
              decoration: BoxDecoration(shape: BoxShape.circle, color: widget.color.withAlpha((90 * (1 - _c.value)).round())),
            ),
          Container(
            width: s,
            height: s,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.color,
              boxShadow: [BoxShadow(color: widget.color.withAlpha(0xAA), blurRadius: 10)],
            ),
          ),
        ]),
      ),
    );
  }
}

class Chip2 extends StatelessWidget {
  const Chip2(this.text, {super.key, this.color = C.blueSoft});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: color.withAlpha(0x22), borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: TextStyle(fontFamily: T.body, fontSize: 11.5, fontWeight: FontWeight.w700, color: color)),
      );
}

void toast(BuildContext context, String msg, {bool error = false, (String, VoidCallback)? action}) {
  final m = ScaffoldMessenger.of(context);
  m.hideCurrentSnackBar();
  m.showSnackBar(SnackBar(
    content: Row(children: [
      Icon(error ? Icons.error_outline_rounded : Icons.check_circle_rounded, color: error ? C.red : C.ok, size: 20),
      const SizedBox(width: 10),
      Expanded(child: Text(msg)),
    ]),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: C.line)),
    margin: const EdgeInsets.fromLTRB(16, 0, 16, 96),
    duration: Duration(milliseconds: action != null ? 4500 : 2600),
    action: action == null ? null : SnackBarAction(label: action.$1, textColor: C.blueSoft, onPressed: action.$2),
  ));
}

String fmtBytes(num b) {
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return i == 0 ? '${v.toStringAsFixed(0)} ${u[i]}' : '${v.toStringAsFixed(1)} ${u[i]}';
}

String fmtDuration(Duration d) {
  if (d.inDays >= 1) return '${d.inDays} d ${d.inHours % 24} h';
  if (d.inHours >= 1) return '${d.inHours} h ${d.inMinutes % 60} min';
  if (d.inMinutes >= 1) return '${d.inMinutes} min';
  return '${d.inSeconds.clamp(1, 59)} s';
}
