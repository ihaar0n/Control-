import 'package:flutter/services.dart';

/// Puente con la parte nativa de Android (servicio de avisos, archivos, compartir).
class Native {
  static const _ch = MethodChannel('control/native');
  static void Function(Map<String, String>)? onShared;
  static Map<String, String>? _early;

  static void init() {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'onShared' && call.arguments is Map) {
        final m = Map<String, String>.from(call.arguments as Map);
        if (onShared != null) {
          onShared!(m);
        } else {
          _early = m;
        }
      }
      return null;
    });
  }

  static Future<Map<String, String>?> takeShared() async {
    if (_early != null) {
      final e = _early;
      _early = null;
      return e;
    }
    final r = await _ch.invokeMethod('getShared');
    return r == null ? null : Map<String, String>.from(r as Map);
  }

  /// Guarda la configuración para el servicio en segundo plano y lo arranca.
  static Future<void> startService(Map<String, dynamic> config) => _ch.invokeMethod('startService', config);

  static Future<void> stopService() => _ch.invokeMethod('stopService');

  static Future<bool> serviceRunning() async => (await _ch.invokeMethod('serviceRunning')) == true;

  static Future<bool> requestNotifications() async => (await _ch.invokeMethod('requestNotifications')) == true;

  static Future<bool> batteryUnrestricted() async => (await _ch.invokeMethod('batteryUnrestricted')) == true;

  static Future<void> askBatteryUnrestricted() => _ch.invokeMethod('askBatteryUnrestricted');

  /// Abre el selector de archivos. Devuelve {path, name, size} con una copia local.
  static Future<Map<String, dynamic>?> pickFile() async {
    final r = await _ch.invokeMethod('pickFile');
    return r == null ? null : Map<String, dynamic>.from(r as Map);
  }

  /// Elegir una imagen de la galería (para adjuntar a un reporte).
  static Future<Map<String, dynamic>?> pickImage() async {
    final r = await _ch.invokeMethod('pickImage');
    return r == null ? null : Map<String, dynamic>.from(r as Map);
  }

  /// Imagen reducida a JPEG (máx. 1600 px).
  static Future<Uint8List> compressImage(String path) async => (await _ch.invokeMethod('compressImage', {'path': path})) as Uint8List;

  /// «Google Pixel 10 · Android 16»
  static Future<String> deviceInfo() async => (await _ch.invokeMethod('deviceInfo')) as String;

  /// Compartir un texto (enlace) con otra app.
  static Future<void> shareText(String text) => _ch.invokeMethod('shareText', {'text': text});

  static Future<void> vibrate() => _ch.invokeMethod('vibrate');

  /// Carpeta temporal donde bajar archivos antes de guardarlos.
  static Future<String> tempDir() async => (await _ch.invokeMethod('tempDir')) as String;

  /// Copia un archivo a Descargas/control del móvil. Devuelve su dirección (content://…).
  static Future<String> saveToDownloads(String path, String name) async =>
      (await _ch.invokeMethod('saveToDownloads', {'path': path, 'name': name})) as String;

  /// Abre un archivo guardado con la app que toque.
  /// Guarda una imagen en la galería (Imágenes › control). Devuelve su uri.
  static Future<String> saveToGallery(String path, String name) async =>
      (await _ch.invokeMethod('saveToGallery', {'path': path, 'name': name})) as String;

  /// Sonido del PC en el móvil.
  static Future<void> audioStart(String url) => _ch.invokeMethod('audioStart', {'url': url});
  static Future<void> audioStop() => _ch.invokeMethod('audioStop');
  static Future<Map> audioState() async => (await _ch.invokeMethod('audioState')) as Map;

  static Future<void> openFile(String uri, String name) => _ch.invokeMethod('openFile', {'uri': uri, 'name': name});
}
