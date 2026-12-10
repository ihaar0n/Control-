import 'package:control/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

/// Comprueba que el móvil cifra y firma exactamente igual que el PC (AES-256-GCM + HMAC-SHA256).
/// El vector lo generó una implementación estándar (la misma que usa .NET en el PC).
void main() {
  const key = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=';
  const vec = 'BwcHBwcHBwcHBwcHlttPrhAL3jwUF8ooqT0AWUcsjqHXRuuP3sY/jNcIsZGQYtg5L5jUjWG55KKsKZ6UD4sD';
  const plain = '{"b":"hola desde el PC ñ","s":"x"}';

  test('descifra lo que cifra el PC', () async {
    expect(await Envelope(key).decrypt(vec), plain);
  });

  test('firma igual que el PC', () {
    expect(Envelope(key).sign('texto de prueba'), 'a1b8ed62aef50ddf267c939521933509c0c6b2a2d4e364d297579195e09973c1');
  });

  test('ida y vuelta', () async {
    final e = Envelope(key);
    final c = await e.encrypt(plain);
    expect(await e.decrypt(c), plain);
    expect(await Envelope('BwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwc=').decrypt(c), isNull);
  });

  test('mensaje firmado y abierto', () {
    final e = Envelope(key);
    final s = e.seal({'t': 'req', 'c': 'status', 'a': {}});
    expect(e.open(s)?['c'], 'status');
  });
}
