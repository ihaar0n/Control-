import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'native.dart';
import 'protocol.dart';
import 'remote.dart';

enum LinkMode { connecting, wifi, remote, offline }

class LinkError implements Exception {
  LinkError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Conexión con el PC: por Wi-Fi si está en casa, por Supabase si está fuera.
class Link extends ChangeNotifier {
  Link._();
  static final Link instance = Link._();

  static const _prefsKey = 'pairing';

  Pairing? pairing;
  Envelope? _env;
  LinkMode mode = LinkMode.connecting;
  String? _host;
  WebSocketChannel? _events;
  StreamSubscription? _eventsSub;
  RemoteChannel? _remote;
  Timer? _probe;
  final Map<String, Completer<dynamic>> _pending = {};
  final _eventCtl = StreamController<(String, dynamic)>.broadcast();

  /// Último estado conocido del PC.
  Map<String, dynamic>? status;
  DateTime? statusAt;
  List<dynamic> tasks = [];
  List<dynamic> schedule = [];

  Stream<(String, dynamic)> get events => _eventCtl.stream;
  bool get paired => pairing != null;

  /// El PC responde: por Wi-Fi siempre; por Internet si mandó su estado hace menos de 60 s.
  bool get pcOnline =>
      mode == LinkMode.wifi || (mode == LinkMode.remote && statusAt != null && DateTime.now().difference(statusAt!) < const Duration(seconds: 60));

