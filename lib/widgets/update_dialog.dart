import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import '../core/settings_store.dart';
import '../core/update_notifier.dart';
import '../core/updater.dart';

void _snack(BuildContext context, String msg) {
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg)));
}

/// يفحص التحديث ويعرضه. [manual] = المستخدم ضغط الزر (يعرض النتيجة حتى لو ما كو تحديث).
Future<void> checkForUpdate(BuildContext context, {bool manual = false}) async {
  UpdateInfo? info;
  try {
    info = await Updater.check();
  } catch (e) {
    if (manual && context.mounted) _snack(context, 'تعذر التحقق من التحديث: $e');
    return;
  }
  if (!context.mounted) return;
  if (info == null) {
    if (manual) {
      _snack(
        context,
        Updater.configured
            ? 'أنت على آخر نسخة (${Updater.appVersion})'
            : 'التحديث التلقائي غير مفعّل بهذي النسخة',
      );
    }
    return;
  }
  UpdateNotifier.markSeen(info.version); // شافها بالتطبيق: ما نرسل إشعار عنها
  if (!manual && SettingsStore.skippedVersion == info.version) return;

  final size = info.size == null ? '' : ' • ${(info.size! / 1048576).toStringAsFixed(0)} MB';
  final choice = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (c) => AlertDialog(
      title: Text('تحديث جديد ${info!.version}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('نسختك الحالية: ${Updater.appVersion}$size'),
            if (info.notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(info.notes),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, 'skip'), child: const Text('تخطي هذه النسخة')),
        TextButton(onPressed: () => Navigator.pop(c, 'later'), child: const Text('لاحقاً')),
        FilledButton(onPressed: () => Navigator.pop(c, 'go'), child: const Text('تحديث الآن')),
      ],
    ),
  );
  if (choice == 'skip') {
    await SettingsStore.setSkippedVersion(info.version);
    return;
  }
  if (choice != 'go' || !context.mounted) return;
  await _runInstall(context, info);
}

Future<void> _runInstall(BuildContext context, UpdateInfo info) async {
  final dl = UpdateDownload(info);
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('تحميل التحديث'),
        content: ValueListenableBuilder<double?>(
          valueListenable: dl.progress,
          builder: (_, p, __) => ValueListenableBuilder<String>(
            valueListenable: dl.status,
            builder: (_, st, __) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(value: p),
                const SizedBox(height: 12),
                Text(p == null ? st : '${(p * 100).round()}% • $st'),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: dl.cancel, child: const Text('إيقاف')),
          ValueListenableBuilder<bool>(
            valueListenable: dl.paused,
            builder: (_, paused, __) => FilledButton.icon(
              onPressed: paused ? dl.resume : dl.pause,
              icon: Icon(paused ? Icons.play_arrow : Icons.pause),
              label: Text(paused ? 'استمرار' : 'إيقاف مؤقت'),
            ),
          ),
        ],
      ),
    ),
  );
  final err = await dl.run();
  if (!context.mounted) return;
  Navigator.pop(context); // يسكّر حوار التقدم
  if (err == 'cancelled') {
    _snack(context, 'تم إيقاف التحميل. المرة الجاية يكمل من نفس المكان');
  } else if (err != null) {
    _snack(context, err);
  }
}
