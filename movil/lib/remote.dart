import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Cliente mínimo de Supabase Realtime (Broadcast) para hablar con el PC por Internet.
class RemoteChannel {
  RemoteChannel({required this.url, required this.key, required this.pairId, required this.onMessage, required this.onState});

  final String url;
  final String key;
  final String pairId;
  /// payload de Supabase: {f: pc|relay, e: cifrado} (o d: sin cifrar, versiones viejas).
  final void Function(Map<String, dynamic> payload) onMessage;
  final void Function(bool joined) onState;

  WebSocketChannel? _ws;
  StreamSubscription? _sub;
  Timer? _beat;
  Timer? _retry;
  int _ref = 0;
  bool joined = false;
  bool _closed = false;
  int _wait = 2;
  DateTime _lastRx = DateTime.now();

  String get _topic => 'realtime:control-$pairId';

  void connect() {
    _closed = false;
    _open();
  }

  void _open() {
    if (_closed) return;
    final base = url.replaceFirst('https://', 'wss://').replaceAll(RegExp(r'/+$'), '');
    try {
      final ws = IOWebSocketChannel.connect(
        Uri.parse('$base/realtime/v1/websocket?apikey=${Uri.encodeQueryComponent(key)}&vsn=1.0.0'),
        pingInterval: const Duration(seconds: 20),
        connectTimeout: const Duration(seconds: 12),
      );
      _lastRx = DateTime.now();
      _ws = ws;
      _sub = ws.stream.listen(_onData, onDone: _onClosed, onError: (_) => _onClosed());
      _send({
        'topic': _topic,
        'event': 'phx_join',
        'payload': {
          'config': {
            'broadcast': {'self': false, 'ack': false},
            'presence': {'key': ''},
            'private': false,
          }
        },
        'ref': '${++_ref}',
        'join_ref': '1',
      });
      _beat?.cancel();
      _beat = Timer.periodic(const Duration(seconds: 20), (_) {
        // Si Supabase lleva 65 s sin contestar, la conexión está muerta (cambio de red, cobertura…): se rehace.
        if (DateTime.now().difference(_lastRx) > const Duration(seconds: 65)) {
          _ws?.sink.close();
          _onClosed();
          return;
        }
        _send({'topic': 'phoenix', 'event': 'heartbeat', 'payload': {}, 'ref': '${++_ref}'});
      });
    } catch (_) {
      _onClosed();
    }
  }

  void _onData(dynamic data) {
    _lastRx = DateTime.now();
    try {
      final msg = jsonDecode(data as String) as Map<String, dynamic>;
      final ev = msg['event'];
      if (ev == 'phx_reply' && msg['topic'] == _topic) {
        final ok = (msg['payload'] as Map?)?['status'] == 'ok';
        if (ok && !joined) {
          joined = true;
          _wait = 2;
          onState(true);
        }
        return;
      }
      if (ev == 'phx_error' || ev == 'phx_close') {
        _ws?.sink.close();
        return;
      }
      if (ev != 'broadcast') return;
      final inner = msg['payload'] as Map<String, dynamic>;
      if (inner['event'] != 'm') return;
      final p = inner['payload'] as Map<String, dynamic>;
      if (p['f'] != 'pc' && p['f'] != 'relay') return;
      onMessage(p);
    } catch (_) {}
  }

  void _onClosed() {
    if (_ws == null && _retry?.isActive == true) return;
    _beat?.cancel();
    _sub?.cancel();
    _ws = null;
    if (joined) {
      joined = false;
      onState(false);
    }
    if (_closed) return;
    _retry?.cancel();
    _retry = Timer(Duration(seconds: _wait), _open);
    _wait = (_wait * 2).clamp(2, 30);
  }

  void _send(Map<String, dynamic> m) {
    try {
      _ws?.sink.add(jsonEncode(m));
    } catch (_) {}
  }

  /// Manda un mensaje firmado y cifrado al PC.
  bool send(String encrypted) {
    if (!joined) return false;
    _send({
      'topic': _topic,
      'event': 'broadcast',
      'payload': {
        'type': 'broadcast',
        'event': 'm',
        'payload': {'e': encrypted, 'f': 'phone'},
      },
      'ref': '${++_ref}',
    });
    return true;
  }

  void close() {
    _closed = true;
    _retry?.cancel();
    _beat?.cancel();
    _sub?.cancel();
    _ws?.sink.close();
    _ws = null;
    joined = false;
  }
}
