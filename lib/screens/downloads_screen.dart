import 'package:background_downloader/background_downloader.dart' show TaskStatus;
import 'package:flutter/material.dart';
import '../core/download_manager.dart';
import '../core/scan_queue.dart';
import '../core/settings_store.dart';
import '../core/skip_store.dart';
import '../widgets/torrent_settings.dart';
import 'player_screen.dart';

class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key});

  String _torrentLine(DownloadRecord r) {
    final parts = <String>['جاري التنزيل ${(r.progress * 100).round()}%'];
    if (r.speed > 0) parts.add(DownloadManager.fmtSpeed(r.speed));
    if (r.etaSec != null) parts.add('باقي ${DownloadManager.fmtEta(r.etaSec!)}');
    final size = r.size;
    if (size != null && size > 0) {
      parts.add('${(size * r.progress / 1048576).round()} / ${(size / 1048576).round()} MB');
    }
    parts.add('${r.peers} مصدر');
    return parts.join(' • ');
  }

  String _statusText(DownloadRecord r) {
    if (r.waitingWifi && !r.isComplete) return 'بانتظار الواي فاي';
    if (r.queued && r.isTorrent && r.taskStatus == TaskStatus.enqueued) return 'بانتظار الدور';
    switch (r.taskStatus) {
      case TaskStatus.enqueued:
        return r.isTorrent ? 'جاري جلب معلومات التورنت... (${r.peers} مصدر)' : 'بالانتظار';
      case TaskStatus.running:
        if (r.isTorrent) return _torrentLine(r);
        return 'جاري التنزيل ${(r.progress * 100).round()}%';
      case TaskStatus.complete:
        final mb = r.size != null && r.size! > 0 ? ' • ${(r.size! / 1048576).round()} MB' : '';
        return 'مكتمل$mb${r.subFilename != null ? (r.subFilename2 != null ? ' • مع ترجمتين' : ' • مع ترجمة') : ''}';
      case TaskStatus.paused:
        return 'متوقف ${(r.progress * 100).round()}%';
      case TaskStatus.waitingToRetry:
        return 'إعادة المحاولة...';
      case TaskStatus.notFound:
        return 'الرابط غير موجود';
      case TaskStatus.canceled:
        return 'ملغي';
      case TaskStatus.failed:
        return 'فشل التنزيل';
    }
  }

  Future<void> _play(BuildContext context, DownloadRecord r) async {
    final dm = DownloadManager.instance;
    final path = await dm.videoPath(r);
    final sub = await dm.subtitlePath(r);
    final sub2 = await dm.subtitlePath2(r);
    if (!context.mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          url: path,
          title: r.title,
          videoId: r.videoId,
          type: r.type,
          subtitlePath: sub,
          subtitlePath2: sub2,
        ),
      ),
    );
  }

  /// مشاهدة تنزيل تورنت لسه ما اكتمل عبر بث محلي، والتنزيل يكمل بالخلفية
  Future<void> _watch(BuildContext context, DownloadRecord r) async {
    final dm = DownloadManager.instance;
    final status = ValueNotifier<String>('جاري تجهيز المشاهدة...');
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

    ({String url, int? streamId})? sess;
    Object? err;
    try {
      sess = await dm.openStream(r, onStatus: (m) => status.value = m, isCancelled: () => cancelled);
    } catch (e) {
      err = e;
    }
    if (cancelled || !context.mounted) {
      if (sess != null) dm.endWatch(r, sess.streamId);
      return;
    }
    Navigator.pop(context); // يسكّر الحوار
    if (sess == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت المشاهدة: $err')));
      return;
    }
    final sub = await dm.subtitlePath(r);
    final sub2 = await dm.subtitlePath2(r);
    if (!context.mounted) {
      dm.endWatch(r, sess.streamId);
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          url: sess!.url,
          title: r.title,
          videoId: r.videoId,
          type: r.type,
          subtitlePath: sub,
          subtitlePath2: sub2,
        ),
      ),
    );
    dm.endWatch(r, sess.streamId);
  }

  @override
  Widget build(BuildContext context) {
    final dm = DownloadManager.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('التنزيلات')),
      body: AnimatedBuilder(
        animation: Listenable.merge([dm, ScanQueue.changes]),
        builder: (context, _) {
          final list = dm.all;
          final wifi = SwitchListTile(
            dense: true,
            title: const Text('التنزيل بالواي فاي فقط'),
            subtitle: const Text('يوقف التنزيل عند الاتصال بالبيانات ويكمل لما يرجع الواي فاي'),
            value: dm.wifiOnly,
            onChanged: (v) => dm.setWifiOnly(v),
          );
          final upload = ListTile(
            dense: true,
            title: const Text('سرعة رفع التورنت'),
            subtitle: Text(uploadLimitLabel()),
            trailing: const Icon(Icons.chevron_left),
            onTap: () async {
              await showUploadLimitDialog(context);
              dm.refresh();
            },
          );
          final seq = SwitchListTile(
            dense: true,
            title: const Text('تنزيل تسلسلي (شاهد أثناء التنزيل)'),
            subtitle: const Text('يحمّل التورنت من أول الفيلم لآخره. أنسب للمشاهدة المبكرة، وقد يكون أبطأ شوي'),
            value: SettingsStore.sequentialDownload,
            onChanged: (v) async {
              await SettingsStore.setSequentialDownload(v);
              dm.refresh();
            },
          );
          final settings = ExpansionTile(
            title: const Text('إعدادات التنزيل'),
            children: [wifi, seq, upload],
          );
          if (list.isEmpty) {
            return Column(children: [settings, const Expanded(child: Center(child: Text('ما كو تنزيلات')))]);
          }
          final listView = ListView.builder(
            itemCount: list.length,
            itemBuilder: (_, i) {
              final r = list[i];
              final st = r.taskStatus;
              final active = st == TaskStatus.running || st == TaskStatus.paused || st == TaskStatus.enqueued;
              return ListTile(
                title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_statusText(r)),
                    if (r.isComplete)
                      Text(
                        ScanQueue.statusText(r.videoId),
                        style: const TextStyle(fontSize: 12, color: Colors.white54),
                      ),
                    if (r.isComplete && ScanQueue.isBusyWith(r.videoId) && ScanQueue.statusText(r.videoId).contains('%'))
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: LinearProgressIndicator(minHeight: 3),
                      ),
                    if (active)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: LinearProgressIndicator(value: r.progress > 0 ? r.progress : null),
                      ),
                  ],
                ),
                onTap: r.isComplete
                    ? () => _play(context, r)
                    : (dm.canWatchNow(r) ? () => _watch(context, r) : null),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (dm.canWatchNow(r))
                      IconButton(
                        icon: const Icon(Icons.play_circle_outline),
                        tooltip: 'شاهد أثناء التنزيل',
                        onPressed: () => _watch(context, r),
                      ),
                    if (r.isComplete)
                      IconButton(
                        icon: const Icon(Icons.auto_awesome),
                        tooltip: 'فحص المشاهد (إعادة)',
                        onPressed: ScanQueue.isBusyWith(r.videoId)
                            ? null
                            : () async {
                                final p = await dm.videoPath(r);
                                SkipStore.clearScanned(r.videoId);
                                ScanQueue.enqueue(r.videoId, p, force: true);
                              },
                      ),
                    if (st == TaskStatus.running)
                      IconButton(icon: const Icon(Icons.pause), onPressed: () => dm.pause(r)),
                    if (st == TaskStatus.paused)
                      IconButton(icon: const Icon(Icons.play_arrow), onPressed: () => dm.resume(r)),
                    if (st == TaskStatus.failed || st == TaskStatus.canceled || st == TaskStatus.notFound)
                      IconButton(icon: const Icon(Icons.refresh), onPressed: () => dm.retry(r)),
                    IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => dm.remove(r)),
                  ],
                ),
              );
            },
          );
          return Column(children: [settings, Expanded(child: listView)]);
        },
      ),
    );
  }
}
