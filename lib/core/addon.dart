import 'dart:convert';
import 'package:http/http.dart' as http;
import 'models.dart';

class AddonCatalog {
  final String type;
  final String id;
  final String name;
  final bool requiresExtra; // مثل كتالوجات البحث فقط

  const AddonCatalog({
    required this.type,
    required this.id,
    required this.name,
    required this.requiresExtra,
  });

  factory AddonCatalog.fromJson(Map<String, dynamic> j) {
    final extra = (j['extra'] as List?) ?? const [];
    return AddonCatalog(
      type: j['type']?.toString() ?? '',
      id: j['id']?.toString() ?? '',
      name: (j['name'] ?? j['id'] ?? '').toString(),
      requiresExtra: extra.any((e) => e is Map && e['isRequired'] == true),
    );
  }
}

class AddonManifest {
  final String id;
  final String name;
  final String version;
  final String? description;
  final String manifestUrl;
  final List<AddonCatalog> catalogs;
  final Set<String> resources;

  const AddonManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.manifestUrl,
    required this.catalogs,
    required this.resources,
    this.description,
  });

  String get baseUrl => manifestUrl.replaceFirst(RegExp(r'/manifest\.json$'), '');
  bool get hasStreams => resources.contains('stream');
  bool get hasSubtitles => resources.contains('subtitles');

  factory AddonManifest.fromJson(Map<String, dynamic> j, String manifestUrl) {
    final res = <String>{};
    for (final r in (j['resources'] as List? ?? const [])) {
      if (r is String) {
        res.add(r);
      } else if (r is Map && r['name'] != null) {
        res.add(r['name'].toString());
      }
    }
    return AddonManifest(
      id: j['id']?.toString() ?? '',
      name: j['name']?.toString() ?? 'Addon',
      version: j['version']?.toString() ?? '',
      description: j['description']?.toString(),
      manifestUrl: manifestUrl,
      catalogs: [
        for (final c in (j['catalogs'] as List? ?? const []))
          if (c is Map<String, dynamic>) AddonCatalog.fromJson(c)
      ],
      resources: res,
    );
  }
}

class AddonClient {
  /// يحوّل stremio:// إلى https:// ويضمن أن الرابط ينتهي بـ manifest.json
  static String normalize(String input) {
    var u = input.trim().replaceFirst('stremio://', 'https://');
    if (!u.endsWith('/manifest.json')) {
      u = u.endsWith('/') ? '${u}manifest.json' : '$u/manifest.json';
    }
    return u;
  }

  static Future<Map<String, dynamic>> _getJson(String url) async {
    final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
  }

  static Future<AddonManifest> fetchManifest(String input) async {
    final url = normalize(input);
    return AddonManifest.fromJson(await _getJson(url), url);
  }

  /// GET {base}/catalog/{type}/{id}[/skip=N].json
  static Future<List<MetaItem>> catalog(AddonManifest m, AddonCatalog c, {int skip = 0}) async {
    final path = skip > 0 ? '${c.id}/skip=$skip' : c.id;
    final j = await _getJson('${m.baseUrl}/catalog/${c.type}/$path.json');
    return [
      for (final x in (j['metas'] as List? ?? const []))
        if (x is Map<String, dynamic>) MetaItem.fromStremio(x)
    ];
  }

  /// GET {base}/stream/{type}/{id}.json
  /// id: فيلم = tt1234567 ، مسلسل = tt1234567:الموسم:الحلقة
  static Future<List<StreamItem>> streams(AddonManifest m, String type, String id) async {
    final j = await _getJson('${m.baseUrl}/stream/$type/$id.json');
    return [
      for (final x in (j['streams'] as List? ?? const []))
        if (x is Map<String, dynamic>) StreamItem.fromJson(x)
    ];
  }

  /// GET {base}/subtitles/{type}/{id}.json  ->  {subtitles:[{id,url,lang}]}
  static Future<List<SubtitleItem>> subtitles(AddonManifest m, String type, String id) async {
    final j = await _getJson('${m.baseUrl}/subtitles/$type/$id.json');
    return [
      for (final x in (j['subtitles'] as List? ?? const []))
        if (x is Map<String, dynamic> && x['url'] != null)
          SubtitleItem(
            url: x['url'].toString(),
            lang: (x['lang'] ?? '').toString(),
            addon: m.name,
          )
    ];
  }
}
