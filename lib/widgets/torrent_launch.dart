import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import '../core/torrent_service.dart';
import '../screens/player_screen.dart';
import 'torrent_settings.dart';

/// يشغّل تورنت من رابط magnet محفوظ (مثلاً من "متابعة المشاهدة"):
/// يجهز البث المحلي، يفتح المشغّل، وبعد الإغلاق ينظف الملفات المؤقتة.
Future<void> openTorrentPlayer(
  BuildContext context, {
  required String magnet,
  int? fileIdx,
  required String title,
  required String videoId,
  required String type,
  String? poster,
  int? startMs,
}) async {
  if (!await confirmTorrentNotice(context) || !context.mounted) return;
  final status = ValueNotifier<String>('جاري التجهيز...');
  var cancelled = false;
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      content: Row(
        children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 16),
          Expanded(
            child: ValueListenableBuilder<String>(
              valueListenable: status,
              builder: (_, v, __) => Text(v),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            cancelled = true;
            Navigator.pop(context);
          },
          child: const Text('إلغاء'),
        ),
      ],
    ),
  );

  TorrentSession sess;
  try {
    sess = await TorrentService.prepareMagnet(
      magnet,
      fileIdx: fileIdx,
      onStatus: (m) => status.value = m,
      isCancelled: () => cancelled,
    );
  } catch (e) {
    if (cancelled || !context.mounted) return;
    Navigator.pop(context); // يسكّر الحوار
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر تشغيل التورنت: $e')));
    return;
  }
  if (cancelled || !context.mounted) {
    TorrentService.stop(sess.torrentId);
    return;
  }
  Navigator.pop(context); // يسكّر الحوار
  await Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => PlayerScreen(
        url: sess.url,
        title: title,
        videoId: videoId,
        type: type,
        poster: poster,
        startMs: startMs,
        torrentMagnet: magnet,
        torrentFileIdx: fileIdx,
      ),
    ),
  );
  TorrentService.stop(sess.torrentId);
}
