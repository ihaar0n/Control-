import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as cg;

/// Datos del QR del PC.
class Pairing {
  Pairing({required this.name, required this.hosts, required this.port, required this.id, required this.key, this.su = '', this.sk = '', this.mac = '', this.bcast = ''});

  String name;
  List<String> hosts;
  int port;
  final String id;
  final String key;
  String su;
  String sk;

  /// Para encender el PC a distancia (Wake-on-LAN).
  String mac;
  String bcast;

  bool get hasRemote => su.startsWith('https://') && sk.length > 20;

  static Pairing? parse(String raw) {
    final t = raw.trim();
    if (!t.startsWith('CONTROL1')) return null;
    try {
      final j = jsonDecode(t.substring(8)) as Map<String, dynamic>;
      return Pairing(
        name: (j['n'] ?? 'PC') as String,
        hosts: ((j['h'] ?? []) as List).map((e) => e.toString()).toList(),
        port: (j['p'] ?? 47800) as int,
        id: j['id'] as String,
        key: j['k'] as String,
        su: (j['su'] ?? '') as String,
        sk: (j['sk'] ?? '') as String,
      );
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> toJson() => {'n': name, 'h': hosts, 'p': port, 'id': id, 'k': key, 'su': su, 'sk': sk, 'mac': mac, 'bc': bcast};

  static Pairing fromJson(Map<String, dynamic> j) => Pairing(
        name: j['n'] as String,
        hosts: (j['h'] as List).map((e) => e.toString()).toList(),
        port: j['p'] as int,
        id: j['id'] as String,
        key: j['k'] as String,
        su: (j['su'] ?? '') as String,
        sk: (j['sk'] ?? '') as String,
        mac: (j['mac'] ?? '') as String,
        bcast: (j['bc'] ?? '') as String,
      );

  /// Etiqueta pública que devuelve /ping para saber que es TU PC.
  String get tag => sha256.convert(utf8.encode('control:$id')).toString().substring(0, 10);
}

/// Mensajes firmados con HMAC-SHA256 (mismo formato que el PC).
class Envelope {
  Envelope(String base64Key)
      : _hmac = Hmac(sha256, base64Decode(base64Key)),
        _encKey = cg.SecretKey(sha256.convert([...utf8.encode('control-cifrado'), ...base64Decode(base64Key)]).bytes);
  final Hmac _hmac;
  final cg.SecretKey _encKey;
  static final _aes = cg.AesGcm.with256bits();

  /// AES-256-GCM: base64(nonce 12 | cifrado | etiqueta 16). Igual que el PC y el servicio.
  Future<String> encrypt(String text) async {
    final box = await _aes.encrypt(utf8.encode(text), secretKey: _encKey, nonce: _aes.newNonce());
    return base64Encode([...box.nonce, ...box.cipherText, ...box.mac.bytes]);
  }

  Future<String?> decrypt(String b64) async {
    try {
      final all = base64Decode(b64);
      if (all.length < 28) return null;
      final box = cg.SecretBox(all.sublist(12, all.length - 16), nonce: all.sublist(0, 12), mac: cg.Mac(all.sublist(all.length - 16)));
      return utf8.decode(await _aes.decrypt(box, secretKey: _encKey));
    } catch (_) {
      return null;
    }
  }
  static final _rnd = Random.secure();

  static int get now => DateTime.now().millisecondsSinceEpoch;

  static String newId() => List.generate(16, (_) => _rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  String sign(String text) => _hmac.convert(utf8.encode(text)).toString();

  String seal(Map<String, dynamic> body) {
    body['ts'] ??= now;
    body['id'] ??= newId();
    final b = jsonEncode(body);
    return jsonEncode({'b': b, 's': sign(b)});
  }

  /// Devuelve el cuerpo si la firma es correcta y la hora es razonable.
  Map<String, dynamic>? open(String raw) {
    try {
      final env = jsonDecode(raw) as Map<String, dynamic>;
      final b = env['b'] as String;
      final s = env['s'] as String;
      if (!_eq(sign(b), s.toLowerCase())) return null;
      final body = jsonDecode(b) as Map<String, dynamic>;
      final ts = (body['ts'] ?? 0) as int;
      if ((now - ts).abs() > 5 * 60 * 1000) return null;
      return body;
    } catch (_) {
      return null;
    }
  }

  static bool _eq(String a, String b) {
    if (a.length != b.length) return false;
    var r = 0;
    for (var i = 0; i < a.length; i++) {
      r |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return r == 0;
  }
}
