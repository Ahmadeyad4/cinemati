import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'models.dart';
import 'trakt.dart';
import 'trakt_dropped.dart';
import 'trakt_progress.dart';

/// سجل المشاهدة مع Trakt:
/// • كاش محلي لما شفته (أفلام + حلقات) حتى تطلع علامة ✓ فوراً وبدون إنترنت
/// • طابور إرسال: إذا فشل الإرسال (أوفلاين) يتعاد لاحقاً
/// • تقدّم المشاهدة اللي وقّفته على جهاز ثاني (/sync/playback)
class TraktHistory {
  /// يزيد كل ما تغيّر الكاش، حتى الواجهات تعيد الرسم
  static final ValueNotifier<int> version = ValueNotifier<int>(0);

  static const _kMovies = 'hMovies';
  static const _kEps = 'hEps';
  static const _kRemote = 'hRemote';
  static const _kPending = 'hPending';

  static Set<String>? _movies; // 'tmdb:123' و 'imdb:tt123'
  static Map<String, Set<String>>? _eps; // مفتاح المسلسل → {'1:2', '1:3'}
  static Map<String, double>? _remote; // videoId → نسبة 0..1

  static bool _syncing = false;

  // تعديلاتك المحلية الأخيرة (علّمت/ألغيت علامة مشاهدة). مزامنة Trakt ما تمسحها قبل ما تعدّي هالمهلة،
  // لأن Trakt يتأخر أو يخزّن قراءته شوي فيرجّع القديم ويلغي علامتك "لوحده".
  static const _recentMs = 10 * 60 * 1000;
  static final Map<String, ({bool watched, int at})> _recent = {};

  static String _rk(String type, String key, String? tag) => type == 'series' ? 'e|$key|$tag' : 'm|$key';

  static void _recordRecent(String type, List<String> keys, Iterable<String?> tags, bool watched) {
    final at = DateTime.now().millisecondsSinceEpoch;
    for (final k in keys) {
      for (final t in tags) {
        _recent[_rk(type, k, t)] = (watched: watched, at: at);
      }
    }
  }

  static void _forgetRecent(String type, List<String> keys, Iterable<String?> tags) {
    for (final k in keys) {
      for (final t in tags) {
        _recent.remove(_rk(type, k, t));
      }
    }
  }

  /// كم عنصر قبلها Trakt من طلب الإضافة (null = الرد ما فيه هالمعلومة)
  static int? _added(dynamic res, bool episodes) {
    if (res is! Map) return null;
    final a = res['added'];
    if (a is! Map) return null;
    return _int(a[episodes ? 'episodes' : 'movies']);
  }

  // ───────────── التحميل والحفظ ─────────────

  static void _ensure() {
    if (_movies != null) return;
    _movies = {};
    _eps = {};
    _remote = {};
    try {
      final m = TraktStore.getRaw(_kMovies);
      if (m.isNotEmpty) _movies!.addAll((jsonDecode(m) as List).cast<String>());
      final e = TraktStore.getRaw(_kEps);
      if (e.isNotEmpty) {
        (jsonDecode(e) as Map).forEach((k, v) => _eps![k as String] = (v as List).cast<String>().toSet());
      }
      final r = TraktStore.getRaw(_kRemote);
      if (r.isNotEmpty) {
        (jsonDecode(r) as Map).forEach((k, v) => _remote![k as String] = (v as num).toDouble());
      }
    } catch (_) {
      // كاش تالف: نبدأ فاضي والمزامنة القادمة تعيد بناءه
      _movies = {};
      _eps = {};
      _remote = {};
    }
  }

  static Future<void> _saveWatched() async {
    await TraktStore.putRaw(_kMovies, jsonEncode(_movies!.toList()));
    await TraktStore.putRaw(_kEps, jsonEncode({for (final e in _eps!.entries) e.key: e.value.toList()}));
  }

  static Future<void> _saveRemote() => TraktStore.putRaw(_kRemote, jsonEncode(_remote));

