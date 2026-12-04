import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;

class SubtitleCue {
  final Duration start;
  final Duration end;
  final String text;
  const SubtitleCue(this.start, this.end, this.text);
}

/// يقرأ ملفات srt و vtt بنفسه (للترجمة الثانية)، ويتعامل مع الترميزات العربية القديمة
class SubtitleLoader {
  static Future<List<SubtitleCue>> load({String? url, String? path}) async {
    List<int> bytes;
    if (url != null) {
      final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
      bytes = r.bodyBytes;
    } else if (path != null) {
      bytes = await File(path).readAsBytes();
    } else {
      return [];
    }
    return parse(_decode(bytes));
  }

  // windows-1256 (0x80..0xFF)
  static const _cp1256 = <int>[
    0x20AC, 0x067E, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0679, 0x2039, 0x0152, 0x0686, 0x0698, 0x0688,
    0x06AF, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x06A9, 0x2122, 0x0691, 0x203A, 0x0153, 0x200C, 0x200D, 0x06BA,
    0x00A0, 0x060C, 0x00A2, 0x00A3, 0x00A4, 0x00A5, 0x00A6, 0x00A7, 0x00A8, 0x00A9, 0x06BE, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x00AF,
    0x00B0, 0x00B1, 0x00B2, 0x00B3, 0x00B4, 0x00B5, 0x00B6, 0x00B7, 0x00B8, 0x00B9, 0x061B, 0x00BB, 0x00BC, 0x00BD, 0x00BE, 0x061F,
    0x06C1, 0x0621, 0x0622, 0x0623, 0x0624, 0x0625, 0x0626, 0x0627, 0x0628, 0x0629, 0x062A, 0x062B, 0x062C, 0x062D, 0x062E, 0x062F,
    0x0630, 0x0631, 0x0632, 0x0633, 0x0634, 0x0635, 0x0636, 0x00D7, 0x0637, 0x0638, 0x0639, 0x063A, 0x0640, 0x0641, 0x0642, 0x0643,
    0x00E0, 0x0644, 0x00E2, 0x0645, 0x0646, 0x0647, 0x0648, 0x00E7, 0x00E8, 0x00E9, 0x00EA, 0x00EB, 0x0649, 0x064A, 0x00EE, 0x00EF,
    0x064B, 0x064C, 0x064D, 0x064E, 0x00F4, 0x064F, 0x0650, 0x00F7, 0x0651, 0x00F9, 0x0652, 0x00FB, 0x00FC, 0x200E, 0x200F, 0x06D2,
  ];

  static String _utf16(List<int> b, {required bool le}) {
    final units = <int>[];
    for (var i = 2; i + 1 < b.length; i += 2) {
      units.add(le ? (b[i] | (b[i + 1] << 8)) : ((b[i] << 8) | b[i + 1]));
    }
    return String.fromCharCodes(units);
  }

  static String _decode(List<int> b) {
    if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) return _utf16(b, le: true);
    if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) return _utf16(b, le: false);
    final bytes = (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) ? b.sublist(3) : b;
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return String.fromCharCodes(bytes.map((x) => x < 0x80 ? x : _cp1256[x - 0x80]));
    }
  }

  static final _time = RegExp(r'(?:(\d+):)?(\d{1,2}):(\d{2})[,.](\d{1,3})');

  static Duration? _parseTime(String s) {
    final m = _time.firstMatch(s);
    if (m == null) return null;
    return Duration(
      hours: int.tryParse(m.group(1) ?? '0') ?? 0,
      minutes: int.parse(m.group(2)!),
      seconds: int.parse(m.group(3)!),
      milliseconds: int.parse(m.group(4)!.padRight(3, '0')),
    );
  }

  static List<SubtitleCue> parse(String content) {
    final text = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceFirst('\uFEFF', '');
    final cues = <SubtitleCue>[];
    for (final block in text.split(RegExp(r'\n[ \t]*\n'))) {
      final lines = block.split('\n');
      final ti = lines.indexWhere((l) => l.contains('-->'));
      if (ti < 0) continue;
      final parts = lines[ti].split('-->');
      if (parts.length < 2) continue;
      final a = _parseTime(parts[0]);
      final b = _parseTime(parts[1]);
      if (a == null || b == null) continue;
      final body = lines
          .skip(ti + 1)
          .join('\n')
          .replaceAll(RegExp(r'<[^>]+>'), '') // وسوم html مثل <i>
          .replaceAll(RegExp(r'\{[^}]*\}'), '') // وسوم ass مثل {\an8}
          .trim();
      if (body.isEmpty) continue;
      cues.add(SubtitleCue(a, b, body));
    }
    cues.sort((x, y) => x.start.compareTo(y.start));
    return cues;
  }

  /// النص الظاهر بالوقت t (بحث ثنائي)
  static String textAt(List<SubtitleCue> cues, Duration t) {
    var lo = 0, hi = cues.length - 1, idx = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (cues[mid].start <= t) {
        idx = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    for (var i = idx; i >= 0 && i > idx - 3; i--) {
      if (cues[i].end >= t) return cues[i].text;
    }
    return '';
  }
}
