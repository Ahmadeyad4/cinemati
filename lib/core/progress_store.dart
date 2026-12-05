import 'package:hive_flutter/hive_flutter.dart';

/// عنصر "متابعة المشاهدة"
class WatchEntry {
  final String videoId; // tt123 أو tt123:1:2
  final String title;
  final String type;
  final String url;
  final String? poster;
  final int posMs;
  final int durMs;
  final int updated;
  final int? fileIdx; // تورنت: رقم الملف داخل التورنت (url = magnet)
  const WatchEntry({
    required this.videoId,
    required this.title,
    required this.type,
    required this.url,
    required this.posMs,
    required this.durMs,
    required this.updated,
    this.poster,
    this.fileIdx,
  });

  bool get isTorrent => url.startsWith('magnet:');

  double get fraction => durMs <= 0 ? 0 : (posMs / durMs).clamp(0.0, 1.0);

  factory WatchEntry.fromMap(Map m) => WatchEntry(
        videoId: m['videoId'] as String,
        title: m['title'] as String? ?? '',
        type: m['type'] as String? ?? 'movie',
        url: m['url'] as String? ?? '',
        poster: m['poster'] as String?,
        posMs: (m['posMs'] as num?)?.toInt() ?? 0,
        durMs: (m['durMs'] as num?)?.toInt() ?? 0,
        updated: (m['updated'] as num?)?.toInt() ?? 0,
        fileIdx: (m['fileIdx'] as num?)?.toInt(),
      );
}

/// آخر موضع مشاهدة (بالميلي ثانية) لكل فيديو. المفتاح = videoId (tt123 أو tt123:1:2)
/// + قائمة "متابعة المشاهدة" (عنصر واحد لكل فيلم/مسلسل، آخر حلقة وصلت لها)
class ProgressStore {
  static late Box _box;
  static late Box _watching;

  static Box get watchingBox => _watching;

  static Future<void> init() async {
    _box = await Hive.openBox('progress');
    _watching = await Hive.openBox('watching');
  }

  static int? read(String id) => _box.get(id) as int?;
  static Future<void> save(String id, int ms) => _box.put(id, ms);

  /// خلّص المشاهدة: نحذف الموضع، ونشيله من المتابعة إذا هو نفس الحلقة
  static Future<void> clear(String id) async {
    await _box.delete(id);
    final key = _baseId(id);
    final cur = _watching.get(key);
    if (cur is Map && cur['videoId'] == id) await _watching.delete(key);
  }

  static String _baseId(String videoId) => videoId.split(':').first;

  static Future<void> saveWatching({
    required String videoId,
    required String title,
    required String type,
    required String url,
    String? poster,
    required int posMs,
    required int durMs,
    int? fileIdx,
  }) =>
      _watching.put(_baseId(videoId), {
        'videoId': videoId,
        'title': title,
        'type': type,
        'url': url,
        'poster': poster,
        'posMs': posMs,
        'durMs': durMs,
        'fileIdx': fileIdx,
        'updated': DateTime.now().millisecondsSinceEpoch,
      });

  static Future<void> removeWatching(String videoId) async {
    await _watching.delete(_baseId(videoId));
    await _box.delete(videoId);
  }

  /// الأحدث أول
  static List<WatchEntry> watching() {
    final list = <WatchEntry>[];
    for (final v in _watching.values) {
      if (v is Map && v['videoId'] != null) list.add(WatchEntry.fromMap(v));
    }
    list.sort((a, b) => b.updated.compareTo(a.updated));
    return list.take(20).toList();
  }
}
