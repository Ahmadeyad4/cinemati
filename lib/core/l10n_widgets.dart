import 'package:flutter/material.dart' as m;
import 'l10n.dart';

export 'l10n.dart' show L10n, tr;

/// بديل لـ Text الخاص بفلتر: نفس الباراميترات لكنه يترجم النص حسب لغة التطبيق وقت العرض.
/// نستورده مع `import 'package:flutter/material.dart' hide Text;` فتشتغل كل نصوص الواجهة
/// (حتى const) بدون تعديل كل سطر.
class Text extends m.StatelessWidget {
  const Text(
    this.data, {
    super.key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.locale,
    this.softWrap,
    this.overflow,
    this.maxLines,
    this.semanticsLabel,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
  });

  final String data;
  final m.TextStyle? style;
  final m.StrutStyle? strutStyle;
  final m.TextAlign? textAlign;
  final m.TextDirection? textDirection;
  final m.Locale? locale;
  final bool? softWrap;
  final m.TextOverflow? overflow;
  final int? maxLines;
  final String? semanticsLabel;
  final m.TextWidthBasis? textWidthBasis;
  final m.TextHeightBehavior? textHeightBehavior;
  final m.Color? selectionColor;

  @override
  m.Widget build(m.BuildContext context) {
    return m.Text(
      L10n.tr(data),
      style: style,
      strutStyle: strutStyle,
      textAlign: textAlign,
      textDirection: textDirection,
      locale: locale,
      softWrap: softWrap,
      overflow: overflow,
      maxLines: maxLines,
      semanticsLabel: semanticsLabel == null ? null : L10n.tr(semanticsLabel!),
      textWidthBasis: textWidthBasis,
      textHeightBehavior: textHeightBehavior,
      selectionColor: selectionColor,
    );
  }
}

/// سهم "التالي": يسار بالواجهات من اليمين لليسار، يمين بغيرها
m.IconData get chevronIcon => L10n.rtl ? m.Icons.chevron_left : m.Icons.chevron_right;

/// نص لا يُترجم (مثلاً أسماء اللغات بلغاتها الأصلية)
m.Widget nativeText(String s, {m.TextStyle? style}) => m.Text(s, style: style);
