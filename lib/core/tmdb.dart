import 'dart:convert';
import 'package:http/http.dart' as http;
import 'models.dart';
import 'tmdb_cache.dart';
import 'l10n.dart';

/// معلومات إضافية لصفحة التفاصيل (تقييم، تصنيفات، مدة)
class TmdbExtra {
  final double? rating;
  final List<String> genres;
  final List<int> genreIds; // بنفس ترتيب genres
  final int? runtime; // دقائق
  const TmdbExtra({this.rating, this.genres = const [], this.genreIds = const [], this.runtime});
}

/// نوع (أكشن، دراما..) موحّد بين الأفلام والمسلسلات.
/// TMDB يستخدم معرّفات مختلفة للأفلام والمسلسلات (مثلاً أكشن فيلم=28، أكشن مسلسل=10759)،
/// فنخزّن المعرّفين مع بعض. null = هذا النوع غير موجود بذاك القسم.
class GenreRef {
  final String name;
  final int? movieId;
  final int? tvId;
  const GenreRef({required this.name, this.movieId, this.tvId});
}

/// صفحة نتائج من تصفح نوع معين
class DiscoverPage {
  final List<MetaItem> items;
  final int totalPages;
  const DiscoverPage(this.items, this.totalPages);
}

/// المفتاح يتمرر وقت البناء: --dart-define=TMDB_KEY=xxxx
class Tmdb {
  static const _key = String.fromEnvironment('TMDB_KEY');
  static const _base = 'https://api.themoviedb.org/3';
  static const _img = 'https://image.tmdb.org/t/p/w500';
  static const _imgBig = 'https://image.tmdb.org/t/p/w1280';

  static final _inflight = <String, Future<Map<String, dynamic>>>{};

  /// مدة صلاحية الكاش حسب نوع الطلب (null = بدون كاش، مثل البحث)
  static Duration? _ttl(String path) {
    if (path.startsWith('/search')) return null;
    if (path.startsWith('/trending') || path.endsWith('/popular')) return const Duration(minutes: 30);
    if (path.startsWith('/find')) return const Duration(days: 30);
    if (path.startsWith('/discover')) return const Duration(hours: 1);
    if (path.startsWith('/genre')) return const Duration(days: 30);
    if (path.contains('/season/')) return const Duration(hours: 6);
    return const Duration(hours: 24);
  }

  /// طلب TMDB مع: كاش على القرص، دمج الطلبات المتطابقة الجارية، ونسخة قديمة عند انقطاع الشبكة.
  static Future<Map<String, dynamic>> _get(String path, [Map<String, String> q = const {}]) {
    if (_key.isEmpty) return Future.error(Exception('TMDB_KEY غير موجود'));
    final params = {'language': L10n.tmdbLang, ...q};
    final sorted = params.keys.toList()..sort();
    final cacheKey = '$path?${[for (final k in sorted) '$k=${params[k]}'].join('&')}';
    final ttl = _ttl(path);

    if (ttl != null) {
      final hit = TmdbCache.get(cacheKey, ttl);
      if (hit != null) return Future.value(hit);
    }
    // نفس الطلب جاري الآن؟ ننتظر نتيجته بدل ما نكرره
    final running = _inflight[cacheKey];
    if (running != null) return running;

    final fut = _fetch(path, params, cacheKey, ttl);
    _inflight[cacheKey] = fut;
    fut.whenComplete(() => _inflight.remove(cacheKey)).ignore();
    return fut;
  }

