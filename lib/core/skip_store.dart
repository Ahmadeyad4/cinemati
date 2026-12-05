import 'package:hive_flutter/hive_flutter.dart';

/// مشهد يُتخطى (بالميلي ثانية)
class SkipRange {
  final int startMs;
  final int endMs;
  final String category; // sex | nudity | violence | fear | drugs | manual ...
  final String severity; // low | medium | high
  const SkipRange(this.startMs, this.endMs, this.category, [this.severity = 'high']);

  Map<String, dynamic> toMap() =>
      {'s': startMs, 'e': endMs, 'c': category, 'v': severity};

  factory SkipRange.fromMap(Map m) => SkipRange(
        (m['s'] as num).toInt(),
        (m['e'] as num).toInt(),
        m['c'] as String? ?? 'manual',
        m['v'] as String? ?? 'high',
      );
}

/// أسماء التصنيفات للعرض (التي نسمح باختيارها)
const skipCategoryNames = <String, String>{
  'sex': 'جنس',
  'nudity': 'عري',
  'violence': 'عنف',
  'fear': 'رعب',
  'drugs': 'مخدرات',
};

/// مشاهد التخطي لكل فيلم/حلقة. المفتاح = videoId
class SkipStore {
  static late Box _box;

  static Future<void> init() async {
    _box = await Hive.openBox('skips');
  }

  static List<SkipRange> read(String id) {
    final v = _box.get(id);
    if (v is! List) return [];
    final list = <SkipRange>[];
    for (final m in v) {
      if (m is Map) {
        try {
          list.add(SkipRange.fromMap(m));
        } catch (_) {}
      }
    }
    list.sort((a, b) => a.startMs.compareTo(b.startMs));
    return list;
  }

  /// هل انفحص هذا الفيلم تلقائياً من قبل؟ (حتى لو ما لقينا شي)
  static bool wasScanned(String id) => _box.get('$id#scanned') == true;
  static Future<void> markScanned(String id) => _box.put('$id#scanned', true);
  static Future<void> clearScanned(String id) => _box.delete('$id#scanned');

  static Future<void> save(String id, List<SkipRange> list) =>
      _box.put(id, list.map((e) => e.toMap()).toList());

  /// يقرأ ملف MovieContentFilter (.mcf) — صيغة WebVTT:
  ///   00:10:00.000 --> 00:10:30.000
  ///   sex=high
  /// نتجاهل الألفاظ المحضة (قناة audio فقط)؛ الأهم المشاهد.
  static List<SkipRange> parseMcf(String text) {
    final lines = text.replaceAll('\r', '').split('\n');
    final out = <SkipRange>[];
    final time = RegExp(r'^\s*([\d:.]+)\s*-->\s*([\d:.]+)');
    int? ms(String t) {
      final p = t.split(':');
      if (p.length < 2 || p.length > 3) return null;
      try {
        final sec = double.parse(p.last);
        final min = int.parse(p[p.length - 2]);
        final h = p.length == 3 ? int.parse(p[0]) : 0;
        return ((h * 3600 + min * 60 + sec) * 1000).round();
      } catch (_) {
        return null;
      }
    }

    for (var i = 0; i < lines.length; i++) {
      final m = time.firstMatch(lines[i]);
      if (m == null) continue;
      final s = ms(m.group(1)!), e = ms(m.group(2)!);
      if (s == null || e == null || e <= s) continue;
      for (var j = i + 1; j < lines.length && lines[j].trim().isNotEmpty; j++) {
        final body = lines[j].split('#').first.trim();
        final parts = body.split('=');
        if (parts.length < 2) continue;
        final cat = parts[0].trim().toLowerCase().split('.').first;
        final sev = parts[1].trim().toLowerCase();
        final channel = parts.length > 2 ? parts[2].trim().toLowerCase() : 'both';
        if (channel == 'audio') continue;
        if (!skipCategoryNames.containsKey(cat)) continue;
        out.add(SkipRange(s, e, cat, sev));
      }
    }
    return out;
  }
}
