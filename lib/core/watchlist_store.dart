import 'package:hive_flutter/hive_flutter.dart';
import 'models.dart';
import 'trakt.dart';

/// قائمة "أريد مشاهدته" (المفضلة). المفتاح = نوع + معرّف العنصر.
/// إذا مسجّل دخول Trakt، كل إضافة/إزالة تنرسل له بالخلفية.
class WatchlistStore {
  static late Box _box;
  static Box get box => _box;

  static Future<void> init() async {
    _box = await Hive.openBox('watchlist');
  }

  static String keyOf(MetaItem i) => '${i.type}:${i.isTmdb ? 'tmdb' : 'id'}:${i.id}';

  static bool contains(MetaItem i) => _box.containsKey(keyOf(i));

  static Map _toMap(MetaItem i, int addedMs) => {
        'id': i.id,
        'type': i.type,
        'name': i.name,
        'poster': i.poster,
        'background': i.background,
        'description': i.description,
        'year': i.year,
        'rating': i.rating,
        'isTmdb': i.isTmdb,
        'added': addedMs,
      };

  static MetaItem metaFromMap(Map m) => MetaItem(
        id: m['id'] as String,
        type: m['type'] as String? ?? 'movie',
        name: m['name'] as String? ?? '',
        poster: m['poster'] as String?,
        background: m['background'] as String?,
        description: m['description'] as String?,
        year: m['year'] as String?,
        rating: (m['rating'] as num?)?.toDouble(),
        isTmdb: m['isTmdb'] as bool? ?? false,
      );

  /// يضيف أو يشيل. يرجع true لو صار بالقائمة.
  static Future<bool> toggle(MetaItem i) async {
    final k = keyOf(i);
    if (_box.containsKey(k)) {
      await _box.delete(k);
      Trakt.pushWatchlist(i, false);
      return false;
    }
    await _box.put(k, _toMap(i, DateTime.now().millisecondsSinceEpoch));
    Trakt.pushWatchlist(i, true);
    return true;
  }

  // ── للمزامنة مع Trakt (بدون إرسال شي له) ──
  static Future<void> putRemote(MetaItem i, int addedMs) =>
      _box.put(keyOf(i), _toMap(i, addedMs > 0 ? addedMs : DateTime.now().millisecondsSinceEpoch));

  static Future<void> deleteKey(String k) => _box.delete(k);

  static Map<String, Map> rawEntries() => {
        for (final e in _box.toMap().entries)
          if (e.value is Map && (e.value as Map)['id'] != null) e.key as String: e.value as Map,
      };

  /// الأحدث إضافة أول
  static List<MetaItem> items() {
    final rows = rawEntries().values.toList();
    rows.sort((a, b) => ((b['added'] as num?) ?? 0).compareTo((a['added'] as num?) ?? 0));
    return [for (final m in rows) metaFromMap(m)];
  }
}
