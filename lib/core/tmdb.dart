import 'dart:convert';
import 'package:http/http.dart' as http;
import 'models.dart';

/// معلومات إضافية لصفحة التفاصيل (تقييم، تصنيفات، مدة)
class TmdbExtra {
  final double? rating;
  final List<String> genres;
  final int? runtime; // دقائق
  const TmdbExtra({this.rating, this.genres = const [], this.runtime});
}

/// المفتاح يتمرر وقت البناء: --dart-define=TMDB_KEY=xxxx
class Tmdb {
  static const _key = String.fromEnvironment('TMDB_KEY');
  static const _base = 'https://api.themoviedb.org/3';
  static const _img = 'https://image.tmdb.org/t/p/w500';
  static const _imgBig = 'https://image.tmdb.org/t/p/w1280';

  static Future<Map<String, dynamic>> _get(String path, [Map<String, String> q = const {}]) async {
    if (_key.isEmpty) throw Exception('TMDB_KEY غير موجود');
    final uri = Uri.parse('$_base$path').replace(queryParameters: {
      'api_key': _key,
      'language': 'ar',
      ...q,
    });
    final r = await http.get(uri).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw Exception('TMDB ${r.statusCode}');
    return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
  }

  /// نتجاهل التقييم لو أصوات قليلة (يطلع 10.0 وهمي لأفلام جديدة)
  static double? _rating(Map<String, dynamic> j) {
    final avg = (j['vote_average'] as num?)?.toDouble();
    final votes = (j['vote_count'] as num?)?.toInt() ?? 0;
    return (avg != null && avg > 0 && votes >= 5) ? avg : null;
  }

  static MetaItem _fromJson(Map<String, dynamic> j, String tmdbType) {
    final date = (j['release_date'] ?? j['first_air_date'] ?? '').toString();
    return MetaItem(
      id: j['id'].toString(),
      type: tmdbType == 'tv' ? 'series' : 'movie',
      isTmdb: true,
      name: (j['title'] ?? j['name'] ?? '').toString(),
      poster: j['poster_path'] != null ? '$_img${j['poster_path']}' : null,
      background: j['backdrop_path'] != null ? '$_imgBig${j['backdrop_path']}' : null,
      description: j['overview']?.toString(),
      year: date.length >= 4 ? date.substring(0, 4) : null,
      rating: _rating(j),
    );
  }

  /// type: 'movie' أو 'tv'
  static Future<List<MetaItem>> trending(String type) async {
    final j = await _get('/trending/$type/week');
    return [for (final x in (j['results'] as List)) _fromJson(x as Map<String, dynamic>, type)];
  }

  /// بحث بالأفلام والمسلسلات معاً (عربي أو إنكليزي)، مرتب حسب الشهرة
  static Future<List<MetaItem>> search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final res = await Future.wait([
      _get('/search/movie', {'query': q, 'include_adult': 'false'}),
      _get('/search/tv', {'query': q, 'include_adult': 'false'}),
    ]);
    final scored = <MapEntry<double, MetaItem>>[];
    for (var i = 0; i < 2; i++) {
      final type = i == 0 ? 'movie' : 'tv';
      for (final x in (res[i]['results'] as List)) {
        final m = x as Map<String, dynamic>;
        scored.add(MapEntry((m['popularity'] as num?)?.toDouble() ?? 0, _fromJson(m, type)));
      }
    }
    scored.sort((a, b) => b.key.compareTo(a.key));
    return [for (final e in scored) e.value];
  }

  /// عنصر كامل من معرّف TMDB (يستخدم بمزامنة Trakt). type: movie | series
  static Future<MetaItem> byId(String tmdbId, String type) async {
    final t = type == 'series' ? 'tv' : 'movie';
    return _fromJson(await _get('/$t/$tmdbId'), t);
  }

  static Future<List<MetaItem>> popular(String type) async {
    final j = await _get('/$type/popular');
    return [for (final x in (j['results'] as List)) _fromJson(x as Map<String, dynamic>, type)];
  }

  /// إضافات ستريميو تشتغل بمعرّف IMDb (tt...) مو معرّف TMDB، فنحتاج هذا قبل طلب المصادر
  static Future<String?> imdbId(MetaItem m) async {
    final t = m.type == 'series' ? 'tv' : 'movie';
    final j = await _get('/$t/${m.id}/external_ids');
    return j['imdb_id'] as String?;
  }

  /// من معرّف IMDb (يجي من كتالوجات الإضافات) إلى معرّف TMDB
  static Future<String?> findByImdb(String imdb, String type) async {
    final j = await _get('/find/$imdb', {'external_source': 'imdb_id'});
    final list = (j[type == 'series' ? 'tv_results' : 'movie_results'] as List?) ?? const [];
    return list.isEmpty ? null : (list.first as Map)['id'].toString();
  }

  /// تقييم وتصنيفات ومدة. يرجع null عند أي فشل (المعلومات اختيارية).
  static Future<TmdbExtra?> extra(String tmdbId, String type) async {
    try {
      final t = type == 'series' ? 'tv' : 'movie';
      final j = await _get('/$t/$tmdbId');
      final votes = (j['vote_count'] as num?)?.toInt() ?? 0;
      final avg = (j['vote_average'] as num?)?.toDouble();
      final epRt = j['episode_run_time'];
      final rt = j['runtime'] ?? ((epRt is List && epRt.isNotEmpty) ? epRt.first : null);
      return TmdbExtra(
        rating: (avg != null && avg > 0 && votes > 0) ? avg : null,
        genres: [
          for (final g in (j['genres'] as List? ?? const []))
            if (g is Map && g['name'] != null) g['name'].toString()
        ],
        runtime: rt is num && rt > 0 ? rt.toInt() : null,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<List<SeasonInfo>> seasons(String tmdbId) async {
    final j = await _get('/tv/$tmdbId');
    return [
      for (final s in (j['seasons'] as List? ?? const []))
        if ((s['season_number'] as int) > 0)
          SeasonInfo(
            number: s['season_number'] as int,
            name: (s['name'] ?? '').toString(),
            episodeCount: (s['episode_count'] ?? 0) as int,
          )
    ];
  }

  static Future<List<Episode>> episodes(String tmdbId, int season) async {
    final j = await _get('/tv/$tmdbId/season/$season');
    return [
      for (final e in (j['episodes'] as List? ?? const []))
        Episode(
          season: season,
          number: e['episode_number'] as int,
          name: (e['name'] ?? '').toString(),
          overview: e['overview']?.toString(),
          still: e['still_path'] != null ? 'https://image.tmdb.org/t/p/w300${e['still_path']}' : null,
        )
    ];
  }
}
