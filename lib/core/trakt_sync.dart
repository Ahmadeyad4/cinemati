import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'models.dart';
import 'settings_store.dart';
import 'tmdb.dart';
import 'trakt.dart';
import 'trakt_history.dart';
import 'trakt_ratings.dart';
import 'watchlist_store.dart';

/// مزامنة قائمتي مع Trakt بالاتجاهين
class TraktSync {
  static bool _running = false;

  /// يحوّل عناصر Trakt إلى MetaItem (بوستر ووصف من TMDB). اللي يفشل ينتخطى.
  static Future<List<MapEntry<TraktEntry, MetaItem>>> resolve(List<TraktEntry> entries) async {
    final out = <MapEntry<TraktEntry, MetaItem>>[];
    for (var i = 0; i < entries.length; i += 6) {
      final chunk = entries.skip(i).take(6).toList();
      final res = await Future.wait(chunk.map(_one));
      for (var j = 0; j < chunk.length; j++) {
        final m = res[j];
        if (m != null) out.add(MapEntry(chunk[j], m));
      }
    }
    return out;
  }

  static Future<MetaItem?> _one(TraktEntry e) async {
    try {
      var tmdb = e.tmdb?.toString();
      if (tmdb == null && e.imdb != null) tmdb = await Tmdb.findByImdb(e.imdb!, e.type);
      if (tmdb != null) return await Tmdb.byId(tmdb, e.type);
    } catch (_) {}
    // بدون TMDB: نعرض الاسم بس (بدون بوستر)
    if (e.imdb != null) {
      return MetaItem(id: e.imdb!, type: e.type, name: e.title, year: e.year?.toString());
    }
    return null;
  }

  /// يسحب اسم وصورة حساب Trakt. طول ما أنت مسجّل دخول هذي هي هويتك بالتطبيق (انظر Account)،
  /// وما نلمس الاسم والصورة المحلية حتى ترجع لك بعد الخروج.
  static Future<void> syncProfile() async {
    final u = await Trakt.profile();
    if (u == null) return;

    var name = ((u['name'] as String?) ?? '').trim();
    if (name.isEmpty) name = ((u['username'] as String?) ?? '').trim();
    if (name.length > 30) name = name.substring(0, 30);
    if (name.isNotEmpty) await TraktStore.setImpName(name);

    final url = (((u['images'] as Map?)?['avatar'] as Map?)?['full'] as String?) ?? '';
    final old = TraktStore.impPhotoPath;

    if (url.isEmpty) {
      // ما عنده صورة على Trakt: نشيل القديمة ونرجع للمحلية
      await _deleteImported(old);
      await TraktStore.setImpPhotoPath('');
      await TraktStore.setImpPhotoUrl('');
      return;
    }

    final fresh = url == TraktStore.impPhotoUrl && old.isNotEmpty && File(old).existsSync();
    if (fresh) return;

    final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200 || r.bodyBytes.isEmpty) return;
    final docs = await getApplicationDocumentsDirectory();
    final m = RegExp(r'\.(png|jpe?g|webp)(\?|$)', caseSensitive: false).firstMatch(url);
    final dst = '${docs.path}/profile_trakt_${DateTime.now().millisecondsSinceEpoch}.${m?.group(1) ?? 'jpg'}';
    await File(dst).writeAsBytes(r.bodyBytes);

    await TraktStore.setImpPhotoPath(dst);
    await TraktStore.setImpPhotoUrl(url);
    if (old != dst) await _deleteImported(old);
  }

  /// نحذف صورة Trakt القديمة، بس مو إذا هي نفسها صورة محلية محفوظة (نسخ قديمة من التطبيق كانت تنسخها لهناك)
  static Future<void> _deleteImported(String path) async {
    if (path.isEmpty || path == SettingsStore.profilePhoto) return;
    try {
      await File(path).delete();
    } catch (_) {}
  }

  /// يرجع ملخص نصي. يرمي TraktException عند الفشل.
  static Future<String> syncWatchlist() async {
    if (_running) return 'المزامنة شغالة';
    _running = true;
    try {
      try {
        await syncProfile();
      } catch (_) {} // الاسم والصورة اختياريين، ما نوقف المزامنة عليهم
      String? histErr;
      try {
        await TraktHistory.sync(); // المشاهَد + التقدّم من الأجهزة الثانية + الطابور
      } catch (e) {
        histErr = '$e'; // ما نوقف المزامنة، بس نعرض السبب حتى نعرف ليش المشاهد ما تحدّث
      }
      try {
        await TraktRatings.refresh(); // تقييماتك
      } catch (_) {}
      final remote = await Trakt.watchlist();
      final remoteKeys = {for (final e in remote) ...e.keys};
      final local = WatchlistStore.rawEntries();
      final last = TraktStore.lastSync;

      // 1) عناصر Trakt اللي ما عندنا → نسحبها
      final toPull = [
        for (final e in remote)
          if (!e.keys.any(local.containsKey)) e
      ];

      // 2) عناصر عندنا بس: إذا انضافت قبل آخر مزامنة معناها انحذفت من Trakt، وإلا نرفعها
      final toPush = <MetaItem>[];
      var deleted = 0;
      for (final en in local.entries) {
        if (remoteKeys.contains(en.key)) continue;
        final added = (en.value['added'] as num?)?.toInt() ?? 0;
        if (last > 0 && added <= last) {
          await WatchlistStore.deleteKey(en.key);
          deleted++;
        } else {
          toPush.add(WatchlistStore.metaFromMap(en.value));
        }
      }

      final pulled = await resolve(toPull);
      for (final p in pulled) {
        await WatchlistStore.putRemote(p.value, p.key.listedAt);
      }
      if (toPush.isNotEmpty) await Trakt.addAllToWatchlist(toPush);

      await TraktStore.setLastSync(DateTime.now().millisecondsSinceEpoch);
      return 'سُحب ${pulled.length} • رُفع ${toPush.length} • حُذف $deleted'
          '${histErr == null ? '' : '\n⚠ فشل سحب المشاهدة: $histErr'}';
    } finally {
      _running = false;
    }
  }
}
