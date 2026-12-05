import 'package:flutter/material.dart';
import '../core/addon.dart';
import '../core/addon_store.dart';
import '../core/models.dart';
import '../core/download_manager.dart';
import '../core/torrent_service.dart';
import '../widgets/torrent_settings.dart';
import 'downloads_screen.dart';
import 'player_screen.dart';

class _AddonStreams {
  final String addon;
  final List<StreamItem> streams;
  final String? error;
  _AddonStreams(this.addon, this.streams, {this.error});
}

/// يسأل كل إضافة تدعم /stream بالتوازي ويعرض المصادر مجمّعة حسب الإضافة
class StreamsScreen extends StatefulWidget {
  final String title;
  final String type; // movie | series
  final String videoId; // tt123  أو  tt123:الموسم:الحلقة
  final String? poster;
  const StreamsScreen({super.key, required this.title, required this.type, required this.videoId, this.poster});

  @override
  State<StreamsScreen> createState() => _StreamsScreenState();
}

class _StreamsScreenState extends State<StreamsScreen> {
  late final Future<List<_AddonStreams>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<_AddonStreams>> _load() async {
    final manifests = <AddonManifest>[];
    await Future.wait(AddonStore.urls.map((u) async {
      try {
        manifests.add(await AddonClient.fetchManifest(u));
      } catch (_) {}
    }));
    return Future.wait(manifests.where((m) => m.hasStreams).map((m) async {
      try {
        return _AddonStreams(m.name, await AddonClient.streams(m, widget.type, widget.videoId));
      } catch (e) {
        return _AddonStreams(m.name, const [], error: '$e');
      }
    }));
  }

  Future<void> _download(StreamItem s) async {
    await DownloadManager.instance.start(
      url: s.url!,
      title: widget.title,
      videoId: widget.videoId,
      type: widget.type,
    );
    _showStarted();
  }

  Future<void> _downloadTorrent(StreamItem s) async {
    if (!await confirmTorrentNotice(context) || !mounted) return;
    await DownloadManager.instance.startTorrent(
      magnet: TorrentService.magnetOf(s),
      fileIdx: s.fileIdx,
      title: widget.title,
      videoId: widget.videoId,
      type: widget.type,
    );
    _showStarted();
  }

  void _showStarted() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('بدأ التنزيل'),
        action: SnackBarAction(
          label: 'عرض',
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const DownloadsScreen()),
          ),
        ),
      ),
    );
  }

  void _play(StreamItem s) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          url: s.url!,
          title: widget.title,
          videoId: widget.videoId,
          type: widget.type,
          poster: widget.poster,
        ),
      ),
    );
  }

  /// تورنت: نجهز الرابط المحلي، نشغّل، وبعد الإغلاق ننظف الملفات المؤقتة
  Future<void> _playTorrent(StreamItem s) async {
    if (!await confirmTorrentNotice(context) || !mounted) return;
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
      sess = await TorrentService.prepare(
        s,
        onStatus: (m) => status.value = m,
        isCancelled: () => cancelled,
      );
    } catch (e) {
      if (cancelled || !mounted) return;
      Navigator.pop(context); // يسكّر الحوار
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر تشغيل التورنت: $e')));
      return;
    }
    if (cancelled || !mounted) {
      TorrentService.stop(sess.torrentId);
      return;
    }
    Navigator.pop(context); // يسكّر الحوار
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          url: sess.url,
          title: widget.title,
          videoId: widget.videoId,
          type: widget.type,
          poster: widget.poster,
          torrentMagnet: TorrentService.magnetOf(s),
          torrentFileIdx: s.fileIdx,
        ),
      ),
    );
    TorrentService.stop(sess.torrentId);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: FutureBuilder<List<_AddonStreams>>(
        future: _future,
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final groups = s.data ?? const <_AddonStreams>[];
          if (groups.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('ما كو إضافة تدعم المصادر. أضف إضافة من شاشة الإضافات.', textAlign: TextAlign.center),
              ),
            );
          }
          return ListView(
            children: [
              for (final g in groups) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(g.addon, style: Theme.of(context).textTheme.titleMedium),
                ),
                if (g.error != null)
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text('تعذر: ${g.error}'))
                else if (g.streams.isEmpty)
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('ما كو مصادر'))
                else
                  for (final st in g.streams)
                    ListTile(
                      enabled: st.isDirect || st.isTorrent,
                      leading: Icon(st.isDirect
                          ? Icons.play_circle_outline
                          : (st.isTorrent ? Icons.cloud_download_outlined : Icons.open_in_new)),
                      title: Text((st.name ?? 'مصدر').replaceAll('\n', ' ')),
                      subtitle: st.title != null ? Text(st.title!, maxLines: 3, overflow: TextOverflow.ellipsis) : null,
                      trailing: st.isDirect && DownloadManager.canDownload(st.url!)
                          ? IconButton(
                              icon: const Icon(Icons.download),
                              tooltip: 'تنزيل',
                              onPressed: () => _download(st),
                            )
                          : (st.isTorrent
                              ? IconButton(
                                  icon: const Icon(Icons.download),
                                  tooltip: 'تنزيل التورنت',
                                  onPressed: () => _downloadTorrent(st),
                                )
                              : null),
                      onTap: st.isDirect ? () => _play(st) : (st.isTorrent ? () => _playTorrent(st) : null),
                    ),
              ],
            ],
          );
        },
      ),
    );
  }
}