  /// عند تسجيل الخروج
  static void reset() {
    _recent.clear();
    _movies = null;
    _eps = null;
    _remote = null;
    TraktProgress.reset();
    TraktDropped.reset();
    version.value++;
  }

  // ───────────── الاستعلام (للواجهة) ─────────────

  static List<String> _movieKeys(MetaItem m) {
    if (m.isTmdb) return ['tmdb:${m.id}'];
    return m.id.startsWith('tt') ? ['imdb:${m.id}'] : const [];
  }

  static bool isMovieWatched(MetaItem m) {
    if (!Trakt.loggedIn || m.type != 'movie') return false;
    _ensure();
    return _movieKeys(m).any(_movies!.contains);
  }

  /// فيلم شفته، أو مسلسل خلّصت كل حلقاته المعروضة
  static bool isItemWatched(MetaItem m) => m.type == 'series' ? TraktProgress.isSeriesCompleted(m) : isMovieWatched(m);

  /// للإخفاء بالقوائم والترشيحات (خيار "إخفاء المشاهَد"): المشاهَد أو المسلسل الموقوف
  static bool isItemHidden(MetaItem m) => isItemWatched(m) || TraktDropped.isDropped(m);

  /// نفس isItemHidden بس لعنصر راجع من Trakt مباشرة
  static bool isEntryHidden(TraktEntry e) => isEntryWatched(e) || TraktDropped.isEntryDropped(e);

  /// نفس isItemWatched بس لعنصر راجع من Trakt مباشرة (قبل جلب بياناته من TMDB)
  static bool isEntryWatched(TraktEntry e) {
    if (!Trakt.loggedIn) return false;
    if (e.type == 'series') return TraktProgress.isCompleted(imdb: e.imdb, tmdb: e.tmdb);
    _ensure();
    return (e.tmdb != null && _movies!.contains('tmdb:${e.tmdb}')) ||
        (e.imdb != null && _movies!.contains('imdb:${e.imdb}'));
  }

  static bool isEpisodeWatched({String? imdb, String? tmdb, required int season, required int episode}) {
    if (!Trakt.loggedIn) return false;
    _ensure();
    final tag = '$season:$episode';
    if (imdb != null && (_eps!['imdb:$imdb']?.contains(tag) ?? false)) return true;
    if (tmdb != null && (_eps!['tmdb:$tmdb']?.contains(tag) ?? false)) return true;
    return false;
  }

  /// نسبة المشاهدة اللي وقّفتها على جهاز ثاني (null إذا ما كو)
  static double? remoteFraction(String videoId) {
    if (!Trakt.loggedIn) return null;
    _ensure();
    return _remote![videoId];
  }

  /// نستخدمها مرة وحدة: بعدها التقدّم المحلي هو اللي يمشي
  static void dropRemote(String videoId) {
    if (_remote == null || _remote!.remove(videoId) == null) return;
    _saveRemote();
  }

  // ───────────── التعديل المحلي ─────────────

  static void markLocal({
    required String type,
    String? imdb,
    String? tmdb,
    int? season,
    int? episode,
    required bool watched,
  }) {
    _ensure();
    final keys = [if (imdb != null) 'imdb:$imdb', if (tmdb != null) 'tmdb:$tmdb'];
    if (type == 'series') {
      if (season == null || episode == null) return;
      final tag = '$season:$episode';
      for (final k in keys) {
        final set = _eps!.putIfAbsent(k, () => <String>{});
        watched ? set.add(tag) : set.remove(tag);
      }
    } else {
      for (final k in keys) {
        watched ? _movies!.add(k) : _movies!.remove(k);
      }
    }
    _recordRecent(type, keys, [type == 'series' ? '$season:$episode' : null], watched);
    _saveWatched();
    if (type == 'series') {
      // تقدّم المسلسل (الحلقة التالية) صار قديم. إذا مسلسل جديد عليك نسحب القائمة من Trakt بعد شوي.
      final found = TraktProgress.invalidate(imdb: imdb, tmdb: int.tryParse(tmdb ?? ''));
      if (!found) _scheduleWatchedRefresh();
    }
    version.value++;
  }

