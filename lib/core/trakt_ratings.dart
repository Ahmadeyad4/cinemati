import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'trakt.dart';

/// تقييمك (1..10) للأفلام والمسلسلات على Trakt، مع كاش محلي
class TraktRatings {
  static final ValueNotifier<int> version = ValueNotifier<int>(0);
  static const _k = 'rRatings';
  static Map<String, int>? _m; // 'movie:imdb:tt1' / 'series:tmdb:12' → تقييم

  static void _ensure() {
    if (_m != null) return;
    _m = {};
    try {
      final raw = TraktStore.getRaw(_k);
      if (raw.isNotEmpty) {
        (jsonDecode(raw) as Map).forEach((k, v) => _m![k as String] = (v as num).toInt());
      }
    } catch (_) {
      _m = {};
    }
  }

  static Future<void> _save() => TraktStore.putRaw(_k, jsonEncode(_m));

  static void reset() {
    _m = null;
    version.value++;
  }

  static List<String> _keys(String type, String? imdb, String? tmdb) =>
      [if (imdb != null) '$type:imdb:$imdb', if (tmdb != null) '$type:tmdb:$tmdb'];

  static int? ratingFor({required String type, String? imdb, String? tmdb}) {
    if (!Trakt.loggedIn) return null;
    _ensure();
    for (final k in _keys(type, imdb, tmdb)) {
      final r = _m![k];
      if (r != null) return r;
    }
    return null;
  }

  /// rating = null يعني إزالة التقييم. يرمي استثناء إذا فشل الإرسال (ويرجّع الكاش مثل ما كان).
  static Future<void> set({required String type, String? imdb, String? tmdb, int? rating}) async {
    _ensure();
    Map<String, dynamic>? ids;
    if (imdb != null) {
      ids = {'imdb': imdb};
    } else if (tmdb != null && int.tryParse(tmdb) != null) {
      ids = {'tmdb': int.parse(tmdb)};
    }
    if (ids == null) throw TraktException('هذا العنوان ما له معرّف يدعمه Trakt');

    final keys = _keys(type, imdb, tmdb);
    final before = {for (final k in keys) k: _m![k]};
    for (final k in keys) {
      if (rating == null) {
        _m!.remove(k);
      } else {
        _m![k] = rating;
      }
    }
    version.value++;

    final item = {'ids': ids, if (rating != null) 'rating': rating};
    final body = {type == 'series' ? 'shows' : 'movies': [item]};
    try {
      await Trakt.post(rating == null ? '/sync/ratings/remove' : '/sync/ratings', body);
      await _save();
    } catch (e) {
      for (final b in before.entries) {
        final v = b.value;
        if (v == null) {
          _m!.remove(b.key);
        } else {
          _m![b.key] = v;
        }
      }
      version.value++;
      rethrow;
    }
  }

  /// يبدّل الكاش بتقييماتك من Trakt
  static Future<void> refresh() async {
    final out = <String, int>{};
    for (final kind in const ['movies', 'shows']) {
      final type = kind == 'shows' ? 'series' : 'movie';
      final data = await Trakt.get('/sync/ratings/$kind') as List? ?? const [];
      for (final x in data) {
        if (x is! Map) continue;
        final r = (x['rating'] as num?)?.toInt();
        final ids = ((x[kind == 'shows' ? 'show' : 'movie'] as Map?)?['ids'] as Map?) ?? const {};
        if (r == null) continue;
        if (ids['imdb'] is String) out['$type:imdb:${ids['imdb']}'] = r;
        if (ids['tmdb'] is num) out['$type:tmdb:${(ids['tmdb'] as num).toInt()}'] = r;
      }
    }
    _ensure();
    _m = out;
    await _save();
    version.value++;
  }
}
