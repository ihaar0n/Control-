import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../app_info.dart';
import '../link.dart';
import '../native.dart';
import '../protocol.dart';
import '../theme.dart';

/// Bienvenida para alguien nuevo: qué es, instalar el programa del PC y emparejar.
class PairScreen extends StatefulWidget {
  const PairScreen({super.key});

  @override
  State<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends State<PairScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _float = AnimationController(vsync: this, duration: const Duration(seconds: 4))..repeat(reverse: true);
  final _pages = PageController();
  int _page = 0;
  bool _busy = false;

  static const _ease = Cubic(0.23, 1, 0.32, 1);

  @override
  void dispose() {
    _float.dispose();
    _pages.dispose();
    super.dispose();
  }

  void _go(int i) {
    HapticFeedback.selectionClick();
    final reduce = MediaQuery.of(context).disableAnimations;
    if (reduce) {
      _pages.jumpToPage(i);
    } else {
      _pages.animateToPage(i, duration: const Duration(milliseconds: 340), curve: _ease);
    }
  }

  Future<void> _scan() async {
    final code = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const _ScanPage()));
    if (code != null) await _use(code);
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text ?? '';
    if (Pairing.parse(t) == null) {
      if (mounted) toast(context, 'En el portapapeles no hay un código de control. Cópialo desde el PC (Emparejar › Copiar).', error: true);
      return;
    }
    await _use(t);
  }

  Future<void> _use(String raw) async {
    final p = Pairing.parse(raw);
    if (p == null) {
      toast(context, 'Ese QR no es de control.', error: true);
      return;
    }
    setState(() => _busy = true);
    HapticFeedback.heavyImpact();
    await Link.instance.pair(p);
  }

  String get _pcLink => '${AppInfo.github}/releases/latest';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: GlowBackground(
        child: SafeArea(
          child: Column(children: [
            // Arriba: puntos de progreso y «saltar».
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 12, 0),
              child: Row(children: [
                for (var i = 0; i < 3; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 240),
                    curve: _ease,
                    margin: const EdgeInsets.only(right: 6),
                    width: i == _page ? 26 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      gradient: i == _page ? const LinearGradient(colors: [C.blue, C.red]) : null,
                      color: i == _page ? null : C.panelHi,
                    ),
                  ),
                const Spacer(),
                AnimatedOpacity(
                  opacity: _page < 2 ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: TextButton(
                    onPressed: _page < 2 ? () => _go(2) : null,
                    child: const Text('Ya lo tengo en el PC', style: TextStyle(color: C.text2, fontWeight: FontWeight.w700)),
                  ),
                ),
              ]),
            ),
            Expanded(
              child: PageView(
                controller: _pages,
                onPageChanged: (i) => setState(() => _page = i),
                children: [_fit(_welcome()), _fit(_install()), _fit(_pair())],
              ),
            ),
          ]),
        ),
      ),
    );
  }

  /// En móviles bajitos se puede desplazar; en los normales ocupa la pantalla justa.
  Widget _fit(Widget child) => LayoutBuilder(
        builder: (_, c) => SingleChildScrollView(
          child: ConstrainedBox(constraints: BoxConstraints(minHeight: c.maxHeight), child: IntrinsicHeight(child: child)),
        ),
      );

  // ── 1. Qué es ─────────────────────────────────────────────
  Widget _welcome() {
    const features = [
      (Icons.desktop_windows_rounded, 'Pantalla en directo'),
      (Icons.mouse_rounded, 'Ratón y teclado'),
      (Icons.volume_up_rounded, 'Sonido del PC'),
      (Icons.graphic_eq_rounded, 'Volumen por app'),
      (Icons.rocket_launch_rounded, 'Abrir programas y juegos'),
      (Icons.download_done_rounded, 'Avisos de descargas'),
      (Icons.folder_copy_rounded, 'Pasar archivos'),
      (Icons.power_settings_new_rounded, 'Apagar y bloquear'),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Spacer(),
        Center(
          child: AnimatedBuilder(
            animation: _float,
            builder: (_, child) => Transform.translate(offset: Offset(0, -8 * Curves.easeInOut.transform(_float.value)), child: child),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(40),
                boxShadow: [
                  BoxShadow(color: C.blue.withAlpha(0x77), blurRadius: 60, spreadRadius: -6, offset: const Offset(-10, -6)),
                  BoxShadow(color: C.red.withAlpha(0x55), blurRadius: 60, spreadRadius: -10, offset: const Offset(12, 14)),
                ],
              ),
              child: ClipRRect(borderRadius: BorderRadius.circular(40), child: Image.asset('assets/logo.png', width: 128, height: 128)),
            ),
          ),
        ),
        const SizedBox(height: 34),
        const Reveal(
          index: 0,
          child: Text('Tu PC,\nen el bolsillo.', style: TextStyle(fontFamily: T.display, fontSize: 40, fontWeight: FontWeight.w800, height: 1.05, color: C.text, letterSpacing: -1)),
        ),
        const SizedBox(height: 12),
        const Reveal(index: 1, child: Text('Controla tu ordenador con Windows desde el móvil. Gratis, sin cuentas y sin anuncios.', style: T.b)),
        const SizedBox(height: 18),
        Reveal(
          index: 2,
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (icon, label) in features)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: C.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, size: 16, color: C.blueSoft),
                  const SizedBox(width: 6),
                  Text(label, style: const TextStyle(fontFamily: T.body, fontSize: 13, fontWeight: FontWeight.w600, color: C.text)),
                ]),
              ),
          ]),
        ),
        const Spacer(),
        Reveal(index: 3, child: PrimaryButton(label: 'Empezar', icon: Icons.arrow_forward_rounded, onTap: () => _go(1))),
      ]),
    );
  }

  // ── 2. Instalar en el PC ──────────────────────────────────
  Widget _install() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 12),
        const Text('Paso 1', style: T.label),
        const SizedBox(height: 6),
        const Text('Pon control\nen tu PC', style: TextStyle(fontFamily: T.display, fontSize: 32, fontWeight: FontWeight.w800, height: 1.08, color: C.text, letterSpacing: -0.6)),
        const SizedBox(height: 10),
        const Text('El móvil necesita un programa pequeño en el PC que reciba sus órdenes. Solo se instala una vez.', style: T.b),
        const SizedBox(height: 20),
        _step(1, 'En el PC, abre la página de descargas', 'Copia o comparte el enlace de abajo para abrirlo en el ordenador.'),
        _step(2, 'Descarga «control-pc.zip» y descomprímelo', 'Abre control.exe. Aparecerá un icono junto al reloj.'),
        _step(3, 'Si Windows avisa, es normal', 'Es un programa nuevo sin firma de pago: «Más información» › «Ejecutar de todas formas».'),
        const Spacer(),
        Glass(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(children: [
            const Icon(Icons.link_rounded, color: C.blueSoft),
            const SizedBox(width: 10),
            Expanded(child: Text(_pcLink.replaceFirst('https://', ''), style: T.cap.copyWith(color: C.text), maxLines: 2)),
            IconButton(
              tooltip: 'Copiar enlace',
              icon: const Icon(Icons.copy_rounded, color: C.text2),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _pcLink));
                toast(context, 'Enlace copiado');
              },
            ),
            IconButton(
              tooltip: 'Compartir enlace',
              icon: const Icon(Icons.share_rounded, color: C.text2),
              onPressed: () => Native.shareText(_pcLink).catchError((_) {}),
            ),
          ]),
        ),
        const SizedBox(height: 14),
        PrimaryButton(label: 'Ya está abierto en el PC', icon: Icons.check_rounded, onTap: () => _go(2)),
      ]),
    );
  }

  Widget _step(int n, String title, String sub) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Reveal(
          index: n,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: [C.blue.withAlpha(0x55), C.red.withAlpha(0x33)]),
                border: Border.all(color: C.blue.withAlpha(0x88)),
              ),
              child: Text('$n', style: const TextStyle(fontFamily: T.display, fontWeight: FontWeight.w800, color: C.text)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: T.h3),
                const SizedBox(height: 2),
                Text(sub, style: T.cap),
              ]),
            ),
          ]),
        ),
      );

  // ── 3. Emparejar ──────────────────────────────────────────
  Widget _pair() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 12),
        const Text('Paso 2', style: T.label),
        const SizedBox(height: 6),
        const Text('Empareja\nmóvil y PC', style: TextStyle(fontFamily: T.display, fontSize: 32, fontWeight: FontWeight.w800, height: 1.08, color: C.text, letterSpacing: -0.6)),
        const SizedBox(height: 10),
        const Text('Solo una vez. El código crea una llave secreta que solo tienen tu móvil y tu PC.', style: T.b),
        const SizedBox(height: 22),
        Center(
          child: Container(
            width: 190,
            height: 190,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(32),
              color: C.panel,
              border: Border.all(color: C.line),
              boxShadow: [BoxShadow(color: C.blue.withAlpha(0x33), blurRadius: 40, spreadRadius: -8)],
            ),
            child: Stack(alignment: Alignment.center, children: [
              const Icon(Icons.qr_code_2_rounded, size: 120, color: C.text2),
              AnimatedBuilder(
                animation: _float,
                builder: (_, _) => Positioned(
                  left: 28,
                  right: 28,
                  top: 30 + 126 * Curves.easeInOut.transform(_float.value),
                  child: Container(
                    height: 3,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      gradient: const LinearGradient(colors: [C.blue, C.red]),
                      boxShadow: [BoxShadow(color: C.red.withAlpha(0x99), blurRadius: 10)],
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 22),
        _step(1, 'En el PC: icono de control junto al reloj', 'Ábrelo y entra en «Emparejar móvil».'),
        _step(2, 'Escanea el código con este botón', 'El móvil y el PC tienen que estar en el mismo Wi-Fi esta primera vez.'),
        const Spacer(),
        PrimaryButton(label: 'Escanear QR del PC', icon: Icons.qr_code_scanner_rounded, busy: _busy, onTap: _scan),
        const SizedBox(height: 6),
        Center(
          child: TextButton(
            onPressed: _busy ? null : _paste,
            child: const Text('Pegar el código copiado', style: TextStyle(color: C.text2, fontWeight: FontWeight.w700)),
          ),
        ),
      ]),
    );
  }
}