  static bool _progressQueued = false;

  /// بعد ما نعلّم حلقات: نجدّد تقدّم المسلسل من Trakt (يحدد هل خلّصته) بعد مهلة قصيرة حتى يوصل التغيير له
  static void _scheduleProgressRefresh() {
    if (_progressQueued || !Trakt.loggedIn) return;
    _progressQueued = true;
    Future.delayed(const Duration(seconds: 3), () {
      _progressQueued = false;
      TraktProgress.refreshStale().catchError((_) {});
    });
  }

  static bool _refreshQueued = false;

  static void _scheduleWatchedRefresh() {
    if (_refreshQueued || !Trakt.loggedIn) return;
    _refreshQueued = true;
    Future.delayed(const Duration(seconds: 4), () {
      _refreshQueued = false;
      refreshWatched().catchError((_) {});
    });
  }

  // ───────────── الإرسال لـ Trakt ─────────────

  static Map<String, dynamic>? _body({
    required String type,
    String? imdb,
    String? tmdb,
    int? season,
    int? episode,
    String? watchedAt,
  }) {
    Map<String, dynamic>? ids;
    if (imdb != null) {
      ids = {'imdb': imdb};
    } else if (tmdb != null && int.tryParse(tmdb) != null) {
      ids = {'tmdb': int.parse(tmdb)};
    }
    if (ids == null) return null;
    if (type == 'series') {
      if (season == null || episode == null) return null;
      return {
        'shows': [
          {
            'ids': ids,
            'seasons': [
              {
                'number': season,
                'episodes': [
                  {'number': episode, if (watchedAt != null) 'watched_at': watchedAt},
                ],
              },
            ],
          },
        ],
      };
    }
    return {
      'movies': [
        {'ids': ids, if (watchedAt != null) 'watched_at': watchedAt},
      ],
    };
  }

  /// علّم مشاهَد / ألغِ العلامة. الكاش يتحدّث فوراً، والإرسال يتعاد إذا فشل.
  /// يرجع false إذا Trakt ردّ وما لقى العنصر (معرّف أو ترقيم مختلف عنده): نرجّع العلامة المحلية حتى ما تبقى كاذبة.
  static Future<bool> setWatched({
    required String type,
    String? imdb,
    String? tmdb,
    int? season,
    int? episode,
    required bool watched,
  }) async {
    if (!Trakt.loggedIn) return true;
    markLocal(type: type, imdb: imdb, tmdb: tmdb, season: season, episode: episode, watched: watched);
    final keys = [if (imdb != null) 'imdb:$imdb', if (tmdb != null) 'tmdb:$tmdb'];
    final tags = [type == 'series' ? '$season:$episode' : null];
    final body = _body(
      type: type,
      imdb: imdb,
      tmdb: tmdb,
      season: season,
      episode: episode,
      watchedAt: watched ? DateTime.now().toUtc().toIso8601String() : null,
    );
    if (body == null) {
      // ما كو معرّف يقبله Trakt: العلامة ما راح توصل له، فنلغيها
      if (watched) {
        markLocal(type: type, imdb: imdb, tmdb: tmdb, season: season, episode: episode, watched: false);
        _forgetRecent(type, keys, tags);
        return false;
      }
      return true;
    }
    try {
      final res = await Trakt.post(watched ? '/sync/history' : '/sync/history/remove', body);
      // Trakt استلم التغيير: نبطّل أي تقدّم انجلب قبل ما يوصل
      if (type == 'series') {
        TraktProgress.invalidate(imdb: imdb, tmdb: int.tryParse(tmdb ?? ''));
        _scheduleProgressRefresh();
      }
      if (watched && _added(res, type == 'series') == 0) {
        markLocal(type: type, imdb: imdb, tmdb: tmdb, season: season, episode: episode, watched: false);
        _forgetRecent(type, keys, tags);
        return false;
      }
    } catch (_) {
      await _enqueue(watched, body);
    }
    return true;
  }

