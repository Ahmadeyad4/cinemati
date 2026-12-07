import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'models.dart';
import 'trakt.dart';

/// مسلسل شفت منه شي (من /sync/watched/shows)
class TraktShowRef {
  final int traktId;
  final String title;
  final int? year;
  final String? imdb;
  final int? tmdb;
  final int lastWatched; // ms
  const TraktShowRef(this.traktId, this.title, this.year, this.imdb, this.tmdb, this.lastWatched);

  Map<String, dynamic> toJson() => {'i': traktId, 't': title, 'y': year, 'm': imdb, 'd': tmdb, 'l': lastWatched};

  static TraktShowRef? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = (j['i'] as num?)?.toInt();
    if (id == null) return null;
    return TraktShowRef(
      id,
      (j['t'] ?? '').toString(),
      (j['y'] as num?)?.toInt(),
      j['m'] as String?,
      (j['d'] as num?)?.toInt(),
      (j['l'] as num?)?.toInt() ?? 0,
    );
  }

  TraktEntry toEntry() => TraktEntry('series', title, year, tmdb, imdb, 0);
}

/// تقدّمك بمسلسل واحد (من /shows/{id}/progress/watched)
class ShowProgress {
  final int fetched; // ms وقت الجلب (0 = قديم لازم يتجدد)
  final int aired;
  final int completed;
  final int? nextSeason;
  final int? nextEpisode;
  final String nextTitle;
  final int lastWatched; // ms: آخر مشاهدة وقت الجلب
  const ShowProgress({
    required this.fetched,
    required this.aired,
    required this.completed,
    required this.nextSeason,
    required this.nextEpisode,
    required this.nextTitle,
    required this.lastWatched,
  });

  bool get hasNext => nextSeason != null && nextEpisode != null;

  /// شفت كل الحلقات اللي انعرضت (ما بقى شي تشوفه حالياً)
  bool get isDone => !hasNext && aired > 0 && completed >= aired;

  ShowProgress stale() => ShowProgress(
        fetched: 0,
        aired: aired,
        completed: completed,
        nextSeason: nextSeason,
        nextEpisode: nextEpisode,
        nextTitle: nextTitle,
        lastWatched: lastWatched,
      );

  Map<String, dynamic> toJson() => {
        'f': fetched,
        'a': aired,
        'c': completed,
        's': nextSeason,
        'e': nextEpisode,
        't': nextTitle,
        'l': lastWatched,
      };

  static ShowProgress? fromJson(Object? j) {
    if (j is! Map) return null;
    return ShowProgress(
      fetched: (j['f'] as num?)?.toInt() ?? 0,
      aired: (j['a'] as num?)?.toInt() ?? 0,
      completed: (j['c'] as num?)?.toInt() ?? 0,
      nextSeason: (j['s'] as num?)?.toInt(),
      nextEpisode: (j['e'] as num?)?.toInt(),
      nextTitle: (j['t'] ?? '').toString(),
      lastWatched: (j['l'] as num?)?.toInt() ?? 0,
    );
  }
}

class UpNextItem {
  final TraktShowRef show;
  final ShowProgress progress;
  const UpNextItem(this.show, this.progress);

  int get season => progress.nextSeason!;
  int get episode => progress.nextEpisode!;
}

/// "الحلقة التالية": لكل مسلسل تتابعه، أول حلقة ما شفتها بعد آخر وحدة شفتها.
///
/// • قائمة المسلسلات تجي من refreshWatched (نفس طلب المزامنة، بدون طلب زيادة)
/// • التقدّم لكل مسلسل من /shows/{id}/progress/watched ويتخزن بكاش مع مدة صلاحية،
///   فالرئيسية تقرأ من الكاش فوراً والتجديد يصير بالخلفية
/// • نفس الكاش يحدد المسلسلات المكتملة حتى تنخفي من الترشيحات والقوائم مثل الأفلام المشاهدة
class TraktProgress {
  /// يزيد كل ما تغيّر الكاش
  static final ValueNotifier<int> version = ValueNotifier<int>(0);

  static const _kShows = 'pShows';
  static const _kProg = 'pProg';

  static const _ttlNext = Duration(hours: 6); // عنده حلقة جاية
  static const _ttlDone = Duration(hours: 24); // خلّصته (لحد ما تنزل حلقات جديدة)
  static const _maxAge = Duration(days: 365); // أقدم من هيج ما يظهر بالصف
  static const _priority = 25; // أحدث مسلسلات نجددها أول
  static const _backgroundCap = 60; // سقف الباقي بكل جولة (حتى ما نغرق Trakt)
  static const _workers = 3;

  static List<TraktShowRef>? _shows; // مرتبة: الأحدث مشاهدة أول
  static Map<int, ShowProgress>? _prog;
  static final Map<int, int> _gen = {}; // يلغي نتيجة طلب انبطل أثناء ما يمشي
  static Future<void>? _running;
  static bool _again = false;

  // ───────────── التحميل والحفظ ─────────────

