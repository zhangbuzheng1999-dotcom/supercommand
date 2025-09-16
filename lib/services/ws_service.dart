// lib/services/ws_service.dart
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:web_socket_channel/io.dart' show IOWebSocketChannel;

import 'auth_service.dart';

class WsEvent {
  final String type;
  final String? engine;
  final Map<String, dynamic> payload;
  WsEvent({required this.type, this.engine, required this.payload});
}

class WsService {
  WsService._();
  static final I = WsService._();

  WebSocketChannel? _ch;
  StreamSubscription? _sub;

  final ValueNotifier<bool> connectedListenable = ValueNotifier<bool>(false);
  final _ctrl = StreamController<WsEvent>.broadcast();
  Stream<WsEvent> get events => _ctrl.stream;

  bool _connecting = false;
  String? _serverBase;
  String? _accessToken;
  int _rpcId = 0;

  Future<bool> connect() async {
    if (_connecting) return connectedListenable.value;
    _connecting = true;
    try {
      _serverBase = await AuthService.I.getServerUrl();
      _accessToken = await AuthService.I.getToken();

      // token 为空时尝试用已保存的密码重新登录
      if ((_accessToken ?? '').isEmpty) {
        final u = await AuthService.I.getUsername();
        final p = await AuthService.I.getPassword();
        if ((_serverBase ?? '').isNotEmpty &&
            (u ?? '').isNotEmpty &&
            (p ?? '').isNotEmpty) {
          _accessToken = await AuthService.I.loginAndStoreToken(
            serverBase: _serverBase!,
            username: u!,
            password: p!,
          );
        }
      }
      if ((_serverBase ?? '').isEmpty || (_accessToken ?? '').isEmpty) {
        connectedListenable.value = false;
        return false;
      }

      // 关闭旧连接
      try { await _sub?.cancel(); } catch (_) {}
      try { await _ch?.sink.close(); } catch (_) {}
      _sub = null; _ch = null;

      final wsUrl = _serverBase!.replaceFirst(RegExp(r'^http'), 'ws') + '/ws';
      _ch = IOWebSocketChannel.connect(wsUrl);
      connectedListenable.value = false;

      _sub = _ch!.stream.listen(
        _onMessage,
        onError: (e, st) => connectedListenable.value = false,
        onDone: () => connectedListenable.value = false,
      );

      await _sendRpcSafe('auth.login', {'access_token': _accessToken});
      return true;
    } catch (_) {
      connectedListenable.value = false;
      try { await _sub?.cancel(); } catch (_) {}
      try { await _ch?.sink.close(); } catch (_) {}
      _sub = null; _ch = null;
      return false;
    } finally {
      _connecting = false;
    }
  }

  void _onMessage(dynamic raw) {
    try {
      final msg = jsonDecode(raw as String) as Map<String, dynamic>;

      // 登录成功
      if (msg['result'] is Map && msg['id'] != null) {
        final res = msg['result'] as Map;
        if (res['status'] == 'connected' || res['user'] != null) {
          connectedListenable.value = true;
        }
      }

      if (msg['method'] == 'meta.ping') {
        final ts = (msg['params'] ?? {})['ts'];
        _sendRpc('meta.pong', {'ts': ts}); // 用不抛错的版本即可
        return;
      }

      if (msg['method'] == 'event.emit') {
        final params = (msg['params'] ?? {}) as Map;
        final data = (params['data'] ?? {}) as Map<String, dynamic>;
        final type = (data['type'] ?? '') as String;
        final engine = (data['engine'] ?? '') as String?;
        _ctrl.add(WsEvent(type: type, engine: engine, payload: data));
      }
    } catch (_) {}
  }

  // ---- 仅内部使用：不做重连的裸发送（比如 meta.pong）----
  void _sendRpc(String method, Map<String, dynamic> params) {
    final id = ++_rpcId;
    final req = {'jsonrpc': '2.0', 'method': method, 'params': params, 'id': id};
    _ch?.sink.add(jsonEncode(req));
  }

  // ✅ 关键：安全发送。若 sink 关闭会自动重连并重发
  Future<void> _sendRpcSafe(String method, Map<String, dynamic> params) async {
    final id = ++_rpcId;
    final req = {'jsonrpc': '2.0', 'method': method, 'params': params, 'id': id};

    Future<void> _doSend() async {
      _ch!.sink.add(jsonEncode(req));
    }

    // 若还没连接则先连
    if (_ch == null) {
      final ok = await connect();
      if (!ok) throw StateError('not connected');
    }

    try {
      await _doSend();
    } catch (_) {
      // 发送失败，多半是 "Cannot add event after closing"
      // -> 清理并重连，再重发一次
      try { await _sub?.cancel(); } catch (_) {}
      try { await _ch?.sink.close(); } catch (_) {}
      _sub = null; _ch = null;
      connectedListenable.value = false;

      final ok = await connect();
      if (!ok) {
        throw StateError('reconnect failed');
      }
      await _doSend();
    }
  }

  Future<void> ensureSubscribedEngine(String engineId) async {
    await _sendRpcSafe('sub.subscribe', {'topics': ['order:$engineId']});
  }

  Future<void> requestSnapshot(String engineId) async {
    await _sendRpcSafe('engine.command', {'engine': engineId, 'cmd': 'snapshot', 'data': {}});
  }

  // 通用命令
  Future<void> sendEngineCommand({
    required String engine,
    required String cmd,
    Map<String, dynamic>? data,
  }) async {
    await _sendRpcSafe('engine.command', {
      'engine': engine,
      'cmd': cmd,
      'data': data ?? {},
    });
  }

  Future<void> queryLogs({
    required String engine,
    String? date,
    List<String>? level,
    String? include,
    String? path,
    int limit = 200,
  }) async {
    final data = <String, dynamic>{'limit': limit};
    if (date != null) data['date'] = date;
    if (level != null && level.isNotEmpty) data['level'] = level;
    if (include != null && include.isNotEmpty) data['include'] = include;
    if (path != null && path.isNotEmpty) data['path'] = path;
    await _sendRpcSafe('engine.command', {'engine': engine, 'cmd': 'log.query', 'data': data});
  }

  Future<void> close() async {
    connectedListenable.value = false;
    await _sub?.cancel();
    await _ch?.sink.close();
    _sub = null; _ch = null;
    // 注意：_ctrl 不关闭，避免 "Cannot add event after closing" 出现在事件总线上
  }
}