  /// عدد الأفلام اللي شفتها (الفيلم ينخزّن بمفتاحين imdb وtmdb، فناخذ الأكبر حتى ما ينعدّ مرتين)
  static int get watchedMoviesCount {
    _ensure();
    final i = _movies!.where((k) => k.startsWith('imdb:')).length;
    final t = _movies!.where((k) => k.startsWith('tmdb:')).length;
    return i > t ? i : t;
  }

  /// عدد المسلسلات اللي شفت منها حلقة وحدة على الأقل (نفس فكرة المفتاحين)
  static int get watchedShowsCount {
    _ensure();
    var i = 0, t = 0;
    _eps!.forEach((k, v) {
      if (v.isEmpty) return;
      if (k.startsWith('imdb:')) i++;
      if (k.startsWith('tmdb:')) t++;
    });
    final fromEps = i > t ? i : t;
    final fromList = TraktProgress.showsCount;
    return fromEps > fromList ? fromEps : fromList;
  }

  /// عدد الحلقات اللي شفتها (نفس فكرة المفتاحين)
  static int get watchedEpisodesCount {
    _ensure();
    var i = 0, t = 0;
    _eps!.forEach((k, v) {
      if (k.startsWith('imdb:')) i += v.length;
      if (k.startsWith('tmdb:')) t += v.length;
    });
    final fromEps = i > t ? i : t;
    final fromProg = TraktProgress.completedEpisodes;
    return fromEps > fromProg ? fromEps : fromProg;
  }

  /// علّم كل حلقات الموسم مشاهَدة / ألغِ العلامة عنها كلها بطلب واحد لـ Trakt.
  /// يرجع false إذا Trakt قبل أقل من العدد المطلوب (بعض الحلقات مو موجودة عنده بنفس الترقيم).
  /// إذا ما قبل ولا وحدة نرجّع العلامات المحلية.
  static Future<bool> setSeasonWatched({
    String? imdb,
    String? tmdb,
    required int season,
    required List<int> episodes,
    required bool watched,
  }) async {
    if (!Trakt.loggedIn || episodes.isEmpty) return true;
    _ensure();
    final keys = [if (imdb != null) 'imdb:$imdb', if (tmdb != null) 'tmdb:$tmdb'];
    final tags = [for (final n in episodes) '$season:$n'];
    void apply(bool w) {
      for (final k in keys) {
        final set = _eps!.putIfAbsent(k, () => <String>{});
        for (final t in tags) {
          w ? set.add(t) : set.remove(t);
        }
      }
    }

    apply(watched);
    _recordRecent('series', keys, tags, watched);
    _saveWatched();
    final found = TraktProgress.invalidate(imdb: imdb, tmdb: int.tryParse(tmdb ?? ''));
    if (!found) _scheduleWatchedRefresh();
    version.value++;

    Map<String, dynamic>? ids;
    if (imdb != null) {
      ids = {'imdb': imdb};
    } else if (tmdb != null && int.tryParse(tmdb) != null) {
      ids = {'tmdb': int.parse(tmdb)};
    }
    if (ids == null) {
      if (watched) {
        apply(false);
        _forgetRecent('series', keys, tags);
        _saveWatched();
        version.value++;
        return false;
      }
      return true;
    }
    final at = DateTime.now().toUtc().toIso8601String();
    final body = {
      'shows': [
        {
          'ids': ids,
          'seasons': [
            {
              'number': season,
              'episodes': [
                for (final n in episodes) {'number': n, if (watched) 'watched_at': at},
              ],
            },
          ],
        },
      ],
    };
    try {
      final res = await Trakt.post(watched ? '/sync/history' : '/sync/history/remove', body);
      TraktProgress.invalidate(imdb: imdb, tmdb: int.tryParse(tmdb ?? ''));
      _scheduleProgressRefresh();
      final added = watched ? _added(res, true) : null;
      if (added != null && added < episodes.length) {
        if (added == 0) {
          apply(false);
          _forgetRecent('series', keys, tags);
          _saveWatched();
          version.value++;
        }
        return false;
      }
    } catch (_) {
      await _enqueue(watched, body);
    }
    return true;
  }

