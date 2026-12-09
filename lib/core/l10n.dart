import 'dart:ui' show TextDirection;
import 'package:flutter/foundation.dart';
import 'l10n_data.dart';
import 'settings_store.dart';

/// نظام اللغات. نصوص التطبيق مكتوبة بالعربي بالكود، وهذا الملف يترجمها وقت العرض
/// من جدول [kTranslations] (المفتاح = النص العربي الأصلي).
///
/// لإضافة لغة جديدة:
///  1) أضف رمزها لـ [codes] واسمها لـ [names]
///  2) أضف عمودها لكل مدخل بـ l10n_data.dart (وزِد [_col])
///  3) حدّد اتجاهها في [rtl] ولغة TMDB في [tmdbLang]
class L10n {
  static const codes = ['ar', 'en', 'ckb', 'tr', 'fr'];
  static const names = {
    'ar': 'العربية',
    'en': 'English',
    'ckb': 'کوردی (سۆرانی)',
    'tr': 'Türkçe',
    'fr': 'Français',
  };

  /// رقم العمود بجدول الترجمات لكل لغة (العربية هي الأصل فبدون ترجمة)
  static const _col = {'en': 0, 'ckb': 1, 'tr': 2, 'fr': 3};

  static final ValueNotifier<String> notifier = ValueNotifier('ar');
  static String get lang => notifier.value;

  static void init() {
    final s = SettingsStore.appLang;
    notifier.value = codes.contains(s) ? s : 'ar';
  }

  static Future<void> set(String code) async {
    if (!codes.contains(code) || code == lang) return;
    await SettingsStore.setAppLang(code);
    _memo.clear();
    notifier.value = code;
  }

  /// العربية والكردية السورانية تُكتب من اليمين لليسار
  static bool get rtl => lang == 'ar' || lang == 'ckb';
  static TextDirection get dir => rtl ? TextDirection.rtl : TextDirection.ltr;

  /// لغة بيانات TMDB (عناوين، ملخصات، تصنيفات). السورانية قليلة المحتوى بـ TMDB فنستخدم العربية.
  static String get tmdbLang {
    switch (lang) {
      case 'en':
        return 'en-US';
      case 'tr':
        return 'tr-TR';
      case 'fr':
        return 'fr-FR';
      default:
        return 'ar';
    }
  }

  // ---------------- المحرك ----------------

  static final Map<String, String> _memo = {};
  static bool _built = false;
  static final Map<String, List<String>> _exact = {};
  static final List<_Tpl> _anchored = []; // قوالب فيها {n}: مطابقة للنص كاملاً
  static final List<_Tpl> _inside = []; // مطابقة داخل نص أطول (رسائل الأخطاء مثلاً)
  static final _ph = RegExp(r'\{(\d+)\}');

  static bool _hasAr(String s) {
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c >= 0x0600 && c <= 0x06FF) return true;
    }
    return false;
  }

  static int _arCount(String s) {
    var n = 0;
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c >= 0x0600 && c <= 0x06FF) n++;
    }
    return n;
  }

  static void _build() {
    if (_built) return;
    _built = true;
    kTranslations.forEach((key, out) {
      final lits = key.split(_ph);
      if (lits.length == 1) {
        _exact[key] = out;
        if (_arCount(key) >= 10 || key.startsWith(' ')) _inside.add(_Tpl(key, null, null, out, key.length));
        return;
      }
      final body = StringBuffer();
      for (var i = 0; i < lits.length; i++) {
        body.write(RegExp.escape(lits[i]));
        if (i < lits.length - 1) body.write(i == lits.length - 2 && lits[i + 1].isEmpty ? '(.+)' : '(.+?)');
      }
      final lit = lits.join();
      final anchored = RegExp('^$body\$', dotAll: true);
      _anchored.add(_Tpl(key, anchored, null, out, lit.length));
      if (_arCount(lit) >= 10 || key.startsWith(' ')) {
        _inside.add(_Tpl(key, null, RegExp(body.toString(), dotAll: true), out, lit.length));
      }
    });
    int byLen(_Tpl a, _Tpl b) => b.len.compareTo(a.len);
    _anchored.sort(byLen);
    _inside.sort(byLen);
  }

  /// يترجم نصاً (عربي الأصل) للغة الحالية. النص بدون عربي أو بلغة التطبيق العربية يرجع كما هو.
  static String tr(String s) {
    if (s.isEmpty || lang == 'ar') return s;
    final hit = _memo[s];
    if (hit != null) return hit;
    final r = _translate(s);
    if (_memo.length > 3000) _memo.clear();
    _memo[s] = r;
    return r;
  }

  static String _render(_Tpl t, Match m) {
    final out = t.out[_col[lang]!];
    return out.replaceAllMapped(_ph, (x) {
      final i = int.parse(x.group(1)!) + 1;
      if (i > m.groupCount) return '';
      final g = m.group(i) ?? '';
      return g.contains('\uE000') ? g : _translate(g);
    });
  }

  static String _translate(String s) {
    if (!_hasAr(s)) return s;
    _build();
    final col = _col[lang]!;
    final ex = _exact[s];
    if (ex != null) return ex[col];
    for (final t in _anchored) {
      final m = t.anchored!.firstMatch(s);
      if (m != null) return _render(t, m);
    }
    // مطابقة داخل نص أطول: كل مقطع مترجَم نستبدله برمز مؤقت حتى ما يُترجم مرتين
    final slots = <String>[];
    var work = s;
    for (final t in _inside) {
      if (t.inside == null) {
        if (!work.contains(t.key)) continue;
        work = work.replaceAll(t.key, _slot(slots, t.out[col]));
      } else {
        work = work.replaceAllMapped(t.inside!, (m) => _slot(slots, _render(t, m)));
      }
    }
    if (slots.isEmpty) return s;
    final back = RegExp('\uE000(\\d+)\uE001');
    for (var guard = 0; guard < 5 && work.contains('\uE000'); guard++) {
      work = work.replaceAllMapped(back, (m) => slots[int.parse(m.group(1)!)]);
    }
    return work;
  }

  static String _slot(List<String> slots, String v) {
    slots.add(v);
    return '\uE000${slots.length - 1}\uE001';
  }
}

class _Tpl {
  final String key;
  final RegExp? anchored;
  final RegExp? inside;
  final List<String> out;
  final int len;
  _Tpl(this.key, this.anchored, this.inside, this.out, this.len);
}

/// اختصار للترجمة: tr('نص عربي')
String tr(String s) => L10n.tr(s);
