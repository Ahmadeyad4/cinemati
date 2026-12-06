import 'models.dart';
import 'tmdb.dart';
import 'trakt.dart';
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

  /// يرجع ملخص نصي. يرمي TraktException عند الفشل.
  static Future<String> syncWatchlist() async {
    if (_running) return 'المزامنة شغالة';
    _running = true;
    try {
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
      return 'سُحب ${pulled.length} • رُفع ${toPush.length} • حُذف $deleted';
    } finally {
      _running = false;
    }
  }
}
