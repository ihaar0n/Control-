import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/io.dart';

import '../link.dart';
import '../native.dart';
import '../pc_sound.dart';
import '../theme.dart';

/// Estado compartido de la pantalla remota: imágenes en vivo, monitor elegido y modo de control.
/// Lo usan la pestaña Pantalla y la vista a pantalla completa.
class ScreenSession extends ChangeNotifier {
  ScreenSession() {
    final s = Link.instance.status;
    if (s != null && s['screenW'] != null && s['screenH'] != null) {
      aspect = (s['screenW'] as num) / (s['screenH'] as num);
    }
    _fpsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      fps = _frames;
      _frames = 0;
      kbps = _bytes ~/ 1024;
      _bytes = 0;
      notifyListeners();
    });
    SharedPreferences.getInstance().then((p) {
      quality = p.getString('screenQuality') ?? 'auto';
      notifyListeners();
    });
    if (((s?['screens'] as num?) ?? 1) > 1) {
      Link.instance.call('screen.list').then((r) {
        screens = r as List;
        notifyListeners();
      }).catchError((_) {});
    }
  }

  /// Última imagen ya decodificada (lista para pintar al instante).
  ui.Image? image;
  ui.Image? _old;
  double aspect = 16 / 9;
  String? error;
  bool live = true;
  bool touchpad = false;
  int screen = 0;
  List<dynamic> screens = [];
  int fps = 0;
  int _frames = 0;
  int _users = 0;
  bool _loop = false;
  bool _disposed = false;
  Timer? _fpsTimer;

  // Estadísticas que se ven en pantalla.
  int kbps = 0;
  int _bytes = 0;
  int resW = 0;
  int resH = 0;
  int encodeMs = 0;
  bool streaming = false;
  String format = '';

  /// Calidad elegida: 'ahorro', 'auto' o 'alta'.
  String quality = 'auto';

  /// La imagen que se ve es la nítida (llega sola cuando la pantalla está quieta).
  bool hd = false;
  int _seq = 0;
  int _shown = 0;
  bool _sharpening = false;
  IOWebSocketChannel? _ws;

  double _zoom = 1;

  /// Zoom de la vista: con zoom se pide la imagen más grande.
  double get zoom => _zoom;
  set zoom(double z) {
    final was = _zoom > 1.4;
    _zoom = z;
    if (was != (z > 1.4)) _cfgChanged();
  }

  void setQuality(String q) {
    quality = q;
    hd = false;
    SharedPreferences.getInstance().then((p) => p.setString('screenQuality', q));
    _cfgChanged();
    notifyListeners();
  }

  bool get _wifi => Link.instance.mode == LinkMode.wifi;

  /// Lo que se le pide al PC para la imagen en directo por Wi-Fi.
  Map<String, dynamic> _wifiCfg() {
    final z = _zoom > 1.4;
    return switch (quality) {
      'ahorro' => {'w': 1280, 'q': 62, 'fps': 30, 'sharp': false, 'png': false},
      'alta' => {'w': 3840, 'q': 88, 'fps': 30, 'sharp': true, 'png': true, 'sw': 3840},
      _ => {'w': z ? 2560 : 1920, 'q': 80, 'fps': 30, 'sharp': true, 'png': true, 'sw': 3840},
    }..['screen'] = screen;
  }

  /// Lo mismo por Internet (cada imagen tiene un tope de tamaño).
  Map<String, dynamic> _remoteCfg() {
    final z = _zoom > 1.4;
    return switch (quality) {
      'ahorro' => {'w': 800, 'q': 50, 'mb': 50000, 'fps': 8, 'sharp': false},
      'alta' => {'w': 1600, 'q': 72, 'mb': 125000, 'fps': 10, 'sharp': true, 'sw': 2560, 'sq': 86},
      _ => {'w': z ? 1600 : 1280, 'q': 64, 'mb': 95000, 'fps': 10, 'sharp': true, 'sw': 1920, 'sq': 82},
    }..['screen'] = screen;
  }

  int _cfgVersion = 0;

  void _cfgChanged() {
    _cfgVersion++;
    final ws = _ws;
    if (ws != null) {
      try {
        ws.sink.add(jsonEncode({'cfg': _wifiCfg()}));
      } catch (_) {}
    }
  }

  /// Cada pantalla que muestra la imagen se apunta; el bucle corre mientras haya alguna.
  void attach() {
    _users++;
    if (!_loop) _run();
  }

  void detach() => _users = (_users - 1).clamp(0, 99);

  void setScreen(Map sc) {
    screen = sc['i'] as int;
    aspect = (sc['w'] as num) / (sc['h'] as num);
    hd = false;
    _cfgChanged();
    notifyListeners();
  }

  void toggleLive() {
    live = !live;
    notifyListeners();
  }

  void setTouchpad(bool v) {
    touchpad = v;
    notifyListeners();
  }

  // ── Motor de la imagen ────────────────────────────────────

  Future<void> _run() async {
    _loop = true;
    var fails = 0;
    while (!_disposed && _users > 0) {
      if (!live || !Link.instance.pcOnline) {
        await Future.delayed(const Duration(milliseconds: 400));
        continue;
      }
      final ok = _wifi ? await _streamWifi() : await _streamRemote();
      if (_disposed || _users == 0) break;
      if (ok) {
        fails = 0;
        continue;
      }
      fails++;
      if (fails >= 2) {
        // El PC no tiene la imagen en directo (versión antigua o algo falla): se piden imágenes una a una un rato.
        await _poll(const Duration(seconds: 20));
        fails = 0;
      } else {
        await Future.delayed(const Duration(milliseconds: 800));
      }
    }
    streaming = false;
    _loop = false;
  }

  bool get _keepGoing => !_disposed && _users > 0 && live && Link.instance.pcOnline;

  /// Por Wi-Fi: el PC manda cada imagen por un WebSocket en cuanto cambia la pantalla.
  Future<bool> _streamWifi() async {
    final ch = Link.instance.openScreenStream();
    if (ch == null) return false;
    _ws = ch;
    _shown = 0;
    var got = false;
    final done = Completer<void>();
    late final StreamSubscription sub;
    sub = ch.stream.listen(
      (d) async {
        if (d is! List<int>) return;
        got = true;
        final msg = d is Uint8List ? d : Uint8List.fromList(d);
        try {
          final hl = (msg[0] << 8) | msg[1];
          final h = jsonDecode(utf8.decode(Uint8List.sublistView(msg, 2, 2 + hl))) as Map;
          await _show(h, Uint8List.sublistView(msg, 2 + hl));
        } catch (_) {}
        try {
          ch.sink.add('{"ack":1}');
        } catch (_) {}
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      onError: (_) {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    try {
      await ch.ready.timeout(const Duration(seconds: 6));
      ch.sink.add(jsonEncode({'cfg': _wifiCfg()}));
      streaming = true;
      notifyListeners();
      while (!done.isCompleted && _keepGoing && _wifi) {
        await Future.any([done.future, Future.delayed(const Duration(milliseconds: 300))]);
      }
    } catch (_) {
      // no se pudo abrir
    }
    streaming = false;
    _ws = null;
    await sub.cancel();
    try {
      await ch.sink.close();
    } catch (_) {}
    return got;
  }

  /// Por Internet: el PC empuja las imágenes por el canal de Supabase mientras el móvil le dice que sigue mirando.
  Future<bool> _streamRemote() async {
    _shown = 0;
    final sub = Link.instance.events.listen((e) async {
      if (e.$1 != 'frame' || e.$2 is! Map) return;
      final a = e.$2 as Map;
      try {
        final img = a['img'] as String?;
        await _show(a, img == null || img.isEmpty ? Uint8List(0) : base64Decode(img));
      } catch (_) {}
      Link.instance.fire('screen.ack', {});
    });
    try {
      await Link.instance.call('screen.stream', {..._remoteCfg(), 'cfg': true});
    } on LinkError {
      await sub.cancel();
      return false;
    }
    streaming = true;
    notifyListeners();
    var sentVersion = _cfgVersion;
    var lastKeep = DateTime.now();
    while (_keepGoing && !_wifi) {
      await Future.delayed(const Duration(milliseconds: 300));
      if (sentVersion != _cfgVersion) {
        sentVersion = _cfgVersion;
        lastKeep = DateTime.now();
        Link.instance.fire('screen.stream', {..._remoteCfg(), 'cfg': true});
      } else if (DateTime.now().difference(lastKeep) > const Duration(seconds: 4)) {
        lastKeep = DateTime.now();
        Link.instance.fire('screen.stream', _remoteCfg());
      }
    }
    streaming = false;
    Link.instance.fire('screen.stream', {'on': false});
    await sub.cancel();
    return true;
  }

  /// Decodifica fuera del dibujo y cambia la imagen de golpe (sin parpadeos).
  Future<void> _show(Map h, Uint8List data) async {
    final seq = (h['seq'] as num?)?.toInt() ?? ++_seq;
    if (h['fmt'] == 'locked') {
      error = 'El PC está bloqueado. Desbloquéalo para ver la pantalla.';
      notifyListeners();
      return;
    }
    if (data.isEmpty) return;
    _bytes += data.length;
    final codec = await ui.instantiateImageCodec(data);
    final fi = await codec.getNextFrame();
    codec.dispose();
    if (_disposed || seq < _shown) {
      fi.image.dispose();
      return;
    }
    _shown = seq;
    _old?.dispose();
    _old = image;
    image = fi.image;
    hd = h['hd'] == true;
    format = (h['fmt'] as String?) ?? 'jpeg';
    resW = fi.image.width;
    resH = fi.image.height;
    encodeMs = (h['ms'] as num?)?.toInt() ?? 0;
    final sw = h['sw'] as num?, sh = h['sh'] as num?;
    if (sw != null && sh != null && sw > 0 && sh > 0) aspect = sw / sh;
    error = null;
    if (!hd) _frames++;
    notifyListeners();
  }

  // ── Modo antiguo: imágenes una a una (por si el PC no tiene la imagen en directo) ──

  /// Tamaño, calidad y tope de bytes de la imagen en directo.
  (int, int, int) _live() {
    if (_wifi) {
      return switch (quality) {
        'ahorro' => (1024, 50, 0),
        'alta' => (2560, 80, 0),
        _ => _zoom > 1.4 ? (2560, 72, 0) : (1600, 70, 0),
      };
    }
    return switch (quality) {
      'ahorro' => (640, 42, 45000),
      'alta' => (1280, 64, 120000),
      _ => _zoom > 1.4 ? (1280, 58, 100000) : (960, 58, 75000),
    };
  }

  (int, int, int) _sharp() => _wifi ? (2560, 90, 0) : (1920, 80, 125000);

  Future<void> _poll(Duration time) async {
    final end = DateTime.now().add(time);
    _shown = 0;
    while (_keepGoing && DateTime.now().isBefore(end)) {
      final seq = ++_seq;
      final (w, q, mb) = _live();
      try {
        final img = await Link.instance.screenshot(screen: screen, width: w, quality: q, maxBytes: mb, onlyIfChanged: true);
        if (_disposed) break;
        if (img == null) {
          if (!hd && quality != 'ahorro' && !_sharpening) {
            await _sharpen();
          } else {
            await Future.delayed(Duration(milliseconds: _wifi ? 220 : 400));
          }
          continue;
        }
        await _show({'seq': seq, 'hd': _wifi && quality == 'alta'}, img);
      } on LinkError catch (e) {
        error = e.message;
        notifyListeners();
        await Future.delayed(const Duration(seconds: 2));
      } catch (_) {
        await Future.delayed(const Duration(seconds: 1));
      }
      if (!_wifi) await Future.delayed(const Duration(milliseconds: 100));
    }
  }

  Future<void> _sharpen() async {
    _sharpening = true;
    final seq = ++_seq;
    try {
      final (w, q, mb) = _sharp();
      final img = await Link.instance.screenshot(screen: screen, width: w, quality: q, maxBytes: mb);
      if (img != null && !_disposed) await _show({'seq': seq, 'hd': true}, img);
    } catch (_) {
      // si falla, se sigue con la normal
    } finally {
      _sharpening = false;
    }
  }

  Future<void> cmd(BuildContext? context, String c, Map<String, dynamic> args) async {
    try {
      await Link.instance.call(c, args);
    } on LinkError catch (e) {
      if (context != null && context.mounted) toast(context, e.message, error: true);
    }
  }

  /// Manda el portapapeles del móvil al PC y lo pega (Ctrl+V).
  Future<void> pasteToPc(BuildContext context) async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text ?? '';
    if (t.isEmpty) {
      if (context.mounted) toast(context, 'El portapapeles del móvil está vacío', error: true);
      return;
    }
    try {
      await Link.instance.call('clip.set', {'text': t});
      await Link.instance.call('input.key', {'combo': 'ctrl+v'});
      if (context.mounted) toast(context, 'Pegado en el PC');
    } on LinkError catch (e) {
      if (context.mounted) toast(context, e.message, error: true);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _fpsTimer?.cancel();
    final img = image, old = _old;
    image = null;
    _old = null;
    // Se liberan después del último dibujo.
    Future.delayed(const Duration(milliseconds: 500), () {
      img?.dispose();
      old?.dispose();
    });
    // Al salir de la pantalla, que no quede ninguna tecla ni clic pillado en el PC.
    Link.instance.fire('input.release', {});
    _fpsTimer?.cancel();
    super.dispose();
  }
}

/// La imagen del PC con todos los gestos: tocar = clic, mantener = clic derecho, arrastrar = arrastrar,
/// dos dedos = zoom y mover (modo tocar) o desplazar (modo touchpad).
class RemoteSurface extends StatefulWidget {
  const RemoteSurface({super.key, required this.session, this.rounded = true});
  final ScreenSession session;
  final bool rounded;

  @override
  State<RemoteSurface> createState() => _RemoteSurfaceState();
}

class _RemoteSurfaceState extends State<RemoteSurface> {
  ScreenSession get s => widget.session;

  // zoom de la vista (solo en modo tocar)
  double _zoom = 1;
  Offset _pan = Offset.zero;
  double _zoomStart = 1;
  Offset _panStart = Offset.zero;
  Offset _focalStart = Offset.zero;
  bool _multi = false;
  bool _dragging = false;
  Future<dynamic>? _dragStart;

  /// Suelta el clic cuando el «pulsar» ya ha llegado al PC (nunca antes).
  void _releaseDrag() {
    final start = _dragStart ?? Future.value();
    _dragStart = null;
    start.whenComplete(() => Link.instance.call('input.hold', {'down': false}).catchError((_) => null));
  }

  // touchpad
  double _accX = 0, _accY = 0, _accScroll = 0;
  DateTime _lastMove = DateTime(2000);
  DateTime _lastAbs = DateTime(2000);

  @override
  void initState() {
    super.initState();
    s.attach();
  }

  @override
  void dispose() {
    s.detach();
    if (_dragging || _dragStart != null) _releaseDrag();
    Link.instance.fire('input.release', {});
    super.dispose();
  }

  Rect _imageRect(Size box) {
    final boxAr = box.width / box.height;
    if (boxAr > s.aspect) {
      final w = box.height * s.aspect;
      return Rect.fromLTWH((box.width - w) / 2, 0, w, box.height);
    }
    final h = box.width / s.aspect;
    return Rect.fromLTWH(0, (box.height - h) / 2, box.width, h);
  }

  Offset? _fraction(Offset local, Size box) {
    // Deshace el zoom de la vista y pasa a fracción de la pantalla del PC.
    final p = (local - _pan) / _zoom;
    final r = _imageRect(box);
    final fx = (p.dx - r.left) / r.width;
    final fy = (p.dy - r.top) / r.height;
    if (fx < 0 || fx > 1 || fy < 0 || fy > 1) return null;
    return Offset(fx, fy);
  }

  Offset _clampPan(Offset pan, Size box, double zoom) {
    final minX = box.width * (1 - zoom), minY = box.height * (1 - zoom);
    return Offset(pan.dx.clamp(minX, 0.0), pan.dy.clamp(minY, 0.0));
  }

  void _resetZoom() => setState(() {
        _zoom = 1;
        s.zoom = 1;
        _pan = Offset.zero;
      });

  Widget _touchpad(Widget child) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        s.cmd(context, 'input.click', {'button': 'left'});
      },
      onDoubleTap: () => s.cmd(context, 'input.click', {'button': 'left', 'double': true}),
      onLongPress: () {
        HapticFeedback.mediumImpact();
        s.cmd(context, 'input.click', {'button': 'right'});
      },
      onScaleUpdate: (d) {
        if (d.pointerCount >= 2) {
          _accScroll += d.focalPointDelta.dy;
          final notches = (_accScroll / 28).truncate();
          if (notches != 0) {
            _accScroll -= notches * 28;
            Link.instance.fire('input.scroll', {'dy': notches});
          }
          return;
        }
        final speed = d.focalPointDelta.distance;
        final gain = 1.6 + (speed / 12).clamp(0.0, 2.4);
        _accX += d.focalPointDelta.dx * gain;
        _accY += d.focalPointDelta.dy * gain;
        final now = DateTime.now();
        if (now.difference(_lastMove).inMilliseconds >= 25) {
          final dx = _accX.round(), dy = _accY.round();
          if (dx != 0 || dy != 0) {
            Link.instance.fire('input.move', {'dx': dx, 'dy': dy});
            _accX -= dx;
            _accY -= dy;
          }
          _lastMove = now;
        }
      },
      child: child,
    );
  }

  Widget _touch(Size box, Widget child) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) {
        final f = _fraction(d.localPosition, box);
        if (f == null) return;
        HapticFeedback.selectionClick();
        s.cmd(context, 'input.click', {'x': f.dx, 'y': f.dy, 'button': 'left', 'screen': s.screen});
      },
      onDoubleTapDown: (d) {
        final f = _fraction(d.localPosition, box);
        if (f != null) s.cmd(context, 'input.click', {'x': f.dx, 'y': f.dy, 'button': 'left', 'double': true, 'screen': s.screen});
      },
      onDoubleTap: () {},
      onLongPressStart: (d) {
        final f = _fraction(d.localPosition, box);
        if (f == null) return;
        HapticFeedback.mediumImpact();
        s.cmd(context, 'input.click', {'x': f.dx, 'y': f.dy, 'button': 'right', 'screen': s.screen});
      },
      onScaleStart: (d) {
        _multi = d.pointerCount >= 2;
        _zoomStart = _zoom;
        _panStart = _pan;
        _focalStart = d.localFocalPoint;
        _dragging = false;
      },
      onScaleUpdate: (d) {
        if (d.pointerCount >= 2 || _multi) {
          // Dos dedos: zoom y mover la vista.
          if (!_multi) {
            _multi = true;
            _zoomStart = _zoom;
            _panStart = _pan;
            _focalStart = d.localFocalPoint;
            if (_dragging) {
              _dragging = false;
              _releaseDrag();
            }
          }
          final z = (_zoomStart * d.scale).clamp(1.0, 5.0);
          // Mantiene bajo los dedos el mismo punto de la imagen.
          final content = (_focalStart - _panStart) / _zoomStart;
          final pan = d.localFocalPoint - content * z;
          setState(() {
            _zoom = z;
            s.zoom = z;
            _pan = _clampPan(pan, box, z);
          });
          return;
        }
        // Un dedo: arrastrar con el botón izquierdo pulsado.
        final f = _fraction(d.localFocalPoint, box);
        if (f == null) return;
        if (!_dragging) {
          if ((d.localFocalPoint - _focalStart).distance < 8) return;
          _dragging = true;
          final f0 = _fraction(_focalStart, box) ?? f;
          // En orden y sin perderse: primero ir al punto, luego pulsar.
          _dragStart = Link.instance
              .call('input.to', {'x': f0.dx, 'y': f0.dy, 'screen': s.screen})
              .then((_) => Link.instance.call('input.hold', {'down': true}))
              .catchError((_) => null);
        }
        final now = DateTime.now();
        if (now.difference(_lastAbs).inMilliseconds < 33) return;
        _lastAbs = now;
        Link.instance.fire('input.to', {'x': f.dx, 'y': f.dy, 'screen': s.screen});
      },
      onScaleEnd: (_) {
        if (_dragging) _releaseDrag();
        _dragging = false;
        _multi = false;
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => LayoutBuilder(builder: (context, c) {
        final box = Size(c.maxWidth, c.maxHeight);
        final accent = s.touchpad ? C.red : C.blue;
        final image = Stack(fit: StackFit.expand, children: [
          ClipRect(
            child: Transform(
              transform: Matrix4.identity()
                ..translateByDouble(_pan.dx, _pan.dy, 0, 1)
                ..scaleByDouble(_zoom, _zoom, 1, 1),
              child: s.image != null
                  ? RawImage(image: s.image, fit: BoxFit.contain, filterQuality: _zoom > 1.01 ? FilterQuality.high : FilterQuality.medium)
                  : const SizedBox.expand(),
            ),
          ),
          if (s.image == null && s.error == null) const Center(child: CircularProgressIndicator(color: C.blue)),
          if (s.error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(s.error!, textAlign: TextAlign.center, style: T.b.copyWith(color: C.text)),
              ),
            ),
          if (s.touchpad)
            Positioned(
              left: 10,
              bottom: 10,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: Colors.black.withAlpha(0xAA), borderRadius: BorderRadius.circular(10)),
                  child: const Text('Touchpad · 1 dedo mueve · 2 dedos desplazan', style: TextStyle(fontFamily: T.body, fontSize: 11.5, color: C.text2)),
                ),
              ),
            ),
          if (!s.touchpad && _zoom > 1.01)
            Positioned(
              right: 10,
              bottom: 10,
              child: GestureDetector(
                onTap: _resetZoom,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(color: Colors.black.withAlpha(0xBB), borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
                  child: Text('${_zoom.toStringAsFixed(1)}× · quitar zoom', style: const TextStyle(fontFamily: T.body, fontSize: 12, fontWeight: FontWeight.w700, color: C.text)),
                ),
              ),
            ),
        ]);
        final surface = Container(
          decoration: BoxDecoration(
            borderRadius: widget.rounded ? BorderRadius.circular(16) : null,
            color: Colors.black,
            border: widget.rounded ? Border.all(color: accent.withAlpha(0x66)) : null,
            boxShadow: widget.rounded ? [BoxShadow(color: accent.withAlpha(0x33), blurRadius: 24)] : null,
          ),
          clipBehavior: widget.rounded ? Clip.antiAlias : Clip.none,
          child: image,
        );
        return s.touchpad ? _touchpad(surface) : _touch(box, surface);
      }),
    );
  }
}

