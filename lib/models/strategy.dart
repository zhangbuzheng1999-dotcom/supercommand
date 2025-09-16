// lib/models/strategy.dart
class Strategy {
  final String id;
  String title;
  String engineId;
  String? createdAt;
  String? updatedAt;

  Strategy({
    required this.id,
    required this.title,
    required this.engineId,
    this.createdAt,
    this.updatedAt,
  });

  factory Strategy.fromMap(String id, Map<String, dynamic> m) {
    return Strategy(
      id: id,
      title: (m['title'] as String?) ?? 'untitled',
      engineId: (m['engineId'] as String?) ?? '',
      createdAt: m['createdAt'] as String?,
      updatedAt: m['updatedAt'] as String?,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'title': title,
      'engineId': engineId,
      'createdAt': createdAt,
      'updatedAt': updatedAt,
    };
  }
}
