import 'dart:async';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:nsfw_detector_flutter/nsfw_detector_flutter.dart';
import 'skip_store.dart';

/// فحص تلقائي: نشغّل الفيديو بمشغّل مخفي، نقفز كل بضع ثوان، نلتقط لقطة
/// ونعرضها على نموذج NSFW (يشتغل على الجهاز بدون إنترنت).
/// يكشف الجنس/العري فقط (مو العنف). أدق وأسرع على الملفات المنزّلة.
class AutoScan {
  static bool _cancel = false;
  static bool running = false;
  static bool lastCancelled = false; // هل آخر فحص انلغى قبل ما يكتمل؟
  static void cancel() => _cancel = true;

  static Future<List<SkipRange>> run({
    required String url,
    Duration step = const Duration(seconds: 3),
    double threshold = 0.6,
    void Function(double progress)? onProgress,
  }) async {
    if (running) return [];
    running = true;
    _cancel = false;
    final player = Player();
    // الـ controller ضروري حتى يطلع إطار نلتقطه
    // ignore: unused_local_variable
    final controller = VideoController(player);
    final hits = <({int ms, double score})>[];
    try {
      await NsfwDetector.initialize();
      try {
        final r = (player.platform as dynamic).setProperty('hr-seek', 'yes');
        if (r is Future) await r;
      } catch (_) {}
      await player.open(Media(url), play: false);
      final total = await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 40));

      for (var t = Duration.zero; t < total && !_cancel; t += step) {
        await player.seek(t);
        await Future.delayed(const Duration(milliseconds: 250)); // ننتظر يتحدث الإطار
        final bytes = await player.screenshot(format: 'image/jpeg');
        if (bytes != null && bytes.isNotEmpty) {
          final res = await NsfwDetector.instance.detectNSFWFromBytes(bytes);
          if (res != null && res.score >= threshold) {
            hits.add((ms: t.inMilliseconds, score: res.score));
          }
        }
        onProgress?.call(t.inMilliseconds / total.inMilliseconds);
      }
      lastCancelled = _cancel;
      onProgress?.call(1);
    } finally {
      running = false;
      try {
        await player.dispose();
      } catch (_) {}
    }
    return _toRanges(hits, step.inMilliseconds);
  }

  /// نجمع اللقطات المتقاربة بمشهد واحد، ونتجاهل اللقطة المنفردة الضعيفة (غالباً خطأ)
  static List<SkipRange> _toRanges(List<({int ms, double score})> hits, int stepMs) {
    if (hits.isEmpty) return [];
    const pad = 3000; // هامش قبل وبعد
    const gap = 8000; // نفس المشهد لو الفاصل أقل من هذا
    final out = <SkipRange>[];
    var start = hits.first.ms, last = hits.first.ms, n = 1;
    var best = hits.first.score;
    void flush() {
      if (n >= 2 || best >= 0.9) {
        out.add(SkipRange((start - pad).clamp(0, start).toInt(), last + stepMs + pad, 'sex', 'auto'));
      }
    }

    for (final h in hits.skip(1)) {
      if (h.ms - last <= gap) {
        last = h.ms;
        n++;
        if (h.score > best) best = h.score;
      } else {
        flush();
        start = last = h.ms;
        n = 1;
        best = h.score;
      }
    }
    flush();
    return out;
  }
}
