import 'package:flutter/material.dart' hide Text;
import 'l10n_widgets.dart';
import 'package:url_launcher/url_launcher.dart';

/// يفتح المتصفح ببحث عن إضافات Stremio اللي يحتاجها التطبيق (كتالوج + مصادر تشغيل + ترجمات)
class AddonSearch {
  static const query = 'Stremio addons catalog streams subtitles manifest.json';

  static Future<void> open(BuildContext context) async {
    var ok = false;
    try {
      ok = await launchUrl(
        Uri.https('www.google.com', '/search', {'q': query}),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {}
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذّر فتح المتصفح')),
      );
    }
  }
}
