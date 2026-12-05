import 'dart:async';
import 'dart:io';
import 'auto_scan.dart';
import 'foreground_service.dart';
import 'settings_store.dart';
import 'skip_store.dart';

/// طابور فحص المشاهد بعد اكتمال التنزيل: فيلم واحد كل مرة، وينتظر لو المستخدم يشاهد شي.
class ScanQueue {
  static final List<({String videoId, String path})> _q = [];
  static bool _busy = false;

  /// عدد شاشات المشغّل المفتوحة (ما نفحص أثناء المشاهدة حتى ما يتقطع الفيديو)
  static int playersOpen = 0;

  static void enqueue(String videoId, String path) {
    if (!SettingsStore.autoScanAfterDownload) return;
    if (SkipStore.wasScanned(videoId)) return;
    if (_q.any((e) => e.videoId == videoId)) return;
    _q.add((videoId: videoId, path: path));
    _run();
  }

  static Future<void> _run() async {
    if (_busy) return;
    _busy = true;
    try {
      while (_q.isNotEmpty) {
        // ننتظر لين يخلص المستخدم من المشاهدة أو من فحص يدوي
        while (playersOpen > 0 || AutoScan.running) {
          await Future.delayed(const Duration(seconds: 20));
        }
        final job = _q.removeAt(0);
        if (!await File(job.path).exists()) continue;
        try {
          var lastPct = -1;
          await DownloadForeground.startScan('جاري فحص مشاهد الفيلم...');
          final found = await AutoScan.run(
            url: job.path,
            onProgress: (p) {
              final pct = (p * 100).round();
              if (pct != lastPct && pct % 5 == 0) {
                lastPct = pct;
                DownloadForeground.updateScan('فحص المشاهد $pct%');
              }
            },
          );
          if (AutoScan.lastCancelled) continue; // انلغى: ما نحفظ نتيجة ناقصة
          final all = SkipStore.read(job.videoId).where((r) => r.severity != 'auto').toList()
            ..addAll(found);
          await SkipStore.save(job.videoId, all);
          await SkipStore.markScanned(job.videoId);
        } catch (_) {
          // فشل هذا الفيلم: نكمل للي بعده (ما نعلّمه كمفحوص حتى ينعاد لاحقاً)
        }
      }
    } finally {
      _busy = false;
      await DownloadForeground.endScan();
    }
  }
}
