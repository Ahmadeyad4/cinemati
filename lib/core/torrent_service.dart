import 'dart:async';
import 'package:libtorrent_flutter/libtorrent_flutter.dart';
import 'models.dart' show StreamItem;

/// جلسة تورنت جاهزة للتشغيل: رابط HTTP محلي يقدر المشغّل يقرأ منه
class TorrentSession {
  final int torrentId;
  final String url;
  const TorrentSession(this.torrentId, this.url);
}

/// يشغّل التورنت داخل التطبيق (libtorrent) ويحوّله لرابط http://127.0.0.1:PORT/...
/// المحرك ما يشتغل إلا أول مرة تفتح تورنت، حتى لا يأثر على فتح التطبيق.
class TorrentService {
  static bool _inited = false;

  static Future<void> _ensureInit() async {
    if (_inited) return;
    await LibtorrentFlutter.init();
    _inited = true;
  }

  static String magnetOf(StreamItem s) {
    final b = StringBuffer('magnet:?xt=urn:btih:${s.infoHash}');
    for (final src in s.sources) {
      if (src.startsWith('tracker:')) {
        b.write('&tr=${Uri.encodeComponent(src.substring(8))}');
      }
    }
    return b.toString();
  }

  /// ينتظر الميتاداتا ثم يبدأ البث وينتظر يجهز. يرمي استثناء لو فشل أو انتهى الوقت.
  static Future<TorrentSession> prepare(
    StreamItem s, {
    void Function(String msg)? onStatus,
    bool Function()? isCancelled,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    await _ensureInit();
    final engine = LibtorrentFlutter.instance;
    final id = engine.addMagnet(magnetOf(s));
    final deadline = DateTime.now().add(timeout);

    void check() {
      if (isCancelled?.call() ?? false) throw Exception('أُلغي');
      if (DateTime.now().isAfter(deadline)) {
        throw Exception('انتهى الوقت: ما لكينا مصادر كافية لهذا التورنت');
      }
    }

    try {
      // 1) ننتظر معلومات الملفات
      while (true) {
        check();
        final t = engine.torrents[id];
        if (t != null && t.hasMetadata) break;
        onStatus?.call('جاري جلب معلومات التورنت... (${t?.numPeers ?? 0} مصدر)');
        await Future.delayed(const Duration(milliseconds: 500));
      }

      // 2) نختار الملف ونبدأ البث
      final files = engine.getFiles(id);
      final want = s.fileIdx;
      final useIdx = want != null && files.any((f) => f.index == want);
      const cache = 500 * 1024 * 1024;
      final StreamInfo info = useIdx
          ? engine.startStream(id, fileIndex: want!, maxCacheBytes: cache)
          : engine.startStream(id, maxCacheBytes: cache);

      // 3) ننتظر يجهز المخزن المؤقت
      while (true) {
        check();
        final cur = engine.getStreamInfo(info.id);
        if (cur != null && cur.isReady) break;
        onStatus?.call('جاري التخزين المؤقت... ${cur?.bufferPct ?? 0}%');
        await Future.delayed(const Duration(milliseconds: 500));
      }
      return TorrentSession(id, info.url);
    } catch (_) {
      stop(id);
      rethrow;
    }
  }

  /// يوقف التورنت ويحذف ملفاته المؤقتة
  static void stop(int torrentId) {
    try {
      LibtorrentFlutter.instance.disposeTorrent(torrentId);
    } catch (_) {}
  }
}
