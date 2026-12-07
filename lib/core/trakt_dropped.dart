import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'models.dart';
import 'trakt.dart';

/// المسلسلات الموقوفة (Drop Show). الإيقاف يُحفظ على حساب Trakt نفسه (/users/hidden/dropped)،
/// فلو غيّرت التلفون أو حذفت التطبيق ترجع الحالة بأول مزامنة.
/// • كاش محلي حتى تطلع العلامة فوراً وبدون إنترنت
/// • طابور إرسال: إذا فشل الإرسال (أوفلاين) يتعاد لاحقاً
/// • الإيقاف ما يمسح سجل المشاهدة، بس يشيل المسلسل من "الحلقة التالية" والتقويم والترشيحات
class TraktDropped {
  /// يزيد كل ما تغيّر الكاش، حتى الواجهات تعيد الرسم
  static final ValueNotifier<int> version = ValueNotifier<int>(0);

  static const _kList = 'dList';
  static const _kPending = 'dPending';

  static List<TraktEntry>? _list; // الأحدث إيقافاً أول (listedAt = وقت الإيقاف)
  static Set<String>? _keys; // 'imdb:tt1' و 'tmdb:123'

  static bool _syncing = false;

  // تعديلاتك المحلية الأخيرة: مزامنة Trakt ما تمسحها قبل ما تعدّي هالمهلة (Trakt يتأخر أو يرجّع نسخة قديمة)
  static const _recentMs = 10 * 60 * 1000;
  static final Map<String, ({bool dropped, int at, TraktEntry entry})> _recent = {};

  // ───────────── التحميل والحفظ ─────────────

  static void _ensure() {
    if (_list != null) return;
    _list = [];
    try {
      final raw = TraktStore.getRaw(_kList);
      if (raw.isNotEmpty) {
        for (final x in (jsonDecode(raw) as List)) {
          if (x is! Map) continue;
          _list!.add(TraktEntry(
            'series',
            (x['t'] ?? '').toString(),
            (x['y'] as num?)?.toInt(),
            (x['d'] as num?)?.toInt(),
            x['m'] as String?,
            (x['l'] as num?)?.toInt() ?? 0,
          ));
        }
      }
    } catch (_) {
      _list = []; // كاش تالف: نبدأ فاضي والمزامنة القادمة تعيد بناءه
    }
    _rebuildKeys();
  }

  static void _rebuildKeys() {
    _keys = {for (final e in _list!) ..._idKeys(e)};
  }

  static List<String> _idKeys(TraktEntry e) => [
        if (e.imdb != null) 'imdb:${e.imdb}',
        if (e.tmdb != null) 'tmdb:${e.tmdb}',
      ];

  static Future<void> _save() => TraktStore.putRaw(
        _kList,
        jsonEncode([
          for (final e in _list!) {'t': e.title, 'y': e.year, 'd': e.tmdb, 'm': e.imdb, 'l': e.listedAt}
        ]),
      );

  /// عند تسجيل الخروج
  static void reset() {
    _recent.clear();
    _list = null;
    _keys = null;
    version.value++;
  }

  // ───────────── الاستعلام (للواجهة) ─────────────

  static bool isDroppedIds({String? imdb, String? tmdb}) {
    if (!Trakt.loggedIn) return false;
    _ensure();
    return (imdb != null && _keys!.contains('imdb:$imdb')) || (tmdb != null && _keys!.contains('tmdb:$tmdb'));
  }

  static bool isDropped(MetaItem m) {
    if (m.type != 'series') return false;
    return isDroppedIds(
      imdb: m.id.startsWith('tt') ? m.id : null,
      tmdb: m.isTmdb ? m.id : null,
    );
  }

  static bool isEntryDropped(TraktEntry e) =>
      e.type == 'series' && isDroppedIds(imdb: e.imdb, tmdb: e.tmdb?.toString());

  /// المسلسلات الموقوفة، الأحدث إيقافاً أول
  static List<TraktEntry> entries() {
    if (!Trakt.loggedIn) return const [];
    _ensure();
    return List.unmodifiable(_list!);
  }

  static int get count => entries().length;

  // ───────────── التعديل (إيقاف / استئناف) ─────────────

  static void _applyLocal(TraktEntry e, bool dropped) {
    _ensure();
    _list!.removeWhere((x) => _idKeys(x).any(_idKeys(e).contains));
    if (dropped) _list!.insert(0, e);
    _rebuildKeys();
  }

  static String _recentKey(TraktEntry e) => e.imdb != null ? 'imdb:${e.imdb}' : 'tmdb:${e.tmdb}';

