import 'dart:math' as math;
import 'addon.dart';
import 'addon_store.dart';
import 'download_manager.dart';
import 'models.dart';
import 'torrent_service.dart';

class SeasonDownloadResult {
  final int started;
  final int skipped; // موجودة مسبقاً بالتنزيلات
  final List<int> missing; // حلقات ما لقينا لها مصدر
  const SeasonDownloadResult(this.started, this.skipped, this.missing);
}

class _Pick {
  final Episode ep;
  final StreamItem? stream;
  final bool skipped;
  const _Pick(this.ep, this.stream, this.skipped);
}

/// ينزّل كل حلقات موسم: يختار لكل حلقة أنسب مصدر حسب الجودة المطلوبة
class SeasonDownloader {
  /// 0 = أي جودة (الأعلى مصادر)
  static const qualityOptions = <int, String>{
    0: 'أفضل مصدر متوفر',
    1080: '1080p',
    720: '720p',
    480: '480p',
  };

  static String _text(StreamItem s) => '${s.name ?? ''} ${s.title ?? ''}';

  static int _qualityOf(String text) {
    final t = text.toLowerCase();
    if (RegExp(r'2160p|\b4k\b|\buhd\b').hasMatch(t)) return 2160;
    if (t.contains('1080p')) return 1080;
    if (t.contains('720p')) return 720;
    if (t.contains('480p')) return 480;
    return 0;
  }

  /// عدد السيدرز (Torrentio يكتبه بعد 👤) أو -1 لو غير معروف
  static int _seeders(String text) {
    final m = RegExp('👤\\s*(\\d+)').firstMatch(text);
    return m == null ? -1 : int.parse(m.group(1)!);
  }

  static StreamItem? pick(List<StreamItem> all, int quality) {
    final bad = RegExp(r'\b(cam|hdcam|telesync|hdts|tc|screener)\b', caseSensitive: false);
    final cand = all.where((s) {
      final ok = (s.isDirect && DownloadManager.canDownload(s.url!)) || s.isTorrent;
      if (!ok || bad.hasMatch(_text(s))) return false;
      return !(s.isTorrent && _seeders(_text(s)) == 0); // تورنت بدون سيدرز ما ينفع
    }).toList();
    if (cand.isEmpty) return null;

    int distance(StreamItem s) {
      if (quality == 0) return 0;
      final q = _qualityOf(_text(s));
      return q == 0 ? 5000 : (q - quality).abs();
    }

    cand.sort((a, b) {
      final d = distance(a).compareTo(distance(b));
      if (d != 0) return d;
      if (a.isDirect != b.isDirect) return a.isDirect ? -1 : 1; // الروابط المباشرة أضمن
      return _seeders(_text(b)).compareTo(_seeders(_text(a)));
    });
    return cand.first;
  }

  static Future<SeasonDownloadResult> download({
    required String imdb,
    required String title,
    required List<Episode> episodes,
    required int quality,
    String? poster,
    void Function(int done, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final manifests = <AddonManifest>[];
    await Future.wait(AddonStore.urls.map((u) async {
      try {
        manifests.add(await AddonClient.fetchManifest(u));
      } catch (_) {}
    }));
    final addons = manifests.where((m) => m.hasStreams).toList();
    if (addons.isEmpty) throw Exception('ما كو إضافة تدعم المصادر');

    final dm = DownloadManager.instance;
    var started = 0, skipped = 0, done = 0;
    final missing = <int>[];

    // نبحث عن مصادر 3 حلقات بنفس الوقت، ونبدأ التنزيل بترتيب الحلقات
    for (var i = 0; i < episodes.length; i += 3) {
      if (isCancelled?.call() ?? false) break;
      final batch = episodes.sublist(i, math.min(i + 3, episodes.length));
      final picks = await Future.wait(batch.map((ep) async {
        final vid = '$imdb:${ep.season}:${ep.number}';
        if (dm.hasDownload(vid)) return _Pick(ep, null, true);
        final all = <StreamItem>[];
        await Future.wait(addons.map((m) async {
          try {
            all.addAll(await AddonClient.streams(m, 'series', vid));
          } catch (_) {}
        }));
        return _Pick(ep, pick(all, quality), false);
      }));

      for (final p in picks) {
        if (isCancelled?.call() ?? false) break;
        final ep = p.ep;
        final vid = '$imdb:${ep.season}:${ep.number}';
        final name = '$title S${ep.season}E${ep.number}';
        final st = p.stream;
        if (p.skipped) {
          skipped++;
        } else if (st == null) {
          missing.add(ep.number);
        } else if (st.isDirect) {
          await dm.start(url: st.url!, title: name, videoId: vid, type: 'series', poster: poster);
          started++;
        } else {
          await dm.startTorrent(
            magnet: TorrentService.magnetOf(st),
            fileIdx: st.fileIdx,
            title: name,
            videoId: vid,
            type: 'series',
            poster: poster,
          );
          started++;
        }
        done++;
        onProgress?.call(done, episodes.length);
      }
    }
    return SeasonDownloadResult(started, skipped, missing);
  }
}
