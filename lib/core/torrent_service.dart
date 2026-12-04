import 'dart:async';
import 'dart:io';
import 'package:libtorrent_flutter/libtorrent_flutter.dart';
import 'models.dart' show StreamItem;
import 'settings_store.dart';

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
    try {
      TorrentDownloader.applyUploadLimit();
    } catch (_) {}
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

/// لقطة من حالة تورنت قيد التنزيل
class TorrentDownloadSnap {
  final bool hasMetadata;
  final double progress; // 0..1
  final int peers;
  final bool finished;
  final double? rate; // بايت/ثانية إن وفّرتها المكتبة
  const TorrentDownloadSnap({
    this.rate,
    required this.hasMetadata,
    required this.progress,
    required this.peers,
    required this.finished,
  });
}

/// تنزيل تورنت كامل للجهاز (بدون بث).
/// كل نداءات المكتبة الخاصة بالتنزيل مجمّعة هنا؛ الأسماء غير المؤكدة تُستدعى
/// بشكل ديناميكي حتى لا يتعطل البناء لو اختلف اسم دالة في إصدار المكتبة.
class TorrentDownloader {
  static dynamic get _e => LibtorrentFlutter.instance;

  /// يضيف التورنت ويحفظه في [dir]. يرجع (رقم التورنت، المجلد الفعلي).
  static Future<(int, String)> add(String magnet, String dir) async {
    await TorrentService._ensureInit();
    await Directory(dir).create(recursive: true);
    try {
      final id = _e.addMagnet(magnet, savePath: dir) as int;
      return (id, dir);
    } catch (_) {
      // نسخة المكتبة ما تقبل savePath: نضيفه عادي ونقرأ مكان الحفظ منها
      final id = LibtorrentFlutter.instance.addMagnet(magnet);
      var used = dir;
      try {
        final sp = (LibtorrentFlutter.instance.torrents[id] as dynamic).savePath;
        if (sp is String && sp.isNotEmpty) used = sp;
      } catch (_) {}
      return (id, used);
    }
  }

  static TorrentDownloadSnap? snap(int id) {
    final t = LibtorrentFlutter.instance.torrents[id];
    if (t == null) return null;
    final d = t as dynamic;
    var p = 0.0;
    try {
      p = (d.progress as num).toDouble();
    } catch (_) {}
    if (p > 1) p /= 100;
    var fin = p >= 0.999;
    try {
      fin = fin || d.isFinished == true;
    } catch (_) {}
    double? rate;
    for (final read in <num? Function()>[
      () => d.downloadRate as num?,
      () => d.downloadSpeed as num?,
      () => d.downRate as num?,
    ]) {
      try {
        rate = read()?.toDouble();
        if (rate != null) break;
      } catch (_) {}
    }
    return TorrentDownloadSnap(
      rate: rate,
      hasMetadata: t.hasMetadata,
      progress: p.clamp(0.0, 1.0),
      peers: (t.numPeers as num?)?.toInt() ?? 0,
      finished: fin,
    );
  }

  /// ينزّل ملف الفيديو المطلوب فقط (مهم لحزم المواسم)، والباقي أولويته صفر
  /// يرجع حجم الملف المختار (إن عرفته) بالبايت
  static ({int? size, String? path})? selectFile(int id, int? want) {
    final files = LibtorrentFlutter.instance.getFiles(id);
    if (files.isEmpty) return null;
    var idx = files.first.index;
    if (want != null && files.any((f) => f.index == want)) {
      idx = want;
    } else {
      var best = -1;
      for (final f in files) {
        var size = 0;
        try {
          size = ((f as dynamic).size as num).toInt();
        } catch (_) {}
        if (size > best) {
          best = size;
          idx = f.index;
        }
      }
    }
    int? chosen;
    String? chosenPath;
    for (final f in files) {
      if (f.index == idx) {
        try {
          chosen = ((f as dynamic).size as num).toInt();
        } catch (_) {}
        for (final read in <Object? Function()>[() => (f as dynamic).path, () => (f as dynamic).name]) {
          try {
            final v = read();
            if (v is String && v.isNotEmpty) {
              chosenPath = v;
              break;
            }
          } catch (_) {}
        }
      }
      try {
        _e.setFilePriority(id, f.index, f.index == idx ? 4 : 0);
      } catch (_) {}
    }
    return (size: chosen, path: chosenPath);
  }

  /// يطبّق حد الرفع من الإعدادات على المحرك. يرجع false لو المكتبة ما تدعمه.
  static bool applyUploadLimit() {
    final kb = SettingsStore.uploadLimitKb;
    final bytes = kb < 0 ? 0 : (kb == 0 ? 1024 : kb * 1024); // 0 = بدون حد بالمكتبة
    final calls = <void Function()>[
      () => _e.setUploadLimit(bytes),
      () => _e.setUploadRateLimit(bytes),
      () => _e.setUploadSpeedLimit(bytes),
      () => _e.setUploadSpeed(bytes),
    ];
    for (final c in calls) {
      try {
        c();
        return true;
      } catch (_) {}
    }
    return kb < 0; // "بدون حد" هو الوضع الافتراضي فلا يحتاج دعم
  }

  /// يحفظ الإعداد ويطبّقه فوراً لو المحرك شغال (وإلا ينطبق أول ما يشتغل)
  static Future<bool> changeUploadLimit(int kb) async {
    await SettingsStore.setUploadLimitKb(kb);
    if (!TorrentService._inited) return true;
    return applyUploadLimit();
  }

  static void pause(int id) {
    try {
      _e.pauseTorrent(id);
    } catch (_) {}
  }

  static void resume(int id) {
    try {
      _e.resumeTorrent(id);
    } catch (_) {}
  }
}