  /// يوقف المسلسل (dropped=true) أو يرجّعه (false). الكاش يتحدّث فوراً.
  /// يرمي TraktException إذا Trakt رفض الطلب (ويرجّع الحالة مثل ما كانت)،
  /// وإذا فشل بسبب الشبكة نحفظه بالطابور ويتعاد لاحقاً.
  static Future<void> set({
    required String title,
    int? year,
    String? imdb,
    String? tmdb,
    required bool dropped,
  }) async {
    if (!Trakt.loggedIn) throw TraktException('اربط حسابك بـ Trakt حتى ينحفظ الإيقاف');
    final tmdbNum = int.tryParse(tmdb ?? '');
    final ids = <String, dynamic>{
      if (imdb != null) 'imdb': imdb,
      if (imdb == null && tmdbNum != null) 'tmdb': tmdbNum,
    };
    if (ids.isEmpty) throw TraktException('هذا المسلسل ما له معرّف يدعمه Trakt');

    _ensure();
    final entry = TraktEntry('series', title, year, tmdbNum, imdb, DateTime.now().millisecondsSinceEpoch);
    final before = List<TraktEntry>.of(_list!);
    _applyLocal(entry, dropped);
    _recent[_recentKey(entry)] = (dropped: dropped, at: entry.listedAt, entry: entry);
    await _save();
    version.value++;

    final body = {
      'shows': [
        {'ids': ids},
      ],
    };
    try {
      final res = await Trakt.post(dropped ? '/users/hidden/dropped' : '/users/hidden/dropped/remove', body);
      // Trakt ردّ وما لقى المسلسل عنده (معرّف مختلف): الإيقاف ما راح ينحفظ، نرجّعه
      if (dropped && res is Map) {
        final notFound = res['not_found'];
        final nf = notFound is Map ? notFound['shows'] : null;
        if (nf is List && nf.isNotEmpty) {
          throw TraktException('Trakt ما لقى هذا المسلسل عنده');
        }
      }
    } on TraktException {
      // رفض صريح من Trakt (أو انتهت الجلسة): نرجّع الحالة السابقة
      _list = before;
      _rebuildKeys();
      _recent.remove(_recentKey(entry));
      await _save();
      version.value++;
      rethrow;
    } catch (_) {
      await _enqueue(dropped, body); // شبكة/مهلة: يتعاد بالمزامنة القادمة
    }
  }

  // ───────────── الطابور ─────────────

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
        await Trakt.post(
          list[i]['a'] == 'add' ? '/users/hidden/dropped' : '/users/hidden/dropped/remove',
          list[i]['b'] as Object,
        );
      } catch (e) {
        if (RegExp(r'Trakt (400|404|409|422)').hasMatch('$e')) continue; // طلب غلط: نتجاهله
        rest.addAll(list.sublist(i));
        break;
      }
    }
    await TraktStore.putRaw(_kPending, jsonEncode(rest));
  }

  // ───────────── السحب من Trakt ─────────────

  /// يرسل الطابور ثم يبدّل الكاش بالكامل بما عند Trakt
  static Future<void> refresh() async {
    if (!Trakt.loggedIn || _syncing) return;
    _syncing = true;
    try {
      await flushPending();
      final data = await Trakt.getAll('/users/hidden/dropped?type=show');
      final out = <TraktEntry>[];
      for (final x in data) {
        if (x is! Map) continue;
        final s = x['show'] as Map?;
        if (s == null) continue;
        final ids = (s['ids'] as Map?) ?? const {};
        out.add(TraktEntry(
          'series',
          (s['title'] ?? '').toString(),
          (s['year'] as num?)?.toInt(),
          (ids['tmdb'] as num?)?.toInt(),
          ids['imdb'] as String?,
          DateTime.tryParse('${x['hidden_at'] ?? ''}')?.millisecondsSinceEpoch ?? 0,
        ));
      }
      out.sort((a, b) => b.listedAt.compareTo(a.listedAt));

      // تعديلاتك المحلية الأخيرة تتغلّب على رد Trakt (ممكن ما وصله التغيير بعد)
      _ensure();
      _list = out;
      final cutoff = DateTime.now().millisecondsSinceEpoch - _recentMs;
      _recent.removeWhere((_, v) => v.at < cutoff);
      for (final v in _recent.values) {
        _applyLocal(v.entry, v.dropped);
      }
      _list!.sort((a, b) => b.listedAt.compareTo(a.listedAt));
      _rebuildKeys();
      await _save();
      version.value++;
    } finally {
      _syncing = false;
    }
  }
}
