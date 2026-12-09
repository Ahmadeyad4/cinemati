import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../core/progress_store.dart';
import '../screens/player_screen.dart';
import 'focus_card.dart';
import 'poster_metrics.dart';
import 'torrent_launch.dart';

/// صف "متابعة المشاهدة" بأول الرئيسية. يتحدث لحاله لما يتغير الحفظ.
class ContinueRow extends StatelessWidget {
  const ContinueRow({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Box>(
      valueListenable: ProgressStore.watchingBox.listenable(),
      builder: (context, _, __) {
        final items = ProgressStore.watching();
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Text('متابعة المشاهدة', style: Theme.of(context).textTheme.titleLarge),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text('اضغط مطولاً للإزالة', style: TextStyle(fontSize: 12, color: Colors.white54)),
            ),
            SizedBox(
              height: posterHeight(context) + 55,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, i) => _ContinueCard(entry: items[i]),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ContinueCard extends StatelessWidget {
  final WatchEntry entry;
  const _ContinueCard({required this.entry});

  Widget _placeholder(double w, double h) => Container(
        width: w,
        height: h,
        color: Colors.grey.shade900,
        child: const Icon(Icons.movie, size: 40),
      );

  @override
  Widget build(BuildContext context) {
    final w = posterWidth(context);
    final h = w * 1.5;
    return FocusCard(
      onTap: () => openWatchEntry(context, entry),
      onLongPress: () => ProgressStore.removeWatching(entry.videoId),
      child: SizedBox(
        width: w,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                children: [
                  entry.poster != null
                      ? CachedNetworkImage(
                          imageUrl: entry.poster!,
                          width: w,
                          height: h,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => _placeholder(w, h),
                        )
                      : _placeholder(w, h),
                  const Positioned.fill(
                    child: Center(child: Icon(Icons.play_circle_fill, size: 40, color: Colors.white70)),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(value: entry.fraction, minHeight: 5),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }
}

/// يفتح عنصر "متابعة المشاهدة" (تورنت أو رابط مباشر) من الموضع المحفوظ
void openWatchEntry(BuildContext context, WatchEntry entry) {
  if (entry.isTorrent) {
    openTorrentPlayer(
      context,
      magnet: entry.url,
      fileIdx: entry.fileIdx,
      title: entry.title,
      videoId: entry.videoId,
      type: entry.type,
      poster: entry.poster,
      startMs: entry.posMs,
    );
  } else {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          url: entry.url,
          title: entry.title,
          videoId: entry.videoId,
          type: entry.type,
          poster: entry.poster,
          startMs: entry.posMs,
        ),
      ),
    );
  }
}
