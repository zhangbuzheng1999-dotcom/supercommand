// lib/main.dart
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'pages/home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();

  // 必需的 Box
  final auth = await Hive.openBox('auth');            // serverBase / username / accessToken
  final strategies = await Hive.openBox('strategies'); // 策略列表

  // （可选）从旧的 'pages' 迁移到 'strategies'
  if (await Hive.boxExists('pages')) {
    final old = await Hive.openBox('pages');
    if (strategies.isEmpty && old.isNotEmpty) {
      for (final k in old.keys) {
        final v = old.get(k);
        if (v is Map) {
          final m = Map<String, dynamic>.from(v);
          // 兼容字段名，确保有 engineId/title
          final title = (m['title'] as String?) ?? 'untitled';
          final engineId = (m['engineId'] as String?) ??
              (m['engine_name'] as String?) ?? ''; // 旧字段兜底
          final now = DateTime.now().toIso8601String();
          await strategies.put(
            k.toString(),
            {
              'title': title,
              'engineId': engineId,
              'createdAt': (m['createdAt'] as String?) ?? now,
              'updatedAt': now,
            },
          );
        }
      }
    }
    await old.close();
  }

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '策略示例',
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.blue),
      home: const HomePage(),
    );
  }
}
