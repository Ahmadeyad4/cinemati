import 'dart:convert';
import 'package:http/http.dart' as http;

class DirectoryEntry {
  final String name;
  final String description;
  final String url;
  final List<String> tags; // catalog | subtitles | streams

  const DirectoryEntry({
    required this.name,
    required this.description,
    required this.url,
    this.tags = const [],
  });

  factory DirectoryEntry.fromJson(Map<String, dynamic> j) => DirectoryEntry(
        name: j['name']?.toString() ?? '',
        description: j['description']?.toString() ?? '',
        url: j['url']?.toString() ?? '',
        tags: [for (final t in (j['tags'] as List? ?? const [])) t.toString()],
      );
}

/// قائمة الإضافات المقترحة.
/// تقدر تستضيف ملف JSON على GitHub وتحدّثه بدون ما تصدر نسخة جديدة من التطبيق:
///   --dart-define=ADDON_DIRECTORY_URL=https://raw.githubusercontent.com/.../addons.json
/// الصيغة: {"addons":[{"name":"..","description":"..","url":"https://.../manifest.json","tags":["subtitles"]}]}
/// إذا ما انحدد رابط أو فشل التحميل، نستخدم القائمة الداخلية.
class AddonDirectory {
  static const _remote = String.fromEnvironment('ADDON_DIRECTORY_URL');

  static const builtIn = [
    DirectoryEntry(
      name: 'Cinemeta',
      description: 'الكتالوج الرسمي من ستريميو: قوائم أفلام ومسلسلات مع معلوماتها.',
      url: 'https://v3-cinemeta.strem.io/manifest.json',
      tags: ['catalog'],
    ),
    DirectoryEntry(
      name: 'OpenSubtitles',
      description: 'ترجمات لمعظم الأفلام والمسلسلات بعدة لغات منها العربي.',
      url: 'https://opensubtitles-v3.strem.io/manifest.json',
      tags: ['subtitles'],
    ),
    DirectoryEntry(
      name: 'Public Domain Movies',
      description: 'إضافة رسمية من ستريميو: أفلام الملك العام عن طريق التورنت. مناسبة لتجربة التورنت.',
      url: 'https://caching.stremio.net/publicdomainmovies.now.sh/manifest.json',
      tags: ['streams'],
    ),
  ];

  static Future<List<DirectoryEntry>> load() async {
    if (_remote.isEmpty) return builtIn;
    try {
      final r = await http.get(Uri.parse(_remote)).timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
        final list = [
          for (final x in (j['addons'] as List? ?? const []))
            if (x is Map<String, dynamic>) DirectoryEntry.fromJson(x)
        ].where((e) => e.url.isNotEmpty && e.name.isNotEmpty).toList();
        if (list.isNotEmpty) return list;
      }
    } catch (_) {}
    return builtIn;
  }
}