  /// من videoId (tt123 أو tt123:1:2) مثل ما يستعمله المشغّل
  static Future<void> setWatchedByVideoId(String videoId, String type, bool watched) {
    final p = videoId.split(':');
    if (!p.first.startsWith('tt')) return Future.value();
    return setWatched(
      type: type,
      imdb: p.first,
      season: p.length >= 3 ? int.tryParse(p[1]) : null,
      episode: p.length >= 3 ? int.tryParse(p[2]) : null,
      watched: watched,
    );
  }

  static List<Map> _readPending() {
    try {
      final raw = TraktStore.getRaw(_kPending);
      if (raw.isEmpty) return [];
      return (jsonDecode(raw) as List).cast<Map>();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _enqueue(bool add, Map body) async {
    final list = _readPending()..add({'a': add ? 'add' : 'rm', 'b': body});
    await TraktStore.putRaw(_kPending, jsonEncode(list));
  }

  /// يعيد إرسال اللي فشل سابقاً. الطلبات الغلط (4xx) تنحذف حتى ما تعلّق الطابور.
  static Future<void> flushPending() async {
    final list = _readPending();
    if (list.isEmpty) return;
    final rest = <Map>[];
    for (var i = 0; i < list.length; i++) {
      try {
        await Trakt.post(list[i]['a'] == 'add' ? '/sync/history' : '/sync/history/remove', list[i]['b'] as Object);
      } catch (e) {
        if (RegExp(r'Trakt (400|404|409|422)').hasMatch('$e')) continue; // طلب غلط: نتجاهله
        rest.addAll(list.sublist(i));
        break;
      }
    }
    await TraktStore.putRaw(_kPending, jsonEncode(rest));
  }

  // ───────────── السحب من Trakt ─────────────

  /// يرجع كل المزامنة: الطابور، ثم المشاهد، ثم التقدّم من الأجهزة الثانية
  static Future<void> sync() async {
    if (!Trakt.loggedIn || _syncing) return;
    _syncing = true;
    try {
      await flushPending();
      try {
        await TraktDropped.refresh(); // المسلسلات الموقوفة (تنحفظ على الحساب، فترجع على أي جهاز)
      } catch (_) {} // ما نوقف باقي المزامنة عليها
      await refreshWatched();
      await refreshPlayback();
      TraktProgress.refreshStale().catchError((_) {}); // الحلقة التالية: بالخلفية
    } finally {
      _syncing = false;
    }
  }

  static int? _int(dynamic v) => v is num ? v.toInt() : null;

  /// يبدّل الكاش بالكامل بما عند Trakt (الأفلام والحلقات المشاهدة)
  static Future<void> refreshWatched() async {
    final movies = await Trakt.getAll('/sync/watched/movies');
    final shows = await Trakt.getAll('/sync/watched/shows');

    final ms = <String>{};
    for (final x in movies) {
      final ids = ((x as Map)['movie'] as Map?)?['ids'] as Map? ?? const {};
      if (ids['imdb'] is String) ms.add('imdb:${ids['imdb']}');
      if (_int(ids['tmdb']) != null) ms.add('tmdb:${_int(ids['tmdb'])}');
    }

    final es = <String, Set<String>>{};
    final refs = <TraktShowRef>[];
    for (final x in shows) {
      final ids = ((x as Map)['show'] as Map?)?['ids'] as Map? ?? const {};
      final tags = <String>{};
      for (final s in (x['seasons'] as List? ?? const [])) {
        final sn = _int((s as Map)['number']);
        if (sn == null || sn == 0) continue; // الحلقات الخاصة (موسم 0) نتجاهلها
        for (final e in (s['episodes'] as List? ?? const [])) {
          final en = _int((e as Map)['number']);
          if (en != null) tags.add('$sn:$en');
        }
      }
      // رد Trakt ممكن يجي بدون حلقات: المسلسل يبقى بالقائمة والتقدّم ينجلب لاحقاً
      if (tags.isNotEmpty) {
        if (ids['imdb'] is String) es['imdb:${ids['imdb']}'] = tags;
        if (_int(ids['tmdb']) != null) es['tmdb:${_int(ids['tmdb'])}'] = tags;
      }
      final traktId = _int(ids['trakt']);
      if (traktId != null) {
        final show = x['show'] as Map;
        refs.add(TraktShowRef(
          traktId,
          (show['title'] ?? '').toString(),
          _int(show['year']),
          ids['imdb'] as String?,
          _int(ids['tmdb']),
          DateTime.tryParse('${x['last_watched_at'] ?? ''}')?.millisecondsSinceEpoch ?? 0,
        ));
      }
    }

    // تعديلاتك المحلية الأخيرة تتغلّب على رد Trakt (ممكن ما وصله التغيير أو يرجّع نسخة قديمة)
    final cutoff = DateTime.now().millisecondsSinceEpoch - _recentMs;
    _recent.removeWhere((_, v) => v.at < cutoff);
    _recent.forEach((key, v) {
      final parts = key.split('|');
      if (parts[0] == 'm') {
        v.watched ? ms.add(parts[1]) : ms.remove(parts[1]);
      } else {
        final set = es.putIfAbsent(parts[1], () => <String>{});
        v.watched ? set.add(parts[2]) : set.remove(parts[2]);
      }
    });

    _ensure();
    _movies = ms;
    _eps = es;
    await _saveWatched();
    await TraktProgress.setShows(refs);
    version.value++;
    _scheduleProgressRefresh(); // مسلسل جديد دخل القائمة: نجلب تقدّمه حتى تطلع علامته
  }

  /// يسحب الحلقات المشاهدة لمسلسل واحد من Trakt ويحدّث الكاش (بدون مزامنة كاملة)
  static Future<void> refreshShow({String? imdb, String? tmdb}) async {
    if (!Trakt.loggedIn || (imdb == null && tmdb == null)) return;
    var id = imdb;
    if (id == null) {
      final r = await Trakt.get('/search/tmdb/$tmdb?type=show');
      if (r is List && r.isNotEmpty) {
        final ids = ((r.first as Map)['show'] as Map?)?['ids'] as Map?;
        final t = _int(ids?['trakt']);
        if (t != null) id = '$t';
      }
    }
    if (id == null) return;
    final j = await Trakt.get('/shows/$id/progress/watched');
    if (j is! Map) return;
    await TraktProgress.applyProgress(imdb: imdb, tmdb: int.tryParse(tmdb ?? ''), j: j);

    final tags = <String>{};
    for (final s in (j['seasons'] as List? ?? const [])) {
      final sn = _int((s as Map)['number']);
      if (sn == null || sn == 0) continue;
      for (final e in (s['episodes'] as List? ?? const [])) {
        final en = _int((e as Map)['number']);
        if (en != null && e['completed'] == true) tags.add('$sn:$en');
      }
    }

    // تعديلاتك المحلية الأخيرة تتغلّب على رد Trakt
    final cutoff = DateTime.now().millisecondsSinceEpoch - _recentMs;
    _recent.removeWhere((_, v) => v.at < cutoff);
    final keys = [if (imdb != null) 'imdb:$imdb', if (tmdb != null) 'tmdb:$tmdb'];
    _recent.forEach((key, v) {
      final parts = key.split('|');
      if (parts[0] == 'e' && keys.contains(parts[1])) {
        v.watched ? tags.add(parts[2]) : tags.remove(parts[2]);
      }
    });

    _ensure();
    for (final k in keys) {
      if (tags.isEmpty) {
        _eps!.remove(k);
      } else {
        _eps![k] = {...tags};
      }
    }
    await _saveWatched();
    version.value++;
  }

  /// التقدّم الموقوف على أجهزة ثانية: videoId → نسبة
  static Future<void> refreshPlayback() async {
    final data = await Trakt.get('/sync/playback') as List? ?? const [];
    final out = <String, double>{};
    for (final x in data) {
      if (x is! Map) continue;
      final p = (x['progress'] as num?)?.toDouble() ?? 0;
      if (p < 2 || p >= 90) continue; // بالبداية أو شبه خلّص: ما يستاهل
      final t = x['type'];
      if (t == 'movie') {
        final imdb = (((x['movie'] as Map?)?['ids']) as Map?)?['imdb'];
        if (imdb is String) out[imdb] = p / 100;
      } else if (t == 'episode') {
        final imdb = (((x['show'] as Map?)?['ids']) as Map?)?['imdb'];
        final ep = x['episode'] as Map?;
        final s = _int(ep?['season']);
        final n = _int(ep?['number']);
        if (imdb is String && s != null && n != null) out['$imdb:$s:$n'] = p / 100;
      }
    }
    _ensure();
    _remote = out;
    await _saveRemote();
  }
}

/// يرسل حالة التشغيل لـ Trakt (scrobble): بدأ / وقّف مؤقتاً / خلّص.
/// عند الإيقاف بنسبة 80% أو أكثر Trakt نفسه يسجّلها مشاهَدة، وأقل من هيج يحفظها كتقدّم موقوف.
class TraktScrobble {
  final String videoId;
  final String type; // movie | series
  TraktScrobble(this.videoId, this.type);

  bool started = false;
  bool _stopped = false;
  bool? _lastPlaying;

  Map<String, dynamic>? _target() {
    final p = videoId.split(':');
    final imdb = p.first;
    if (!imdb.startsWith('tt')) return null;
    if (type == 'series') {
      if (p.length < 3) return null;
      final s = int.tryParse(p[1]);
      final e = int.tryParse(p[2]);
      if (s == null || e == null) return null;
      return {
        'show': {
          'ids': {'imdb': imdb},
        },
        'episode': {'season': s, 'number': e},
      };
    }
    return {
      'movie': {
        'ids': {'imdb': imdb},
      },
    };
  }

  double _clamp(double pct) => double.parse(pct.clamp(0.0, 100.0).toStringAsFixed(2));

  /// يستدعى بشكل دوري من المشغّل؛ يرسل فقط عند تغيّر الحالة (تشغيل ↔ إيقاف مؤقت)
  void update({required bool playing, required double pct}) {
    if (_stopped || !Trakt.loggedIn) return;
    if (_lastPlaying == playing) return;
    if (!started && !playing) return; // لسا ما بدأ فعلياً
    _lastPlaying = playing;
    started = true;
    final t = _target();
    if (t == null) return;
    Trakt.post('/scrobble/${playing ? 'start' : 'pause'}', {...t, 'progress': _clamp(pct)}).catchError((_) {});
  }

  /// عند إغلاق المشغّل
  Future<void> stop(double pct) async {
    if (!started || _stopped || !Trakt.loggedIn) return;
    _stopped = true;
    final t = _target();
    if (t == null) return;
    pct = _clamp(pct);
    var ok = false;
    try {
      await Trakt.post('/scrobble/stop', {...t, 'progress': pct});
      ok = true;
    } catch (e) {
      ok = '$e'.contains('409'); // 409 = مسجّلة قبل شوي، يعتبر نجاح
    }
    if (pct >= 80) {
      if (ok) {
        // نحدّث الكاش محلياً الآن، وبعدها نسحب من Trakt حتى تكتمل المعرّفات (tmdb)
        final p = videoId.split(':');
        TraktHistory.markLocal(
          type: type,
          imdb: p.first,
          season: p.length >= 3 ? int.tryParse(p[1]) : null,
          episode: p.length >= 3 ? int.tryParse(p[2]) : null,
          watched: true,
        );
        Future.delayed(const Duration(seconds: 4), () => TraktHistory.refreshWatched().catchError((_) {}));
      } else {
        // فشل الإرسال (أوفلاين غالباً): نسجّلها مشاهَدة بالطابور
        await TraktHistory.setWatchedByVideoId(videoId, type, true);
      }
    }
    TraktHistory.dropRemote(videoId);
  }
}