/// Teclas rápidas.
const quickKeys = [
  ('📸 Al móvil', 'capture'),
  ('Pegar en el PC', 'paste'),
  ('Clic der.', 'rclick'),
  ('Esc', 'esc'),
  ('Intro', 'enter'),
  ('Tab', 'tab'),
  ('Borrar', 'backspace'),
  ('Supr', 'delete'),
  ('Win', 'win'),
  ('Alt+Tab', 'alt+tab'),
  ('Escritorio', 'win+d'),
  ('Copiar', 'ctrl+c'),
  ('Pegar', 'ctrl+v'),
  ('Deshacer', 'ctrl+z'),
  ('←', 'left'),
  ('↑', 'up'),
  ('↓', 'down'),
  ('→', 'right'),
  ('Espacio', 'space'),
  ('Cerrar', 'alt+f4'),
  ('Pant. completa', 'f11'),
  ('Captura', 'win+shift+s'),
  ('Admin. tareas', 'ctrl+shift+esc'),
  ('Soltar teclas', 'release'),
];

void runQuickKey(BuildContext context, ScreenSession s, String key) {
  HapticFeedback.selectionClick();
  if (key == 'paste') {
    s.pasteToPc(context);
  } else if (key == 'capture') {
    captureToPhone(context, s.screen);
  } else if (key == 'release') {
    Link.instance.call('input.release').then((n) {
      if (context.mounted) toast(context, (n is int && n > 0) ? 'Teclas y ratón soltados' : 'No había nada pillado');
    }).catchError((_) {});
  } else if (key == 'rclick') {
    s.cmd(context, 'input.click', {'button': 'right'});
  } else {
    s.cmd(context, 'input.key', {'combo': key});
  }
}

