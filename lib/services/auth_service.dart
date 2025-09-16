// lib/services/auth_service.dart
import 'dart:convert';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;

class AuthService {
  AuthService._();
  static final I = AuthService._();

  // 统一用 'auth'，与 main.dart 打开的 box 保持一致
  static const _boxName = 'auth';

  Future<Box> _box() async {
    if (!Hive.isBoxOpen(_boxName)) {
      await Hive.openBox(_boxName);
    }
    return Hive.box(_boxName);
  }

  // 账号键：<server>|<username>
  String _acctKey(String server, String username) => '$server|$username';

  /// 设置“当前选中”的服务器与用户名（UI 默认值）
  Future<void> setCurrent({required String server, required String username}) async {
    final b = await _box();
    await b.put('server', server);
    await b.put('username', username);
  }

  Future<String?> getServerUrl() async => (await _box()).get('server') as String?;
  Future<void> setServerUrl(String v) async => (await _box()).put('server', v);

  Future<String?> getUsername() async => (await _box()).get('username') as String?;
  Future<void> setUsername(String v) async => (await _box()).put('username', v);

  /// 从“当前账号”读取密码；若无则读取旧字段 'password' 兼容
  Future<String?> getPassword() async {
    final b = await _box();
    final server = b.get('server') as String?;
    final user = b.get('username') as String?;
    if (server != null && user != null) {
      final accounts = (b.get('accounts') as Map?)?.cast<String, dynamic>() ?? {};
      final m = (accounts[_acctKey(server, user)] as Map?)?.cast<String, dynamic>();
      if (m != null && (m['password'] as String?)?.isNotEmpty == true) {
        return m['password'] as String;
      }
    }
    return b.get('password') as String?; // 兼容旧版本
  }

  /// 设置“当前账号”的密码，并同步到兼容字段
  Future<void> setPassword(String v) async {
    final b = await _box();
    await b.put('password', v); // 兼容旧版本
    final server = b.get('server') as String?;
    final user = b.get('username') as String?;
    if (server != null && user != null) {
      final key = _acctKey(server, user);
      final accounts = (b.get('accounts') as Map?)?.cast<String, dynamic>() ?? {};
      final m = (accounts[key] as Map?)?.cast<String, dynamic>() ?? {};
      m['server'] = server;
      m['username'] = user;
      m['password'] = v;
      accounts[key] = m;
      await b.put('accounts', accounts);
    }
  }

  /// 从“当前账号”读取 token；若无则读取旧字段 'token' 兼容
  Future<String?> getToken() async {
    final b = await _box();
    final server = b.get('server') as String?;
    final user = b.get('username') as String?;
    if (server != null && user != null) {
      final accounts = (b.get('accounts') as Map?)?.cast<String, dynamic>() ?? {};
      final m = (accounts[_acctKey(server, user)] as Map?)?.cast<String, dynamic>();
      if (m != null && (m['token'] as String?)?.isNotEmpty == true) {
        return m['token'] as String;
      }
    }
    return b.get('token') as String?; // 兼容旧版本
  }

  /// 设置“当前账号”的 token，并同步到兼容字段
  Future<void> setToken(String v) async {
    final b = await _box();
    await b.put('token', v); // 兼容旧版本
    final server = b.get('server') as String?;
    final user = b.get('username') as String?;
    if (server != null && user != null) {
      final key = _acctKey(server, user);
      final accounts = (b.get('accounts') as Map?)?.cast<String, dynamic>() ?? {};
      final m = (accounts[key] as Map?)?.cast<String, dynamic>() ?? {};
      m['server'] = server;
      m['username'] = user;
      m['token'] = v;
      accounts[key] = m;
      await b.put('accounts', accounts);
    }
  }

  Future<void> clearToken() async {
    final b = await _box();
    await b.delete('token'); // 兼容旧版本
    final server = b.get('server') as String?;
    final user = b.get('username') as String?;
    if (server != null && user != null) {
      final key = _acctKey(server, user);
      final accounts = (b.get('accounts') as Map?)?.cast<String, dynamic>() ?? {};
      final m = (accounts[key] as Map?)?.cast<String, dynamic>() ?? {};
      m.remove('token');
      accounts[key] = m;
      await b.put('accounts', accounts);
    }
  }

  /// 返回历史保存的账号列表（便于做下拉选择）
  Future<List<Map<String, String>>> listAccounts() async {
    final b = await _box();
    final accounts = (b.get('accounts') as Map?)?.cast<String, dynamic>() ?? {};
    return accounts.values
        .whereType<Map>()
        .map((e) => {
      'server': (e['server'] ?? '') as String,
      'username': (e['username'] ?? '') as String,
    })
        .toList();
  }

  /// 登录并保存 token、密码，同时把该账号设为“当前选中”
  Future<String> loginAndStoreToken({
    required String serverBase, // e.g. http://10.0.2.2:8000
    required String username,
    required String password,
  }) async {
    final url = Uri.parse('$serverBase/login');
    final r = await http.post(
      url,
      headers: {'content-type': 'application/json'},
      body: jsonEncode({'username': username, 'password': password}),
    );
    if (r.statusCode != 200) {
      throw Exception('登录失败(${r.statusCode}): ${r.body}');
    }
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final token = (j['access_token'] ?? '') as String;
    if (token.isEmpty) {
      throw Exception('登录返回无 access_token');
    }

    // 保存当前选择
    await setCurrent(server: serverBase, username: username);
    // 保存密码与 token 到该账号
    await setPassword(password);
    await setToken(token);
    return token;
  }
}