  static void _ensure() {
    if (_shows != null) return;
    _shows = [];
    _prog = {};
    try {
      final s = TraktStore.getRaw(_kShows);
      if (s.isNotEmpty) {
        for (final x in (jsonDecode(s) as List)) {
          final r = TraktShowRef.fromJson(x);
          if (r != null) _shows!.add(r);
        }
      }
      final p = TraktStore.getRaw(_kProg);
      if (p.isNotEmpty) {
        (jsonDecode(p) as Map).forEach((k, v) {
          final id = int.tryParse('$k');
          final sp = ShowProgress.fromJson(v);
          if (id != null && sp != null) _prog![id] = sp;
        });
      }
    } catch (_) {
      // كاش تالف: نبدأ فاضي والمزامنة القادمة تعيد بناءه
      _shows = [];
      _prog = {};
    }
  }

  static Future<void> _save() async {
    await TraktStore.putRaw(_kShows, jsonEncode([for (final r in _shows!) r.toJson()]));
    await TraktStore.putRaw(_kProg, jsonEncode({for (final e in _prog!.entries) '${e.key}': e.value.toJson()}));
  }

  /// عند تسجيل الخروج
  static void reset() {
    _shows = null;
    _prog = null;
    _gen.clear();
    version.value++;
  }

  /// تستدعيها refreshWatched بقائمة المسلسلات اللي شفت منها شي
  static Future<void> setShows(List<TraktShowRef> refs) async {
    _ensure();
    refs.sort((a, b) => b.lastWatched.compareTo(a.lastWatched));
    final keep = {for (final r in refs) r.traktId};
    final p = _prog!;
    p.removeWhere((id, _) => !keep.contains(id));
    // انشاف منه شي جديد (مثلاً من جهاز ثاني): نعلّم تقدّمه قديم حتى يتجدد
    for (final r in refs) {
      final old = p[r.traktId];
      if (old != null && r.lastWatched > old.lastWatched) p[r.traktId] = old.stale();
    }
    _shows = refs;
    await _save();
    version.value++;
  }

  // ───────────── الاستعلام ─────────────

  /// عدد المسلسلات اللي شفت منها شي (من قائمة Trakt نفسها، ما يحتاج تدخل كل مسلسل)
  static int get showsCount {
    _ensure();
    return _shows!.length;
  }

  /// مجموع الحلقات المشاهَدة حسب تقدّم المسلسلات (احتياط إذا رد القائمة جا بدون حلقات)
  static int get completedEpisodes {
    _ensure();
    var n = 0;
    for (final p in _prog!.values) {
      n += p.completed;
    }
    return n;
  }

  /// يحدّث تقدّم مسلسل واحد من رد /shows/{id}/progress/watched اللي جبناه (مثلاً من صفحة المسلسل)
  static Future<void> applyProgress({String? imdb, int? tmdb, required Map j}) async {
    final r = _find(imdb: imdb, tmdb: tmdb);
    if (r == null) return;
    final next = j['next_episode'];
    int? s, e;
    var title = '';
    if (next is Map) {
      s = (next['season'] as num?)?.toInt();
      e = (next['number'] as num?)?.toInt();
      title = (next['title'] ?? '').toString();
    }
    _prog![r.traktId] = ShowProgress(
      fetched: DateTime.now().millisecondsSinceEpoch,
      aired: (j['aired'] as num?)?.toInt() ?? 0,
      completed: (j['completed'] as num?)?.toInt() ?? 0,
      nextSeason: s,
      nextEpisode: e,
      nextTitle: title,
      lastWatched: r.lastWatched,
    );
    await _save();
    version.value++;
  }

  static TraktShowRef? _find({String? imdb, int? tmdb}) {
    _ensure();
    for (final r in _shows!) {
      if (imdb != null && r.imdb == imdb) return r;
      if (tmdb != null && r.tmdb == tmdb) return r;
    }
    return null;
  }

  /// هل خلّصت كل حلقات هذا المسلسل؟ (حسب آخر كاش، وإذا ما انجلب بعد نعتبره لا)
  static bool isCompleted({String? imdb, int? tmdb}) {
    if (!Trakt.loggedIn) return false;
    final r = _find(imdb: imdb, tmdb: tmdb);
    if (r == null) return false;
    return _prog![r.traktId]?.isDone ?? false;
  }

  /// تقدّم مسلسل من الكاش (null إذا ما انجلب بعد)
  static ShowProgress? progressOf(MetaItem m) {
    if (m.type != 'series' || !Trakt.loggedIn) return null;
    final r = _find(
      imdb: m.id.startsWith('tt') ? m.id : null,
      tmdb: m.isTmdb ? int.tryParse(m.id) : null,
    );
    return r == null ? null : _prog![r.traktId];
  }

  static bool isSeriesCompleted(MetaItem m) {
    if (m.type != 'series') return false;
    return isCompleted(
      imdb: m.id.startsWith('tt') ? m.id : null,
      tmdb: m.isTmdb ? int.tryParse(m.id) : null,
    );
  }

