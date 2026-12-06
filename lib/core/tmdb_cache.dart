import 'dart:convert';
import 'package:hive_flutter/hive_flutter.dart';

/// كاش لردود TMDB على القرص (Hive). كل مدخل: وقت الحفظ + نص الرد.
/// - يسرّع فتح الصفحات المتكررة (ممثل، سلسلة، تفاصيل).
/// - لو انقطع الإنترنت نرجع آخر نسخة محفوظة حتى لو قديمة.
class TmdbCache {
  static Box? _box;
  static const _maxEntries = 300;

  /// نستدعيها بعد تهيئة Hive. لو فشلت يشتغل التطبيق بدون كاش.
  static Future<void> init() async {
    try {
      _box = await Hive.openBox('tmdbCache');
      final b = _box!;
      if (b.length > _maxEntries) {
        // حذف الأقدم (المفاتيح بترتيب الإدخال تقريباً)
        final drop = b.keys.take(b.length - _maxEntries + 50).toList();
        await b.deleteAll(drop);
      }
    } catch (_) {
      _box = null;
    }
  }

  /// يرجع الرد المحفوظ إذا عمره أقل من [ttl]، أو (لو [allowStale]) أي عمر.
  static Map<String, dynamic>? get(String key, Duration ttl, {bool allowStale = false}) {
    final b = _box;
    if (b == null) return null;
    try {
      final raw = b.get(key);
      if (raw is! String) return null;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final age = DateTime.now().millisecondsSinceEpoch - (m['t'] as int);
      if (!allowStale && age > ttl.inMilliseconds) return null;
      return (m['b'] as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  static Future<void> put(String key, Map<String, dynamic> body) async {
    final b = _box;
    if (b == null) return;
    try {
      await b.put(key, jsonEncode({'t': DateTime.now().millisecondsSinceEpoch, 'b': body}));
    } catch (_) {}
  }

  static Future<void> clear() async => _box?.clear();
}