  static Future<Map<String, dynamic>> _fetch(
      String path, Map<String, String> params, String cacheKey, Duration? ttl) async {
    try {
      final uri = Uri.parse('$_base$path').replace(queryParameters: {'api_key': _key, ...params});
      final r = await http.get(uri).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) throw Exception('TMDB ${r.statusCode}');
      final body = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      if (ttl != null) TmdbCache.put(cacheKey, body); // لا ننتظر الكتابة
      return body;
    } catch (e) {
      // بدون إنترنت أو الخدمة واقعة: نعرض آخر نسخة محفوظة مهما كان عمرها
      if (ttl != null) {
        final stale = TmdbCache.get(cacheKey, ttl, allowStale: true);
        if (stale != null) return stale;
      }
      rethrow;
    }
  }

  /// تفاصيل عنوان كاملة بطلب واحد: التفاصيل + المعرّفات الخارجية + الطاقم + المقترحات.
  /// كل الدوال (extra, cast, imdbId, seasons, collectionOf, similar) تقرأ من هذا الطلب نفسه،
  /// فيروح طلب واحد فقط للشبكة ثم الباقي من الكاش.
  static Future<Map<String, dynamic>> _detail(String tmdbId, String type) {
    final isTv = type == 'series' || type == 'tv';
    return _get(isTv ? '/tv/$tmdbId' : '/movie/$tmdbId', {
      'append_to_response':
          isTv ? 'external_ids,aggregate_credits,recommendations,similar' : 'external_ids,credits,recommendations,similar',
    });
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
      lang: L10n.tmdbLang,
    );
  }

  // ───── ترجمة العنوان والوصف للغة التطبيق الحالية ─────
  // العناصر المخزّنة (المفضلة، المتابعة، Trakt) والجاية من الإضافات تحتفظ بلغتها القديمة،
  // فنجيب اسمها ووصفها من TMDB باللغة الحالية (مع كاش بالذاكرة وعلى القرص).
  static final _locMemo = <String, MetaItem>{};

  static String _locKey(MetaItem m) => '${L10n.tmdbLang}|${m.type}|${m.id}';

  /// هل هذا العنصر يحتاج ترجمة للغة الحالية؟
  static bool needsLocalize(MetaItem m) => m.lang != L10n.tmdbLang && !_locMemo.containsKey(_locKey(m));

  /// النسخة المترجمة لو جاهزة بالذاكرة، وإلا العنصر نفسه
  static MetaItem localizedNow(MetaItem m) => m.lang == L10n.tmdbLang ? m : (_locMemo[_locKey(m)] ?? m);

  /// يرجع العنصر باسمه ووصفه بلغة التطبيق الحالية. عند أي فشل يرجع العنصر كما هو.
  static Future<MetaItem> localize(MetaItem m) async {
    if (m.lang == L10n.tmdbLang) return m;
    final key = _locKey(m);
    final memo = _locMemo[key];
    if (memo != null) return memo;
    final lang = L10n.tmdbLang;
    try {
      final isTv = m.type == 'series';
      String? tmdbId;
      if (m.isTmdb) {
        tmdbId = m.id;
      } else if (m.id.startsWith('tt')) {
        tmdbId = await findByImdb(m.id, m.type);
      }
      if (tmdbId == null) return m;
      final j = await _detail(tmdbId, isTv ? 'tv' : 'movie');
      final name = (j['title'] ?? j['name'] ?? '').toString();
      final overview = j['overview']?.toString();
      final out = m.withText(
        name: name.isNotEmpty ? name : m.name,
        // لو TMDB ما عنده وصف بهذي اللغة نخلي القديم بدل ما نترك الخانة فاضية
        description: (overview != null && overview.isNotEmpty) ? overview : m.description,
        lang: lang,
      );
      if (_locMemo.length > 800) _locMemo.clear();
      if (lang == L10n.tmdbLang) _locMemo[key] = out;
      return out;
    } catch (_) {
      return m;
    }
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
    return _fromJson(await _detail(tmdbId, t), t);
  }

  static Future<List<MetaItem>> popular(String type) async {
    final j = await _get('/$type/popular');
    return [for (final x in (j['results'] as List)) _fromJson(x as Map<String, dynamic>, type)];
  }

  /// إضافات ستريميو تشتغل بمعرّف IMDb (tt...) مو معرّف TMDB، فنحتاج هذا قبل طلب المصادر
  static Future<String?> imdbId(MetaItem m) async {
    final j = await _detail(m.id, m.type);
    final ext = j['external_ids'];
    final id = (ext is Map ? ext['imdb_id'] : null) ?? j['imdb_id'];
    return (id is String && id.isNotEmpty) ? id : null;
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
      final j = await _detail(tmdbId, type);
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
        genreIds: [
          for (final g in (j['genres'] as List? ?? const []))
            if (g is Map && g['name'] != null && g['id'] is num) (g['id'] as num).toInt()
        ],
        runtime: rt is num && rt > 0 ? rt.toInt() : null,
      );
    } catch (_) {
      return null;
    }
  }

  // ---------- تصفح حسب النوع ----------

  /// معرّف نوع الفيلم → معرّف نوعه المقابل بالمسلسلات (null = ما له مقابل)
  static const _movieToTv = <int, int?>{
    28: 10759, // أكشن
    12: 10759, // مغامرة
    16: 16,
    35: 35,
    80: 80,
    99: 99,
    18: 18,
    10751: 10751,
    14: 10765, // فانتازيا
    878: 10765, // خيال علمي
    9648: 9648,
    37: 37,
    10752: 10768, // حرب
    36: null,
    27: null,
    10402: null,
    10749: null,
    53: null,
    10770: null,
  };

  /// أنواع تخص المسلسلات فقط (أطفال، واقع، دراما يومية)
  static const _tvOnly = [10762, 10764, 10766];

  static List<GenreRef>? _genresMemo;

  /// قائمة الأنواع الموحدة. الأسماء من TMDB فتجي بلغة التطبيق.
  static Future<List<GenreRef>> genres() async {
    if (_genresMemo != null) return _genresMemo!;
    final res = await Future.wait([_get('/genre/movie/list'), _get('/genre/tv/list')]);
    Map<int, String> names(Map<String, dynamic> j) => {
          for (final g in (j['genres'] as List? ?? const []))
            if (g is Map && g['id'] is num) (g['id'] as num).toInt(): (g['name'] ?? '').toString()
        };
    final movie = names(res[0]);
    final tv = names(res[1]);
    final out = <GenreRef>[
      for (final e in movie.entries)
        GenreRef(name: e.value, movieId: e.key, tvId: _movieToTv.containsKey(e.key) ? _movieToTv[e.key] : null),
      for (final id in _tvOnly)
        if (tv.containsKey(id)) GenreRef(name: tv[id]!, tvId: id),
    ];
    return _genresMemo = out;
  }

  /// تصفح أفلام أو مسلسلات نوع معين، الأشهر أولاً. type: movie | tv
  static Future<DiscoverPage> byGenre(String type, int genreId, {int page = 1}) async {
    final j = await _get('/discover/$type', {
      'with_genres': '$genreId',
      'sort_by': 'popularity.desc',
      'include_adult': 'false',
      'vote_count.gte': '20', // نستبعد الأعمال المجهولة تماماً
      'page': '$page',
    });
    final items = [
      for (final x in (j['results'] as List? ?? const []))
        if (x is Map<String, dynamic> && x['poster_path'] != null) _fromJson(x, type)
    ];
    final total = (j['total_pages'] as num?)?.toInt() ?? 1;
    return DiscoverPage(items, total > 500 ? 500 : total); // TMDB يسمح بـ 500 صفحة كحد أقصى
  }

  // ---------- الأجزاء المرتبطة والممثلين ----------

  static const _imgFace = 'https://image.tmdb.org/t/p/w185';

  /// أجزاء الفيلم (السلسلة التي ينتمي لها). null لو الفيلم مو ضمن سلسلة.
  static Future<MovieCollection?> collectionOf(String tmdbId) async {
    try {
      final j = await _detail(tmdbId, 'movie');
      final c = j['belongs_to_collection'];
      if (c is! Map) return null;
      final cj = await _get('/collection/${c['id']}');
      final raw = [for (final x in (cj['parts'] as List? ?? const [])) x as Map<String, dynamic>];
      // الأقدم أولاً، والبدون تاريخ بالآخر
      raw.sort((a, b) {
        final da = (a['release_date'] ?? '').toString();
        final db = (b['release_date'] ?? '').toString();
        if (da.isEmpty && db.isEmpty) return 0;
        if (da.isEmpty) return 1;
        if (db.isEmpty) return -1;
        return da.compareTo(db);
      });
      final parts = [for (final x in raw) _fromJson(x, 'movie')];
      if (parts.isEmpty) return null;
      return MovieCollection(name: (cj['name'] ?? c['name'] ?? '').toString(), parts: parts);
    } catch (_) {
      return null;
    }
  }

  /// طاقم التمثيل (أول 20). للمسلسلات نستخدم aggregate_credits ليشمل كل المواسم.
  static Future<List<CastMember>> cast(String tmdbId, String type) async {
    try {
      final isTv = type == 'series';
      final d = await _detail(tmdbId, type);
      final j = (d[isTv ? 'aggregate_credits' : 'credits'] as Map?) ?? const {};
      final out = <CastMember>[];
      for (final x in (j['cast'] as List? ?? const [])) {
        final m = x as Map<String, dynamic>;
        String? ch = m['character']?.toString();
        if ((ch == null || ch.isEmpty) && m['roles'] is List && (m['roles'] as List).isNotEmpty) {
          ch = ((m['roles'] as List).first as Map)['character']?.toString();
        }
        out.add(CastMember(
          id: m['id'].toString(),
          name: (m['name'] ?? '').toString(),
          character: (ch == null || ch.isEmpty) ? null : ch,
          profile: m['profile_path'] != null ? '$_imgFace${m['profile_path']}' : null,
        ));
        if (out.length >= 20) break;
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// معلومات الممثل. السيرة بالعربي، وإذا فاضية نرجع للإنكليزي.
  static Future<PersonInfo> person(String id) async {
    final j = await _get('/person/$id');
    var bio = (j['biography'] ?? '').toString().trim();
    if (bio.isEmpty) {
      try {
        final e = await _get('/person/$id', {'language': 'en-US'});
        bio = (e['biography'] ?? '').toString().trim();
      } catch (_) {}
    }
    final bd = (j['birthday'] ?? '').toString();
    final pl = (j['place_of_birth'] ?? '').toString();
    return PersonInfo(
      id: id,
      name: (j['name'] ?? '').toString(),
      profile: j['profile_path'] != null ? 'https://image.tmdb.org/t/p/w500${j['profile_path']}' : null,
      biography: bio.isEmpty ? null : bio,
      birthday: bd.isEmpty ? null : bd,
      place: pl.isEmpty ? null : pl,
    );
  }

  /// كل أفلام ومسلسلات الممثل (تمثيل فقط)، الأشهر أولاً.
  /// نستبعد البرامج الحوارية والإخبارية (ظهور بصفة ضيف).
  static Future<PersonCredits> personCredits(String id) async {
    final j = await _get('/person/$id/combined_credits');
    final seen = <String>{};
    final entries = <Map<String, dynamic>>[];
    for (final x in (j['cast'] as List? ?? const [])) {
      final m = x as Map<String, dynamic>;
      final mt = m['media_type'];
      if (mt != 'movie' && mt != 'tv') continue;
      final genres = (m['genre_ids'] as List?) ?? const [];
      if (genres.contains(10767) || genres.contains(10763)) continue; // talk / news
      if (!seen.add('$mt:${m['id']}')) continue;
      entries.add(m);
    }
    entries.sort((a, b) {
      final pa = (a['popularity'] as num?)?.toDouble() ?? 0;
      final pb = (b['popularity'] as num?)?.toDouble() ?? 0;
      return pb.compareTo(pa);
    });
    final movies = <MetaItem>[];
    final series = <MetaItem>[];
    for (final m in entries) {
      if (m['media_type'] == 'tv') {
        series.add(_fromJson(m, 'tv'));
      } else {
        movies.add(_fromJson(m, 'movie'));
      }
    }
    return PersonCredits(movies: movies, series: series);
  }

  /// بحث عن ممثلين بالاسم (عربي أو إنكليزي). نخزّن بالحقل character أشهر أعمالهم.
  static Future<List<CastMember>> searchPeople(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final j = await _get('/search/person', {'query': q, 'include_adult': 'false'});
    final out = <CastMember>[];
    for (final x in (j['results'] as List? ?? const [])) {
      final m = x as Map<String, dynamic>;
      // نكتفي بأهل التمثيل (نستبعد المخرجين والمصورين.. إلخ)
      if (m['known_for_department'] != 'Acting') continue;
      final known = [
        for (final k in (m['known_for'] as List? ?? const []))
          if (k is Map && (k['title'] ?? k['name']) != null) (k['title'] ?? k['name']).toString()
      ].take(2).join('، ');
      out.add(CastMember(
        id: m['id'].toString(),
        name: (m['name'] ?? '').toString(),
        character: known.isEmpty ? null : known,
        profile: m['profile_path'] != null ? '$_imgFace${m['profile_path']}' : null,
      ));
      if (out.length >= 12) break;
    }
    return out;
  }

  /// رابط الإعلان التشويقي على يوتيوب (الرسمي أولاً). null لو ما في.
  static Future<String?> trailerUrl(String tmdbId, String type) async {
    final t = type == 'series' ? 'tv' : 'movie';
    // الفيديوهات غالباً متوفرة بالإنكليزي فقط، فنطلب أكثر من لغة
    final j = await _get('/$t/$tmdbId/videos', {'language': 'en-US', 'include_video_language': 'en,ar,null'});
    final vids = [
      for (final v in (j['results'] as List? ?? const []))
        if (v is Map && v['site'] == 'YouTube' && v['key'] != null) v
    ];
    Map? pick(bool Function(Map) test) {
      for (final v in vids) {
        if (test(v)) return v;
      }
      return null;
    }

    final v = pick((v) => v['type'] == 'Trailer' && v['official'] == true) ??
        pick((v) => v['type'] == 'Trailer') ??
        pick((v) => v['type'] == 'Teaser');
    return v == null ? null : 'https://www.youtube.com/watch?v=${v['key']}';
  }

  /// أعمال مشابهة (توصيات TMDB، وإلا المشابهة) من نفس طلب التفاصيل. فقط اللي لها بوستر.
  static Future<List<MetaItem>> similar(String tmdbId, String type) async {
    try {
      final t = type == 'series' ? 'tv' : 'movie';
      final d = await _detail(tmdbId, type);
      List raw = ((d['recommendations'] as Map?)?['results'] as List?) ?? const [];
      if (raw.isEmpty) raw = ((d['similar'] as Map?)?['results'] as List?) ?? const [];
      return [
        for (final x in raw)
          if (x is Map<String, dynamic> && x['poster_path'] != null) _fromJson(x, t)
      ].take(20).toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<List<SeasonInfo>> seasons(String tmdbId) async {
    final j = await _detail(tmdbId, 'series');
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