/// Campo de texto que manda cada letra al PC al momento (con borrar e intro).
class LiveKeyboardField extends StatefulWidget {
  const LiveKeyboardField({super.key, required this.focus, this.dense = false});
  final FocusNode focus;
  final bool dense;

  @override
  State<LiveKeyboardField> createState() => _LiveKeyboardFieldState();
}

class _LiveKeyboardFieldState extends State<LiveKeyboardField> {
  static const _sentinel = '​​';
  final _c = TextEditingController(text: _sentinel);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    if (v.length < _sentinel.length) {
      for (var i = 0; i < _sentinel.length - v.length; i++) {
        Link.instance.fire('input.key', {'combo': 'backspace'});
      }
    } else if (v.length > _sentinel.length) {
      final typed = v.replaceAll('​', '');
      if (typed.isNotEmpty) Link.instance.fire('input.text', {'text': typed});
    }
    _c.value = const TextEditingValue(text: _sentinel, selection: TextSelection.collapsed(offset: _sentinel.length));
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _c,
      focusNode: widget.focus,
      autocorrect: false,
      enableSuggestions: false,
      style: T.b.copyWith(color: C.text),
      decoration: InputDecoration(
        isDense: widget.dense,
        hintText: 'Escribe: cada letra llega al PC al momento',
        prefixIcon: const Icon(Icons.keyboard_alt_outlined, color: C.blueSoft),
      ),
      onChanged: _onChanged,
      onSubmitted: (_) {
        Link.instance.fire('input.key', {'combo': 'enter'});
        widget.focus.requestFocus();
      },
    );
  }
}


