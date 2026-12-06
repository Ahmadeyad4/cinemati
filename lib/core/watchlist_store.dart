import 'package:hive_flutter/hive_flutter.dart';
import 'models.dart';

/// قائمة "أريد مشاهدته" (المفضلة). المفتاح = نوع + معرّف العنصر.
class WatchlistStore {
  static late Box _box;
  static Box get box => _box;

  static Future<void> init() async {
    _box = await Hive.openBox('watchlist');
  }

  static String _key(MetaItem i) => '${i.type}:${i.isTmdb ? 'tmdb' : 'id'}:${i.id}';

  static bool contains(MetaItem i) => _box.containsKey(_key(i));

  /// يضيف أو يشيل. يرجع true لو صار بالقائمة.
  static Future<bool> toggle(MetaItem i) async {
    final k = _key(i);
    if (_box.containsKey(k)) {
      await _box.delete(k);
      return false;
    }
    await _box.put(k, {
      'id': i.id,
      'type': i.type,
      'name': i.name,
      'poster': i.poster,
      'background': i.background,
      'description': i.description,
      'year': i.year,
      'rating': i.rating,
      'isTmdb': i.isTmdb,
      'added': DateTime.now().millisecondsSinceEpoch,
    });
    return true;
  }

  /// الأحدث إضافة أول
  static List<MetaItem> items() {
    final rows = <Map>[];
    for (final v in _box.values) {
      if (v is Map && v['id'] != null) rows.add(v);
    }
    rows.sort((a, b) => ((b['added'] as num?) ?? 0).compareTo((a['added'] as num?) ?? 0));
    return [
      for (final m in rows)
        MetaItem(
          id: m['id'] as String,
          type: m['type'] as String? ?? 'movie',
          name: m['name'] as String? ?? '',
          poster: m['poster'] as String?,
          background: m['background'] as String?,
          description: m['description'] as String?,
          year: m['year'] as String?,
          rating: (m['rating'] as num?)?.toDouble(),
          isTmdb: m['isTmdb'] as bool? ?? false,
        ),
    ];
  }
}
