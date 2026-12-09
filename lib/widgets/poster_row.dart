import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import '../core/download_manager.dart';
import '../core/models.dart';
import '../core/trakt_dropped.dart';
import '../core/trakt_history.dart';
import '../core/trakt_progress.dart';
import '../screens/details_screen.dart';
import 'focus_card.dart';
import 'localized_item.dart';
import 'poster_metrics.dart';
import 'shimmer.dart';

class PosterRow extends StatelessWidget {
  final String title;
  final Future<List<MetaItem>> future;
  const PosterRow({super.key, required this.title, required this.future});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
        ),
        SizedBox(
          height: posterRowHeight(context),
          child: FutureBuilder<List<MetaItem>>(
            future: future,
            builder: (context, s) {
              if (s.connectionState != ConnectionState.done) {
                return const PosterSkeletonRow();
              }
              if (s.hasError) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('تعذر التحميل: ${s.error}'),
                );
              }
              final items = s.data ?? const [];
              if (items.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('فارغ'));
              return ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, i) => PosterCard(item: items[i]),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// هل هذا العنوان منزّل بالكامل؟ (مطابقة بمعرّف IMDb إذا متوفر، وإلا بالاسم)
bool _isDownloaded(MetaItem m) {
  for (final r in DownloadManager.instance.all) {
    if (!r.isComplete || r.type != m.type) continue;
    if (m.id.startsWith('tt') && r.videoId.split(':').first == m.id) return true;
    final base = r.type == 'series' ? r.title.replaceFirst(RegExp(r'\s+S\d+E\d+$'), '') : r.title;
    if (base == m.name) return true;
  }
  return false;
}

class PosterCard extends StatelessWidget {
  final MetaItem item;
  const PosterCard({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final w = posterWidth(context);
    final h = w * 1.5;
    final sub = [
      if (item.year != null) item.year!,
      item.type == 'series' ? 'مسلسل' : 'فيلم',
    ].join(' • ');

    return FocusCard(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => DetailsScreen(item: item)),
      ),
      // الفيلم المشاهَد (أو المسلسل المكتمل) يظهر باهتاً بكل مكان فيه بطاقات
      child: AnimatedBuilder(
        animation: Listenable.merge([TraktHistory.version, TraktProgress.version, TraktDropped.version]),
        builder: (_, child) => Opacity(
          opacity: TraktHistory.isItemHidden(item) ? 0.45 : 1.0,
          child: child,
        ),
        child: SizedBox(
        width: w,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                children: [
                  item.poster != null
                      ? CachedNetworkImage(
                          imageUrl: item.poster!,
                          width: w,
                          height: h,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => _placeholder(w, h),
                        )
                      : _placeholder(w, h),
                  if (item.rating != null)
                    PositionedDirectional(
                      top: 6,
                      start: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.65),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.star_rounded, size: 12, color: Colors.amber),
                            const SizedBox(width: 2),
                            Text(
                              item.rating!.toStringAsFixed(1),
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                    ),
                  // ✓ للفيلم اللي شفته أو المسلسل اللي خلّصته، وعلامة ⏸ برتقالية للمسلسل الموقوف (من Trakt)
                  AnimatedBuilder(
                    animation: Listenable.merge([TraktHistory.version, TraktProgress.version, TraktDropped.version]),
                    builder: (_, __) {
                      final watched = TraktHistory.isItemWatched(item);
                      if (!watched && !TraktDropped.isDropped(item)) return const SizedBox.shrink();
                      return PositionedDirectional(
                        top: 6,
                        end: 6,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: watched ? const Color(0xFF2E7D32) : const Color(0xFFEF6C00),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(watched ? Icons.check : Icons.pause, size: 13, color: Colors.white),
                        ),
                      );
                    },
                  ),
                  // الشارة تتحدث لحالها لما ينزل شي أو ينحذف
                  AnimatedBuilder(
                    animation: DownloadManager.instance,
                    builder: (_, __) => _isDownloaded(item)
                        ? PositionedDirectional(
                            bottom: 6,
                            end: 6,
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: const BoxDecoration(color: Color(0xFF2E7D32), shape: BoxShape.circle),
                              child: const Icon(Icons.download_done, size: 14, color: Colors.white),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            LocalizedItem(
              item: item,
              builder: (_, loc) => Text(loc.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white54)),
          ],
        ),
      ),
      ),
    );
  }

  Widget _placeholder(double w, double h) => Container(
        width: w,
        height: h,
        color: Colors.grey.shade900,
        child: const Icon(Icons.movie, size: 40),
      );
}
