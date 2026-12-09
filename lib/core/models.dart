/// عنصر فيلم/مسلسل (من TMDB أو من كتالوج إضافة ستريميو)
class MetaItem {
  final String id;
  final String type; // movie | series
  final String name;
  final String? poster;
  final String? background;
  final String? description;
  final String? year;
  final double? rating; // تقييم 0..10 (TMDB أو IMDb من الإضافة)
  final bool isTmdb; // true = الـ id هو معرّف TMDB
  final String? lang; // لغة TMDB اللي جاء بها الاسم والوصف (null = غير معروفة: مخزّن أو من إضافة)

  const MetaItem({
    required this.id,
    required this.type,
    required this.name,
    this.poster,
    this.background,
    this.description,
    this.year,
    this.rating,
    this.isTmdb = false,
    this.lang,
  });

  /// نسخة بالاسم والوصف بلغة معيّنة (الباقي نفسه)
  MetaItem withText({required String name, String? description, required String lang}) => MetaItem(
        id: id,
        type: type,
        name: name,
        poster: poster,
        background: background,
        description: description,
        year: year,
        rating: rating,
        isTmdb: isTmdb,
        lang: lang,
      );

  factory MetaItem.fromStremio(Map<String, dynamic> j) => MetaItem(
        id: j['id']?.toString() ?? '',
        type: j['type']?.toString() ?? 'movie',
        name: j['name']?.toString() ?? '',
        poster: j['poster']?.toString(),
        background: j['background']?.toString(),
        description: j['description']?.toString(),
        year: (j['releaseInfo'] ?? j['year'])?.toString(),
        rating: double.tryParse(j['imdbRating']?.toString() ?? ''),
      );
}

/// مصدر تشغيل راجع من إضافة (/stream)
class StreamItem {
  final String? name;
  final String? title;
  final String? url; // رابط مباشر
  final String? infoHash; // تورنت
  final int? fileIdx; // رقم الملف داخل التورنت (اختياري)
  final List<String> sources; // tracker:udp://...  و  dht:...
  final String? externalUrl;

  const StreamItem({
    this.name,
    this.title,
    this.url,
    this.infoHash,
    this.fileIdx,
    this.sources = const [],
    this.externalUrl,
  });

  bool get isDirect => url != null;
  bool get isTorrent => url == null && infoHash != null;

  factory StreamItem.fromJson(Map<String, dynamic> j) => StreamItem(
        name: j['name']?.toString(),
        title: (j['title'] ?? j['description'])?.toString(),
        url: j['url']?.toString(),
        infoHash: j['infoHash']?.toString(),
        fileIdx: j['fileIdx'] is num ? (j['fileIdx'] as num).toInt() : int.tryParse('${j['fileIdx'] ?? ''}'),
        sources: [for (final x in (j['sources'] as List? ?? const [])) x.toString()],
        externalUrl: j['externalUrl']?.toString(),
      );
}

class SeasonInfo {
  final int number;
  final String name;
  final int episodeCount;
  const SeasonInfo({required this.number, required this.name, required this.episodeCount});
}

class Episode {
  final int season;
  final int number;
  final String name;
  final String? overview;
  final String? still;
  const Episode({
    required this.season,
    required this.number,
    required this.name,
    this.overview,
    this.still,
  });
}

/// ترجمة خارجية راجعة من إضافة (/subtitles)
class SubtitleItem {
  final String url;
  final String lang; // غالباً ISO 639-2 مثل ara / eng
  final String addon;
  const SubtitleItem({required this.url, required this.lang, required this.addon});

  bool get isArabic => const ['ara', 'ar', 'arb', 'arabic'].contains(lang.toLowerCase());

  String get label {
    const names = {
      'ara': 'عربي', 'ar': 'عربي', 'arb': 'عربي', 'arabic': 'عربي',
      'eng': 'إنجليزي', 'en': 'إنجليزي', 'fre': 'فرنسي', 'fra': 'فرنسي',
      'tur': 'تركي', 'per': 'فارسي', 'fas': 'فارسي', 'spa': 'إسباني',
      'ger': 'ألماني', 'deu': 'ألماني', 'kur': 'كردي',
    };
    final n = names[lang.toLowerCase()] ?? (lang.isEmpty ? 'غير معروف' : lang.toUpperCase());
    return '$n • $addon';
  }
}

/// سلسلة أفلام (أجزاء مرتبطة) من TMDB
class MovieCollection {
  final String name;
  final List<MetaItem> parts; // مرتبة حسب تاريخ الإصدار
  const MovieCollection({required this.name, required this.parts});
}

/// ممثل ضمن طاقم فيلم/مسلسل
class CastMember {
  final String id;
  final String name;
  final String? character;
  final String? profile;
  const CastMember({required this.id, required this.name, this.character, this.profile});
}

/// بيانات ممثل (صفحة الممثل)
class PersonInfo {
  final String id;
  final String name;
  final String? profile;
  final String? biography;
  final String? birthday;
  final String? place;
  const PersonInfo({required this.id, required this.name, this.profile, this.biography, this.birthday, this.place});
}

/// أعمال الممثل مقسّمة إلى أفلام ومسلسلات
class PersonCredits {
  final List<MetaItem> movies;
  final List<MetaItem> series;
  const PersonCredits({this.movies = const [], this.series = const []});
}
