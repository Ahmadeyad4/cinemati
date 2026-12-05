import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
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

  /// يتغير كل ما تغيرت حالة الفحص (للواجهة)
  static final ValueNotifier<int> changes = ValueNotifier(0);
  static void _notify() => changes.value++;

  static String? _currentId;
  static int _currentPct = 0;

  /// [force]: فحص يدوي من المستخدم، يتجاهل الإعداد وعلامة "انفحص من قبل"
  static void enqueue(String videoId, String path, {bool force = false}) {
    if (!force) {
      if (!SettingsStore.autoScanAfterDownload) return;
      if (SkipStore.wasScanned(videoId)) return;
    }
    if (_currentId == videoId || _q.any((e) => e.videoId == videoId)) return;
    _q.add((videoId: videoId, path: path));
    _notify();
    _run();
  }

  /// نص حالة الفحص لفيلم (للتنزيلات). فارغ لو ما ينطبق.
  static String statusText(String videoId) {
    if (_currentId == videoId) return 'جاري فحص المشاهد $_currentPct%';
    if (_q.any((e) => e.videoId == videoId)) {
      return playersOpen > 0 ? 'بانتظار الفحص (بعد إغلاق المشغّل)' : 'بانتظار الفحص';
    }
    if (SkipStore.wasScanned(videoId)) {
      final n = SkipStore.read(videoId).where((r) => r.severity == 'auto').length;
      return n == 0 ? 'تم الفحص: ما لقيت مشاهد' : 'تم الفحص: $n مشهد';
    }
    return 'لم يُفحص';
  }

  static bool isBusyWith(String videoId) =>
      _currentId == videoId || _q.any((e) => e.videoId == videoId);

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
        if (!await File(job.path).exists()) {
          _notify();
          continue;
        }
        _currentId = job.videoId;
        _currentPct = 0;
        _notify();
        try {
          var lastPct = -1;
          await DownloadForeground.startScan('جاري فحص مشاهد الفيلم...');
          final found = await AutoScan.run(
            url: job.path,
            onProgress: (p) {
              final pct = (p * 100).round();
              if (pct == lastPct) return;
              lastPct = pct;
              _currentPct = pct;
              _notify();
              if (pct % 5 == 0) DownloadForeground.updateScan('فحص المشاهد $pct%');
            },
          );
          if (!AutoScan.lastCancelled) {
            // انلغى: ما نحفظ نتيجة ناقصة
            final all = SkipStore.read(job.videoId).where((r) => r.severity != 'auto').toList()
              ..addAll(found);
            await SkipStore.save(job.videoId, all);
            await SkipStore.markScanned(job.videoId);
          }
        } catch (_) {
          // فشل هذا الفيلم: نكمل للي بعده (ما نعلّمه كمفحوص حتى ينعاد لاحقاً)
        } finally {
          _currentId = null;
          _notify();
        }
      }
    } finally {
      _busy = false;
      await DownloadForeground.endScan();
    }
  }
}
