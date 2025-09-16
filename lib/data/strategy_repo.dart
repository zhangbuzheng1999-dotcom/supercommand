// lib/data/strategy_repo.dart
import 'package:flutter/foundation.dart'; // ValueListenable
import 'package:hive_flutter/hive_flutter.dart';
import '../models/strategy.dart';

class StrategyRepo {
  StrategyRepo._();
  static final StrategyRepo I = StrategyRepo._();

  static const String _boxName = 'strategies';
  Box get _box => Hive.box(_boxName);

  ValueListenable<Box> listenable() => _box.listenable();

  Strategy? getById(String id) {
    final m = _box.get(id) as Map?;
    if (m == null) return null;
    return Strategy.fromMap(id, Map<String, dynamic>.from(m));
  }

  Future<String> create({required String title, required String engineId}) async {
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final now = DateTime.now().toIso8601String();
    await _box.put(id, {
      'title': title,
      'engineId': engineId,
      'createdAt': now,
      'updatedAt': now,
    });
    return id;
  }

  Future<void> upsert(Strategy s) async {
    final now = DateTime.now().toIso8601String();
    final map = s.toMap()..['updatedAt'] = now;
    await _box.put(s.id, map);
  }

  List<Strategy> listLatestFirst() {
    final keys = _box.keys.cast<String>().toList();
    keys.sort((a, b) {
      final ma = _box.get(a) as Map?;
      final mb = _box.get(b) as Map?;
      final ua = DateTime.tryParse((ma?['updatedAt'] ?? '') as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final ub = DateTime.tryParse((mb?['updatedAt'] ?? '') as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      return ub.compareTo(ua);
    });
    return [
      for (final k in keys)
        Strategy.fromMap(
            k, Map<String, dynamic>.from((_box.get(k) as Map?) ?? {})),
    ];
  }
}
