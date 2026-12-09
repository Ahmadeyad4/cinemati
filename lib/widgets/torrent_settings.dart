import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import '../core/settings_store.dart';
import '../core/torrent_service.dart';

const _uploadOptions = <(int, String)>[
  (-1, 'بدون حد'),
  (500, '500 KB/s'),
  (200, '200 KB/s'),
  (50, '50 KB/s'),
  (0, 'أدنى حد (تقريباً إيقاف الرفع)'),
];

/// نص الخيار الحالي لحد الرفع
String uploadLimitLabel() {
  final cur = SettingsStore.uploadLimitKb;
  return _uploadOptions.firstWhere((o) => o.$1 == cur, orElse: () => _uploadOptions.first).$2;
}

/// اختيار سرعة الرفع للتورنت
Future<void> showUploadLimitDialog(BuildContext context) async {
  final current = SettingsStore.uploadLimitKb;
  final picked = await showDialog<int>(
    context: context,
    builder: (c) => SimpleDialog(
      title: const Text('سرعة رفع التورنت'),
      children: [
        for (final o in _uploadOptions)
          ListTile(
            title: Text(o.$2),
            trailing: o.$1 == current ? const Icon(Icons.check) : null,
            onTap: () => Navigator.pop(c, o.$1),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
          child: Text(
            'التورنت يحتاج رفع بسيط أثناء التنزيل، فلو خليته على أدنى حد ممكن ينزل أبطأ. '
            'بعد اكتمال التنزيل يتوقف الرفع تلقائياً.',
            style: Theme.of(c).textTheme.bodySmall,
          ),
        ),
      ],
    ),
  );
  if (picked == null) return;
  final ok = await TorrentDownloader.changeUploadLimit(picked);
  if (context.mounted && !ok) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('انحفظ الإعداد، لكن نسخة مكتبة التورنت ما تدعم تحديد سرعة الرفع')),
    );
  }
}

/// تنبيه أول مرة عن مشاركة التورنت. يرجع false لو المستخدم ألغى.
Future<bool> confirmTorrentNotice(BuildContext context) async {
  if (SettingsStore.torrentNoticeSeen) return true;
  final r = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (c) => AlertDialog(
      title: const Text('تنبيه عن التورنت'),
      content: const Text(
        'التورنت يشتغل بالمشاركة: أثناء المشاهدة أو التنزيل جهازك يرفع أجزاء من الملف '
        'لمستخدمين ثانيين، وعنوان الـ IP حقك يكون ظاهر لهم.\n\n'
        'تقدر تحدد سرعة الرفع أو تنزلها لأدنى حد. بعد اكتمال التنزيل يتوقف الرفع تلقائياً.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, 'cancel'), child: const Text('إلغاء')),
        TextButton(onPressed: () => Navigator.pop(c, 'limit'), child: const Text('تحديد الرفع')),
        FilledButton(onPressed: () => Navigator.pop(c, 'ok'), child: const Text('موافق')),
      ],
    ),
  );
  if (r == null || r == 'cancel') return false;
  await SettingsStore.setTorrentNoticeSeen();
  if (r == 'limit' && context.mounted) await showUploadLimitDialog(context);
  return true;
}
