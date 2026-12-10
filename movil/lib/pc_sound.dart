import 'dart:async';

import 'package:flutter/foundation.dart';

import 'link.dart';
import 'native.dart';

/// Escuchar en el móvil lo que suena en el PC (solo con el móvil en el mismo Wi-Fi).
class PcSound extends ChangeNotifier {
  PcSound._();
  static final instance = PcSound._();

  bool playing = false;
  Timer? _watch;
  DateTime _since = DateTime(2000);

  Future<String?> toggle() => playing ? stop().then((_) => null) : start();

  Future<String?> start() async {
    final url = Link.instance.audioUrl();
    if (url == null) return 'El sonido del PC solo llega con el móvil en el mismo Wi-Fi que el PC.';
    try {
      await Native.audioStart(url);
    } catch (e) {
      return 'No se pudo poner el sonido: $e';
    }
    playing = true;
    _since = DateTime.now();
    notifyListeners();
    _watch?.cancel();
    _watch = Timer.periodic(const Duration(seconds: 2), (_) => _check());
    return null;
  }

  Future<void> _check() async {
    if (!playing) return;
    if (Link.instance.mode != LinkMode.wifi) {
      await stop();
      return;
    }
    try {
      final st = await Native.audioState();
      // Si se cortó (después de darle tiempo a arrancar), se intenta volver a conectar.
      if (st['playing'] != true && DateTime.now().difference(_since) > const Duration(seconds: 5)) {
        final url = Link.instance.audioUrl();
        if (url == null) {
          await stop();
          return;
        }
        _since = DateTime.now();
        await Native.audioStart(url);
      }
    } catch (_) {}
  }

  Future<void> stop() async {
    _watch?.cancel();
    _watch = null;
    playing = false;
    notifyListeners();
    try {
      await Native.audioStop();
    } catch (_) {}
  }
}