  /// صف الرئيسية: من الكاش مباشرة (بدون شبكة). [skipIf] يخفي حلقة صارت مشاهَدة محلياً
  /// وما وصل تحديثها من Trakt بعد.
  static List<UpNextItem> cachedUpNext({int limit = 20, bool Function(TraktShowRef, int, int)? skipIf}) {
    if (!Trakt.loggedIn) return const [];
    _ensure();
    final cutoff = DateTime.now().millisecondsSinceEpoch - _maxAge.inMilliseconds;
    final out = <UpNextItem>[];
    for (final r in _shows!) {
      if (r.lastWatched < cutoff) break; // القائمة مرتبة بالأحدث
      final p = _prog![r.traktId];
      if (p == null || !p.hasNext) continue;
      if (skipIf != null && skipIf(r, p.nextSeason!, p.nextEpisode!)) continue;
      out.add(UpNextItem(r, p));
      if (out.length >= limit) break;
    }
    return out;
  }

  // ───────────── التعديل المحلي ─────────────

  /// تغيّر شي بمشاهدة هذا المسلسل: نعتبر تقدّمه قديم. يرجع false إذا المسلسل مو بالكاش (جديد عليك).
  static bool invalidate({String? imdb, int? tmdb}) {
    final r = _find(imdb: imdb, tmdb: tmdb);
    if (r == null) return false;
    final old = _prog![r.traktId];
    if (old != null) _prog![r.traktId] = old.stale();
    _gen[r.traktId] = (_gen[r.traktId] ?? 0) + 1;
    _again = true;
    _save();
    version.value++;
    return true;
  }

  // ───────────── التجديد من Trakt ─────────────

  /// يجدّد التقدّم القديم أو الناقص (الأحدث مشاهدة أول). آمن تستدعيه بأي وقت: إذا شغّال ينتظر نفسه.
  static Future<void> refreshStale() {
    if (!Trakt.loggedIn) return Future.value();
    return _running ??= _run().whenComplete(() => _running = null);
  }

  static Future<void> _run() async {
    do {
      _again = false;
      await _pass();
    } while (_again && Trakt.loggedIn);
  }

  static bool _isStale(TraktShowRef r, int now) {
    final p = _prog![r.traktId];
    if (p == null) return true;
    final ttl = p.hasNext ? _ttlNext : _ttlDone;
    return now - p.fetched > ttl.inMilliseconds;
  }

  static Future<void> _pass() async {
    _ensure();
    final now = DateTime.now().millisecondsSinceEpoch;
    final shows = List<TraktShowRef>.of(_shows!);
    final first = [for (final r in shows.take(_priority)) if (_isStale(r, now)) r];
    final rest = [for (final r in shows.skip(_priority)) if (_isStale(r, now)) r].toList();
    if (first.isNotEmpty && !await _fetchAll(first)) return;
    // الباقي على دفعات حتى تطلع علامة ✓ على كل مسلسل خلّصته بدون ما تدخل عليه
    for (var i = 0; i < rest.length; i += _backgroundCap) {
      if (!Trakt.loggedIn) return;
      if (!await _fetchAll(rest.skip(i).take(_backgroundCap).toList())) return;
    }
  }

  /// يرجع false إذا وقفنا بنص الطريق (حدّ Trakt أو انتهت الجلسة)
  static Future<bool> _fetchAll(List<TraktShowRef> list) async {
    var i = 0;
    var ok = true;
    var changed = false;
    Future<void> worker() async {
      while (ok && i < list.length) {
        final r = list[i++];
        try {
          if (await _fetchOne(r)) changed = true;
        } on TraktException catch (e) {
          if (!Trakt.loggedIn || '$e'.startsWith('حدّ')) ok = false;
        } catch (_) {
          // مسلسل واحد فشل (أوفلاين أو محذوف): نكمل الباقي
        }
      }
    }

    await Future.wait([for (var k = 0; k < _workers; k++) worker()]);
    if (changed && _prog != null) {
      await _save();
      version.value++;
    }
    return ok;
  }

  static Future<bool> _fetchOne(TraktShowRef r) async {
    final g = _gen[r.traktId] ?? 0;
    final j = await Trakt.get('/shows/${r.traktId}/progress/watched');
    if (j is! Map) return false;
    if ((_gen[r.traktId] ?? 0) != g) return false; // تغيّرت المشاهدة أثناء الطلب، النتيجة قديمة
    _ensure();
    final next = j['next_episode'];
    int? s, e;
    var title = '';
    if (next is Map) {
      s = (next['season'] as num?)?.toInt();
      e = (next['number'] as num?)?.toInt();
      title = (next['title'] ?? '').toString();
    }
    _prog![r.traktId] = ShowProgress(
      fetched: DateTime.now().millisecondsSinceEpoch,
      aired: (j['aired'] as num?)?.toInt() ?? 0,
      completed: (j['completed'] as num?)?.toInt() ?? 0,
      nextSeason: s,
      nextEpisode: e,
      nextTitle: title,
      lastWatched: r.lastWatched,
    );
    return true;
  }
}
