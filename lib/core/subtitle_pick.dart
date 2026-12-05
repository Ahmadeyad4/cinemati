import 'models.dart';

class SubtitleGroups {
  final List<SubtitleItem> arabic;
  final List<SubtitleItem> english;
  final List<SubtitleItem> other;
  const SubtitleGroups(this.arabic, this.english, this.other);
}

/// ترتيب الترجمات وتقسيمها حسب اللغة، واختيار الأنسب تلقائياً
class SubtitlePick {
  /// يوحّد رموز اللغات: ara / eng أو الرمز نفسه، وفاضي لو مجهولة
  static String normLang(String? l) {
    final s = (l ?? '').trim().toLowerCase();
    if (s.isEmpty) return '';
    if (s == 'ara' || s == 'ar' || s == 'arb' || s.startsWith('ar-') || s.startsWith('ar_') || s.contains('arab')) {
      return 'ara';
    }
    if (s == 'eng' || s == 'en' || s.startsWith('en-') || s.startsWith('en_') || s.contains('english')) {
      return 'eng';
    }
    return s;
  }

  static String langName(String code) {
    switch (code) {
      case 'ara':
        return 'العربية';
      case 'eng':
        return 'الإنجليزية';
      default:
        return code.toUpperCase();
    }
  }

  /// هل مسار مدمج يطابق اللغة المفضلة؟ (يعتمد على الاسم لو اللغة غير مكتوبة)
  static bool matchesTrack(String? language, String? title, String pref) {
    final n = normLang(language);
    if (n.isNotEmpty) return n == pref;
    final t = (title ?? '').toLowerCase();
    if (pref == 'ara') return t.contains('arab') || t.contains('عرب');
    if (pref == 'eng') return t.contains('eng');
    return false;
  }

  /// يشيل المكرر (نفس الرابط) ويقسّم حسب اللغة بحد أقصى لكل مجموعة
  static SubtitleGroups group(List<SubtitleItem> all, {int perLang = 6, int otherMax = 20}) {
    final seen = <String>{};
    final ar = <SubtitleItem>[], en = <SubtitleItem>[], ot = <SubtitleItem>[];
    for (final s in all) {
      if (!seen.add(s.url)) continue;
      final n = normLang(s.lang);
      if (n == 'ara') {
        if (ar.length < perLang) ar.add(s);
      } else if (n == 'eng') {
        if (en.length < perLang) en.add(s);
      } else if (ot.length < otherMax) {
        ot.add(s);
      }
    }
    return SubtitleGroups(ar, en, ot);
  }

  /// الترجمات الخارجية للغة معيّنة، الأنسب أول
  static List<SubtitleItem> forLang(List<SubtitleItem> all, String code) {
    final g = group(all);
    if (code == 'ara') return g.arabic;
    if (code == 'eng') return g.english;
    return all.where((s) => normLang(s.lang) == code).toList();
  }

  /// أسماء بدون أرقام عشوائية: لو تكرر نفس الاسم نضيف (2) (3) فقط
  static Map<String, String> labels(List<SubtitleItem> items) {
    final total = <String, int>{};
    for (final s in items) {
      total[s.label] = (total[s.label] ?? 0) + 1;
    }
    final seen = <String, int>{};
    final out = <String, String>{};
    for (final s in items) {
      final n = (seen[s.label] ?? 0) + 1;
      seen[s.label] = n;
      out[s.url] = total[s.label]! > 1 ? '${s.label} ($n)' : s.label;
    }
    return out;
  }
}
