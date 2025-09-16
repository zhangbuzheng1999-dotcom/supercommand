// lib/pages/settings_page.dart
import 'package:flutter/material.dart';
import '../services/auth_service.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _formKey = GlobalKey<FormState>();
  final _serverCtrl = TextEditingController(text: 'http://10.0.2.2:8000'); // 默认是 Android 模拟器
  final _userCtrl = TextEditingController(text: 'testuser');
  final _pwdCtrl = TextEditingController();

  bool _busy = false;

  @override
  void initState() {
    super.initState();
    () async {
      // 读取当前选择并自动回填（包含密码）
      final s = await AuthService.I.getServerUrl();
      final u = await AuthService.I.getUsername();
      final p = await AuthService.I.getPassword();
      if (s != null && s.isNotEmpty) _serverCtrl.text = s;
      if (u != null && u.isNotEmpty) _userCtrl.text = u;
      if (p != null && p.isNotEmpty) _pwdCtrl.text = p;
      if (mounted) setState(() {});
    }();
  }

  @override
  void dispose() {
    _serverCtrl.dispose();
    _userCtrl.dispose();
    _pwdCtrl.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      // 先把当前选择保存，方便后续读取
      await AuthService.I.setCurrent(
        server: _serverCtrl.text.trim(),
        username: _userCtrl.text.trim(),
      );

      final token = await AuthService.I.loginAndStoreToken(
        serverBase: _serverCtrl.text.trim(),
        username: _userCtrl.text.trim(),
        password: _pwdCtrl.text,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('登录成功，token: ${token.substring(0, 8)}...')),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('登录失败：$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置 / 连接服务器')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            children: [
              TextFormField(
                controller: _serverCtrl,
                decoration: const InputDecoration(
                  labelText: '服务器地址（HTTP/HTTPS）',
                  hintText: '例如：http://10.0.2.2:8000',
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                (v == null || v.trim().isEmpty) ? '请输入服务器地址' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _userCtrl,
                decoration: const InputDecoration(
                  labelText: '用户名',
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                (v == null || v.trim().isEmpty) ? '请输入用户名' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _pwdCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: '密码（将保存在本地）',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => (v == null || v.isEmpty) ? '请输入密码' : null,
                onChanged: (v) {
                  // 即输即存，避免下次还要输
                  AuthService.I.setPassword(v);
                },
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _login,
                  icon: const Icon(Icons.login),
                  label: Text(_busy ? '连接中…' : '登录并保存'),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                '提示：Android 模拟器连接本机服务请用 10.0.2.2，而不是 localhost。',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