  String get modeText => switch (mode) {
        LinkMode.wifi => 'Wi-Fi de casa',
        LinkMode.remote => pcOnline ? 'Por Internet' : 'Esperando al PC…',
        LinkMode.connecting => 'Conectando…',
        LinkMode.offline => 'Sin conexión',
      };

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_prefsKey);
    if (raw != null) {
      try {
        pairing = Pairing.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        _env = Envelope(pairing!.key);
      } catch (_) {
        pairing = null;
      }
    }
  }

  Future<void> pair(Pairing p) async {
    await disconnect();
    pairing = p;
    _env = Envelope(p.key);
    await _save();
    await syncService();
    notifyListeners();
  }

  Future<void> unpair() async {
    await disconnect();
    pairing = null;
    _env = null;
    status = null;
    final p = await SharedPreferences.getInstance();
    await p.remove(_prefsKey);
    await Native.stopService();
    notifyListeners();
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_prefsKey, jsonEncode(pairing!.toJson()));
  }

  /// Pasa la configuración al servicio de avisos en segundo plano.
  Future<void> syncService() async {
    final p = pairing;
    if (p == null) return;
    final prefs = await SharedPreferences.getInstance();
    try {
      await Native.startService({
        // Por defecto nada en segundo plano (no gasta batería). Se activa en Ajustes.
        'background': prefs.getBool('bg_on') ?? false,
        'name': p.name,
        'hosts': p.hosts.join(','),
        'port': p.port,
        'id': p.id,
        'key': p.key,
        'su': p.su,
        'sk': p.sk,
        'mac': p.mac,
        'bcast': p.bcast,
        'clip': prefs.getBool('clip') ?? true,
        'relay': prefs.getBool('relay') ?? false,
        for (final k in ['presence', 'leaveLock', 'leaveArm', 'arriveDisarm']) k: prefs.getBool(k) ?? true,
        // Nunca se enciende nada solo al llegar a casa.
        'arriveWake': false,
        'arriveWakePc': false,
      });
    } catch (_) {}
  }

  // ── Conexión ──────────────────────────────────────────────

  Future<void> connect() async {
    if (pairing == null) return;
    mode = LinkMode.connecting;
    notifyListeners();
    final ok = await _tryWifi();
    if (!ok) _startRemote();
    _probe?.cancel();
    // Cada 15 s: si estamos por Internet, prueba si ya hay Wi-Fi; si no, refresca el estado.
    _probe = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (mode == LinkMode.wifi) return;
      if (await _tryWifi()) {
        _remote?.close();
        _remote = null;
      } else if (mode == LinkMode.remote) {
        unawaited(call('status').then(_setStatus).catchError((_) {}));
        notifyListeners();
      }
    });
  }

  Future<void> disconnect() async {
    _probe?.cancel();
    await _eventsSub?.cancel();
    await _events?.sink.close();
    _events = null;
    _remote?.close();
    _remote = null;
    _host = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(LinkError('Conexión cerrada'));
    }
    _pending.clear();
  }

  bool asleep = false;

  /// La app se fue a segundo plano: se cierra todo para no gastar batería.
  Future<void> sleep() async {
    if (asleep) return;
    asleep = true;
    await disconnect();
    mode = LinkMode.connecting;
    notifyListeners();
  }

  /// Vuelve a intentarlo todo (al volver a la app o al tirar para refrescar).
  Future<void> refresh() async {
    if (asleep) {
      asleep = false;
      await connect();
      return;
    }
    if (mode == LinkMode.wifi) {
      try {
        _setStatus(await call('status'));
        return;
      } catch (_) {}
    }
    await disconnect();
    await connect();
  }

  Future<bool> _tryWifi() async {
    final p = pairing!;
    for (final h in p.hosts) {
      try {
        final r = await http.get(Uri.parse('http://$h:${p.port}/ping')).timeout(const Duration(milliseconds: 1500));
        if (r.statusCode != 200) continue;
        final j = jsonDecode(r.body) as Map<String, dynamic>;
        if (j['app'] != 'control' || j['tag'] != p.tag) continue;
        _host = h;
        mode = LinkMode.wifi;
        _openEvents();
        notifyListeners();
        try {
          final hello = await call('hello');
          _setStatus(hello);
          _adoptHello(hello);
        } catch (_) {}
        return true;
      } catch (_) {}
    }
    return false;
  }

  /// El PC dice cuáles son sus IP y su Supabase actuales: se guardan para la próxima vez.
  void _adoptHello(dynamic hello) {
    if (hello is! Map) return;
    final p = pairing!;
    var changed = false;
    final ips = (hello['ips'] as List?)?.map((e) => e.toString()).toList();
    if (ips != null && ips.isNotEmpty && ips.join(',') != p.hosts.join(',')) {
      // Se mantiene la que funciona primero.
      p.hosts = {if (_host != null) _host!, ...ips}.toList();
      changed = true;
    }
    final name = hello['name'] as String?;
    if (name != null && name != p.name) {
      p.name = name;
      changed = true;
    }
    final mac = hello['mac'] as String?;
    final bcast = hello['bcast'] as String?;
    if (mac != null && mac.isNotEmpty && mac != p.mac) {
      p.mac = mac;
      changed = true;
    }
    if (bcast != null && bcast.isNotEmpty && bcast != p.bcast) {
      p.bcast = bcast;
      changed = true;
    }
    final remote = hello['remote'] as Map?;
    if (remote != null) {
      final su = (remote['su'] ?? '') as String;
      final sk = (remote['sk'] ?? '') as String;
      if (su != p.su || sk != p.sk) {
        p.su = su;
        p.sk = sk;
        changed = true;
      }
    }
    if (changed) {
      _save();
      syncService();
    }
  }

  void _openEvents() {
    final p = pairing!;
    final ts = Envelope.now.toString();
    final sig = _env!.sign('events:$ts');
    try {
      final ws = IOWebSocketChannel.connect(Uri.parse('ws://$_host:${p.port}/events?ts=$ts&sig=$sig'), pingInterval: const Duration(seconds: 15));
      _events = ws;
      _eventsSub = ws.stream.listen(
        (d) => _onSealed(d as String),
        onDone: _onWifiLost,
        onError: (_) => _onWifiLost(),
      );
    } catch (_) {
      _onWifiLost();
    }
  }

  void _onWifiLost() {
    if (mode != LinkMode.wifi) return;
    _events = null;
    _host = null;
    mode = LinkMode.connecting;
    notifyListeners();
    Future.delayed(const Duration(seconds: 1), () async {
      if (pairing == null || mode == LinkMode.wifi) return;
      if (!await _tryWifi()) _startRemote();
    });
  }

  void _startRemote() {
    final p = pairing!;
    if (!p.hasRemote) {
      mode = LinkMode.offline;
      notifyListeners();
      return;
    }
    mode = LinkMode.remote;
    notifyListeners();
    if (_remote != null) return;
    _remote = RemoteChannel(
      url: p.su,
      key: p.sk,
      pairId: p.id,
      onMessage: _onRemotePayload,
      onState: (joined) {
        notifyListeners();
        if (joined) {
          call('status').then(_setStatus).catchError((_) {});
        }
      },
    )..connect();
  }

  void _setStatus(dynamic s) {
    if (s is Map<String, dynamic>) {
      status = s;
      statusAt = DateTime.now();
      final p = pairing;
      final mac = s['mac'] as String?;
      if (p != null && mac != null && mac.isNotEmpty && mac != p.mac) {
        p.mac = mac;
        p.bcast = (s['bcast'] as String?) ?? p.bcast;
        _save();
      }
      notifyListeners();
    }
  }

  Future<void> _onRemotePayload(Map<String, dynamic> p) async {
    final env = _env;
    if (env == null) return;
    final raw = p['e'] is String ? await env.decrypt(p['e'] as String) : p['d'] as String?;
    if (raw != null) _onSealed(raw);
  }

  void _onSealed(String raw) {
    final body = _env?.open(raw);
    if (body == null) return;
    final t = body['t'];
    if (t == 'res') {
      final c = _pending.remove(body['re']);
      if (c == null || c.isCompleted) return;
      if (body['e'] != null) {
        c.completeError(LinkError(body['e'] as String));
      } else {
        c.complete(body['r']);
      }
      return;
    }
    if (t == 'evt') {
      final cmd = body['c'] as String;
      final a = body['a'];
      if (cmd == 'status') _setStatus(a);
      if (cmd == 'tasks' && a is List) {
        tasks = a;
        notifyListeners();
      }
      if (cmd == 'security' && a is Map && status != null) {
        status!['armed'] = a['armed'];
        notifyListeners();
      }
      if (cmd == 'schedule' && a is List) {
        schedule = a;
        notifyListeners();
      }
      _eventCtl.add((cmd, a));
    }
  }

  // ── Órdenes ───────────────────────────────────────────────

  Future<dynamic> call(String cmd, [Map<String, dynamic>? args, Duration timeout = const Duration(seconds: 12)]) async {
    final p = pairing;
    final env = _env;
    if (p == null || env == null) throw LinkError('Primero empareja el móvil con el PC.');
    final id = Envelope.newId();
    final sealed = env.seal({'id': id, 't': 'req', 'c': cmd, 'a': args ?? {}});

    if (mode == LinkMode.wifi && _host != null) {
      try {
        final r = await http
            .post(Uri.parse('http://$_host:${p.port}/api'), body: sealed, headers: {'Content-Type': 'application/json'})
            .timeout(timeout);
        if (r.statusCode == 401) throw LinkError('El PC no reconoce este móvil. Vuelve a escanear el QR.');
        final body = env.open(utf8.decode(r.bodyBytes));
        if (body == null) throw LinkError('Respuesta no válida del PC.');
        if (body['e'] != null) throw LinkError(body['e'] as String);
        return body['r'];
      } on LinkError {
        rethrow;
      } catch (_) {
        _onWifiLost();
        throw LinkError('Se ha perdido la conexión Wi-Fi con el PC.');
      }
    }

    final remote = _remote;
    if (remote == null || !remote.joined) {
      throw LinkError(p.hasRemote ? 'Conectando por Internet… prueba en unos segundos.' : 'No estás en el Wi-Fi de casa y falta configurar Supabase en el PC.');
    }
    final c = Completer<dynamic>();
    _pending[id] = c;
    remote.send(await env.encrypt(sealed));
    return c.future.timeout(timeout, onTimeout: () {
      _pending.remove(id);
      throw LinkError('El PC no responde. Puede estar apagado, suspendido o sin Internet.');
    });
  }

  /// Envía un archivo. Por Wi-Fi sin límite; por Internet hasta 10 MB en trozos.
  Future<String> sendFile(String path, String name, void Function(double) progress) async {
    final p = pairing!;
    final env = _env!;
    final file = File(path);
    final size = await file.length();

    if (mode == LinkMode.wifi && _host != null) {
      final header = base64Encode(utf8.encode(env.seal({'t': 'req', 'c': 'file.put', 'a': {'name': name, 'size': size}})));
      final req = http.StreamedRequest('POST', Uri.parse('http://$_host:${p.port}/upload'))
        ..headers['X-Control'] = header
        ..contentLength = size;
      var sent = 0;
      final done = req.send();
      await for (final chunk in file.openRead()) {
        req.sink.add(chunk);
        sent += chunk.length;
        progress(sent / size);
      }
      await req.sink.close();
      final res = await done.timeout(const Duration(minutes: 2));
      final text = await res.stream.bytesToString();
      if (res.statusCode == 401) throw LinkError('El PC no reconoce este móvil. Vuelve a escanear el QR.');
      final body = env.open(text);
      if (body == null) throw LinkError('El PC no ha confirmado el archivo.');
      return body['r'] as String;
    }

    if (size > 10 * 1024 * 1024) throw LinkError('Fuera de casa el límite es 10 MB. En el Wi-Fi de casa no hay límite.');
    final bytes = await file.readAsBytes();
    const chunk = 96 * 1024;
    final n = (bytes.length / chunk).ceil().clamp(1, 1 << 20);
    final fid = Envelope.newId();
    String result = name;
    for (var i = 0; i < n; i++) {
      final part = bytes.sublist(i * chunk, ((i + 1) * chunk).clamp(0, bytes.length));
      final r = await call('file.chunk', {'fid': fid, 'name': name, 'i': i, 'n': n, 'data': base64Encode(part)}, const Duration(seconds: 25));
      if (r is String && r != 'ok') result = r;
      progress((i + 1) / n);
    }
    return result;
  }

  // ── Extra: ratón/teclado, pantalla, bajar archivos, encender ──

  final _http = http.Client();
  int _inflight = 0;

  /// Orden rápida sin esperar respuesta (movimientos de ratón, teclas). Se descarta si hay atasco.
  void fire(String cmd, Map<String, dynamic> args) {
    final p = pairing;
    final env = _env;
    if (p == null || env == null || _inflight > 6) return;
    final sealed = env.seal({'id': Envelope.newId(), 't': 'req', 'c': cmd, 'a': args});
    if (mode == LinkMode.wifi && _host != null) {
      _inflight++;
      _http
          .post(Uri.parse('http://$_host:${p.port}/api'), body: sealed, headers: {'Content-Type': 'application/json'})
          .timeout(const Duration(seconds: 5))
          .catchError((_) => http.Response('', 599))
          .whenComplete(() => _inflight--);
    } else {
      final r = _remote;
      if (r == null || !r.joined) return;
      _inflight++;
      env.encrypt(sealed).then(r.send).whenComplete(() => _inflight--);
    }
  }

  // Huella de la última imagen de cada «perfil» (tamaño, calidad y monitor), para no volver a bajar la misma.
  final Map<String, String> _shotHash = {};

  /// Captura del monitor [screen] en JPEG de [width] px y calidad [quality].
  /// Con [onlyIfChanged] devuelve null si la pantalla está igual que la última vez con ese mismo perfil.
  /// [maxBytes] solo se usa por Internet (Supabase no deja mandar mensajes muy grandes).
  Future<Uint8List?> screenshot({int screen = 0, int width = 1280, int quality = 60, int maxBytes = 0, bool onlyIfChanged = false}) async {
    final p = pairing;
    final env = _env;
    if (p == null || env == null) throw LinkError('Primero empareja el móvil con el PC.');
    final key = '${mode.name}:$width:$quality:$screen';
    final last = onlyIfChanged ? _shotHash[key] : null;
    if (mode == LinkMode.wifi && _host != null) {
      final ts = Envelope.now.toString();
      final sig = env.sign('shot:$ts:$width:$quality:$screen');
      final url = 'http://$_host:${p.port}/shot?ts=$ts&w=$width&q=$quality&s=$screen&sig=$sig${last != null ? '&last=$last' : ''}';
      final r = await _http.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
      if (r.statusCode == 204) return null;
      if (r.statusCode == 409) throw LinkError(utf8.decode(r.bodyBytes));
      if (r.statusCode != 200) throw LinkError('No se pudo ver la pantalla (${r.statusCode}).');
      final h = r.headers['x-hash'];
      if (h != null) _shotHash[key] = h;
      return r.bodyBytes;
    }
    final r = await call('screen.shot', {'w': width, 'q': quality, 'screen': screen, 'mb': maxBytes, 'last': last},
        const Duration(seconds: 15)) as Map;
    final h = r['hash'] as String?;
    if (h != null) _shotHash[key] = h;
    if (r['same'] == true) return null;
    return base64Decode(r['img'] as String);
  }

  /// Imagen en directo por Wi-Fi (WebSocket). Null si ahora no hay Wi-Fi con el PC.
  IOWebSocketChannel? openScreenStream() {
    final p = pairing;
    final env = _env;
    if (p == null || env == null || mode != LinkMode.wifi || _host == null) return null;
    final ts = Envelope.now.toString();
    final sig = env.sign('stream:$ts');
    try {
      return IOWebSocketChannel.connect(Uri.parse('ws://$_host:${p.port}/stream?ts=$ts&sig=$sig'),
          pingInterval: const Duration(seconds: 10), connectTimeout: const Duration(seconds: 6));
    } catch (_) {
      return null;
    }
  }

  /// Dirección firmada para oír el sonido del PC (solo por Wi-Fi).
  String? audioUrl() {
    final p = pairing;
    final env = _env;
    if (p == null || env == null || mode != LinkMode.wifi || _host == null) return null;
    final ts = Envelope.now.toString();
    return 'ws://$_host:${p.port}/audio?ts=$ts&sig=${env.sign('audio:$ts')}';
  }

  /// Captura del PC en buena calidad para guardarla en el móvil.
  Future<Uint8List> capture({int screen = 0}) async {
    final p = pairing;
    final env = _env;
    if (p == null || env == null) throw LinkError('Primero empareja el móvil con el PC.');
    if (mode == LinkMode.wifi && _host != null) {
      final ts = Envelope.now.toString();
      const w = '2560', q = '90';
      final sig = env.sign('shot:$ts:$w:$q:$screen');
      final r = await _http.get(Uri.parse('http://$_host:${p.port}/shot?ts=$ts&w=$w&q=$q&s=$screen&sig=$sig')).timeout(const Duration(seconds: 15));
      if (r.statusCode == 409) throw LinkError(utf8.decode(r.bodyBytes));
      if (r.statusCode != 200) throw LinkError('No se pudo hacer la captura (${r.statusCode}).');
      return r.bodyBytes;
    }
    // Por Internet, algo más ligera para que llegue rápido.
    final r = await call('screen.shot', {'w': 1920, 'q': 82, 'screen': screen, 'mb': 125000}, const Duration(seconds: 25)) as Map;
    return base64Decode(r['img'] as String);
  }

  /// Baja un archivo del PC a un archivo temporal del móvil. Devuelve su ruta.
  Future<String> downloadFile(String pcPath, String name, int size, String tempDir, void Function(double) progress) async {
    final p = pairing!;
    final env = _env!;
    final out = File('$tempDir/$name');
    if (mode == LinkMode.wifi && _host != null) {
      final ts = Envelope.now.toString();
      final b64 = base64Url.encode(utf8.encode(pcPath)).replaceAll('=', '');
      final sig = env.sign('dl:$ts:$b64');
      final req = http.Request('GET', Uri.parse('http://$_host:${p.port}/download?ts=$ts&p=$b64&sig=$sig'));
      final res = await _http.send(req).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) throw LinkError('El PC no ha dejado bajar el archivo (${res.statusCode}).');
      final total = res.contentLength ?? size;
      final sink = out.openWrite();
      var got = 0;
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) progress(got / total);
      }
      await sink.close();
      return out.path;
    }
    if (size > 10 * 1024 * 1024) throw LinkError('Fuera de casa el límite es 10 MB. En el Wi-Fi de casa no hay límite.');
    final sink = out.openWrite();
    var offset = 0;
    try {
      while (true) {
        final r = await call('files.read', {'path': pcPath, 'offset': offset}, const Duration(seconds: 25)) as Map;
        final data = base64Decode(r['data'] as String);
        sink.add(data);
        offset = (r['next'] as num).toInt();
        final total = (r['size'] as num).toInt();
        progress(total == 0 ? 1 : offset / total);
        if (data.isEmpty || offset >= total) break;
      }
    } finally {
      await sink.close();
    }
    return out.path;
  }

  /// Manda el «paquete mágico» para encender el PC (Wake-on-LAN) por la red en la que esté el móvil.
  Future<int> wake() async {
    final mac = pairing?.mac ?? '';
    final bytes = mac.split(RegExp('[:-]')).where((e) => e.isNotEmpty).map((e) => int.parse(e, radix: 16)).toList();
    if (bytes.length != 6) throw LinkError('Todavía no sé la dirección de red del PC. Conéctate una vez en casa con el PC encendido.');
    final packet = <int>[...List.filled(6, 0xFF)];
    for (var i = 0; i < 16; i++) {
      packet.addAll(bytes);
    }
    final targets = <String>{'255.255.255.255', if (pairing!.bcast.isNotEmpty) pairing!.bcast, ...pairing!.hosts};
    final sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    sock.broadcastEnabled = true;
    var sent = 0;
    for (var round = 0; round < 3; round++) {
      for (final t in targets) {
        for (final port in [9, 7]) {
          try {
            sent += sock.send(packet, InternetAddress(t), port) > 0 ? 1 : 0;
          } catch (_) {}
        }
      }
      await Future.delayed(const Duration(milliseconds: 150));
    }
    sock.close();
    return sent;
  }

  /// Fuera de casa: pide al «móvil despertador» que enciende el PC desde dentro de casa.
  Future<String?> wakeViaRelay() async {
    final r = _remote;
    if (r == null || !r.joined) return null;
    try {
      final res = await call('wake', {}, const Duration(seconds: 10));
      return res?.toString();
    } on LinkError {
      return null;
    }
  }
}
