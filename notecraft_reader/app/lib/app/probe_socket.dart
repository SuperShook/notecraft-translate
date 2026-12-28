// Line-delimited JSON over TCP. No third-party dependency.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

class ProbeSocket {
  ProbeSocket({this.host = '127.0.0.1', this.port = 9999, this.tag = 'app'});

  final String host;
  final int port;
  final String tag;

  Socket? _socket;
  bool _connecting = false;
  final List<String> _queue = <String>[];
  static const int _maxQueue = 5000;
  Timer? _flush;
  Timer? _retry;
  int dropped = 0;

  void start() {
    _connect();
    _flush ??= Timer.periodic(const Duration(milliseconds: 200), (_) => _drain());
  }

  Future<void> _connect() async {
    if (_socket != null || _connecting) return;
    _connecting = true;
    try {
      _socket = await Socket.connect(host, port, timeout: const Duration(seconds: 2));
      _socket!.setOption(SocketOption.tcpNoDelay, true);
      _socket!.done.then((_) => _onClosed(), onError: (_) => _onClosed());
    } catch (_) {
      _socket = null;
      _retry ??= Timer(const Duration(seconds: 2), () {
        _retry = null;
        _connect();
      });
    } finally {
      _connecting = false;
    }
  }

  void _onClosed() {
    _socket = null;
    _retry ??= Timer(const Duration(seconds: 2), () {
      _retry = null;
      _connect();
    });
  }

  void emit(String type, Map<String, Object?> fields) {
    if (_queue.length >= _maxQueue) {
      dropped++;
      return;
    }
    _queue.add(jsonEncode(<String, Object?>{
      'tag': tag,
      't_us': DateTime.now().microsecondsSinceEpoch,
      'type': type,
      ...fields,
    }));
  }

  void _drain() {
    if (_socket == null || _queue.isEmpty) return;
    final List<String> batch = List<String>.of(_queue);
    _queue.clear();
    try {
      _socket!.write(batch.join(String.fromCharCode(10)) + String.fromCharCode(10));
    } catch (_) {
      _queue.insertAll(0, batch);
      _socket = null;
    }
  }

  Future<void> close() async {
    _flush?.cancel();
    _retry?.cancel();
    _drain();
    await _socket?.close();
    _socket = null;
  }
}