bool _capturing = false;

/// Hace una captura del PC y la guarda en la galería del móvil (Imágenes › control).
Future<void> captureToPhone(BuildContext context, int screen) async {
  if (_capturing) return;
  _capturing = true;
  HapticFeedback.mediumImpact();
  toast(context, 'Haciendo captura del PC…');
  try {
    final jpg = await Link.instance.capture(screen: screen);
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final name = 'PC_${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}${two(now.second)}.jpg';
    final f = File('${await Native.tempDir()}/$name');
    await f.writeAsBytes(jpg, flush: true);
    final uri = await Native.saveToGallery(f.path, name);
    try {
      await f.delete();
    } catch (_) {}
    if (context.mounted) {
      toast(context, 'Captura guardada en la galería', action: ('Ver', () => Native.openFile(uri, name)));
    }
  } on LinkError catch (e) {
    if (context.mounted) toast(context, e.message, error: true);
  } catch (e) {
    if (context.mounted) toast(context, 'No se pudo guardar la captura: $e', error: true);
  } finally {
    _capturing = false;
  }
}


/// Elegir la calidad de la imagen del PC.
Future<void> showQualitySheet(BuildContext context, ScreenSession s) async {
  HapticFeedback.selectionClick();
  final opts = [
    ('ahorro', 'Ahorro', 'Más fluida y gasta menos datos. Ideal con datos móviles flojos.', Icons.speed_rounded),
    ('auto', 'Automática', 'En directo a 1080p (1440p con zoom). Al quedarse quieta llega nítida, sin pérdida, para leer perfecto.', Icons.auto_awesome_rounded),
    ('alta', 'Máxima', 'En directo a la resolución completa del PC. Por Internet gasta más datos.', Icons.hd_rounded),
  ];
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: C.popup,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Calidad de imagen', style: T.h2),
          const SizedBox(height: 4),
          ListenableBuilder(
            listenable: s,
            builder: (_, __) => Text(statsLabel(s), style: T.cap.copyWith(color: C.blueSoft)),
          ),
          const SizedBox(height: 10),
          for (final (id, title, sub, icon) in opts)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: Icon(icon, color: s.quality == id ? C.blueSoft : C.muted),
              title: Text(title, style: T.h3.copyWith(color: s.quality == id ? C.text : C.text2)),
              subtitle: Text(sub, style: T.cap),
              trailing: s.quality == id ? const Icon(Icons.check_circle_rounded, color: C.blue) : null,
              onTap: () {
                s.setQuality(id);
                Navigator.pop(c);
              },
            ),
        ]),
      ),
    ),
  );
}

/// Texto corto del estado de la imagen: «12 fps · HD».
String qualityLabel(ScreenSession s) {
  if (!s.live) return 'En pausa';
  if (s.hd) return s.format == 'png' ? 'Nítida · ${s.resH}p' : 'HD · ${s.resH}p';
  return '${s.fps} fps · ${s.resH}p';
}

/// Datos técnicos: fps, KB/s, resolución y cómo llega.
String statsLabel(ScreenSession s) {
  final via = Link.instance.mode == LinkMode.wifi ? 'Wi-Fi' : 'Internet';
  final how = s.streaming ? 'en directo' : 'imagen a imagen';
  return '${s.fps} fps · ${s.kbps} KB/s · ${s.resW}×${s.resH} · PC ${s.encodeMs} ms · $via $how';
}


/// Enciende o apaga el sonido del PC en el móvil.
Future<void> toggleSound(BuildContext context) async {
  HapticFeedback.selectionClick();
  final was = PcSound.instance.playing;
  final err = await PcSound.instance.toggle();
  if (!context.mounted) return;
  if (err != null) {
    toast(context, err, error: true);
  } else {
    toast(context, was ? 'Sonido del PC quitado' : 'Escuchando el PC en el móvil');
  }
}