class _ScanPage extends StatefulWidget {
  const _ScanPage();

  @override
  State<_ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<_ScanPage> with SingleTickerProviderStateMixin {
  final _controller = MobileScannerController();
  late final AnimationController _line = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat(reverse: true);
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    _line.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: C.text, title: const Text('Escanear QR', style: T.h3)),
      body: Stack(children: [
        MobileScanner(
          controller: _controller,
          onDetect: (capture) {
            if (_done) return;
            for (final b in capture.barcodes) {
              final v = b.rawValue;
              if (v != null && v.startsWith('CONTROL1')) {
                _done = true;
                Navigator.of(context).pop(v);
                return;
              }
            }
          },
        ),
        IgnorePointer(
          child: Center(
            child: SizedBox(
              width: 260,
              height: 260,
              child: Stack(children: [
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: Colors.white, width: 3),
                    boxShadow: [BoxShadow(color: C.blue.withAlpha(0x88), blurRadius: 30)],
                  ),
                ),
                AnimatedBuilder(
                  animation: _line,
                  builder: (_, _) => Positioned(
                    left: 16,
                    right: 16,
                    top: 16 + 224 * Curves.easeInOut.transform(_line.value),
                    child: Container(
                      height: 3,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(2),
                        gradient: const LinearGradient(colors: [C.blue, C.red]),
                        boxShadow: [BoxShadow(color: C.red.withAlpha(0xAA), blurRadius: 12)],
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
        const Positioned(
          left: 24,
          right: 24,
          bottom: 48,
          child: Text('Apunta al código que aparece en el PC', textAlign: TextAlign.center, style: TextStyle(fontFamily: T.body, color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
        ),
      ]),
    );
  }
}
