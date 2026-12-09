import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../core/models.dart';
import '../core/progress_store.dart';
import '../core/tmdb.dart';
import '../core/trakt_dropped.dart';
import '../core/trakt_history.dart';
import '../core/trakt_progress.dart';
import '../core/trakt_sync.dart';
import '../screens/details_screen.dart';
import '../screens/streams_screen.dart';
import 'focus_card.dart';
import 'poster_metrics.dart';

/// صف "الحلقة التالية" بالرئيسية: لكل مسلسل تتابعه (Trakt) أول حلقة ما شفتها بعد آخر وحدة.
/// يقرأ من الكاش فوراً (TraktProgress) والتجديد يصير بالخلفية، ويتحدّث لحاله.
/// اضغط = اختيار مصدر وتشغيل، ضغط مطوّل = تفاصيل المسلسل.
class UpNextRow extends StatefulWidget {
  const UpNextRow({super.key});

  @override
  State<UpNextRow> createState() => _UpNextRowState();
}

class _UpNextRowState extends State<UpNextRow> {
  /// بوستر/وصف المسلسلات (من TMDB) حتى ما نعيد جلبها كل مرة يتحدّث فيها الصف
  static final Map<int, MetaItem> _metas = {};

  late final Listenable _changes = Listenable.merge([TraktHistory.version, TraktProgress.version, TraktDropped.version]);
  List<UpNextItem> _items = const [];

  @override
  void initState() {
    super.initState();
    _items = _cached();
    _changes.addListener(_reload);
    _afterChange();
  }

  @override
  void dispose() {
    _changes.removeListener(_reload);
    super.dispose();
  }

  List<UpNextItem> _cached() => TraktProgress.cachedUpNext(
        skipIf: (r, s, e) =>
            TraktDropped.isDroppedIds(imdb: r.imdb, tmdb: r.tmdb?.toString()) || // المسلسل الموقوف ما يطلع هنا
            TraktHistory.isEpisodeWatched(
              imdb: r.imdb,
              tmdb: r.tmdb?.toString(),
              season: s,
              episode: e,
            ),
      );

  void _reload() {
    if (!mounted) return;
    setState(() => _items = _cached());
    _afterChange();
  }

  void _afterChange() {
    _resolveMissing(_items);
    // يجدّد القديم بالخلفية. إذا ما كو شي قديم يرجع فوراً بدون طلبات.
    TraktProgress.refreshStale().catchError((_) {});
  }

  Future<void> _resolveMissing(List<UpNextItem> items) async {
    final missing = [for (final i in items) if (!_metas.containsKey(i.show.traktId)) i];
    if (missing.isEmpty) return;
    final entries = [for (final i in missing) i.show.toEntry()];
    try {
      final res = await TraktSync.resolve(entries);
      for (final r in res) {
        final idx = entries.indexOf(r.key);
        if (idx >= 0) _metas[missing[idx].show.traktId] = r.value;
      }
    } catch (_) {
      return; // بدون إنترنت: نعرض الصف بدون بوسترات
    }
    if (mounted) setState(() {});
  }

  Future<void> _play(UpNextItem it) async {
    final meta = _metas[it.show.traktId];
    var imdb = it.show.imdb;
    if (imdb == null && meta != null) {
      try {
        imdb = meta.id.startsWith('tt') ? meta.id : await Tmdb.imdbId(meta);
      } catch (_) {}
    }
    if (!mounted) return;
    if (imdb == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ما لقيت معرّف IMDb لهذا المسلسل')),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StreamsScreen(
          title: '${meta?.name ?? it.show.title} S${it.season}E${it.episode}',
          type: 'series',
          videoId: '$imdb:${it.season}:${it.episode}',
          poster: meta?.poster,
        ),
      ),
    );
  }

  void _details(UpNextItem it) {
    var meta = _metas[it.show.traktId];
    if (meta == null && it.show.imdb != null) {
      meta = MetaItem(id: it.show.imdb!, type: 'series', name: it.show.title, year: it.show.year?.toString());
    }
    if (meta == null) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => DetailsScreen(item: meta!)));
  }

  @override
  Widget build(BuildContext context) {
    // إذا الحلقة موقوفة بنصها فهي ظاهرة بـ "متابعة المشاهدة"، ما نكررها
    return ValueListenableBuilder<Box>(
      valueListenable: ProgressStore.watchingBox.listenable(),
      builder: (context, _, __) {
        final resuming = {for (final w in ProgressStore.watching()) w.videoId};
        final items = [
          for (final i in _items)
            if (i.show.imdb == null || !resuming.contains('${i.show.imdb}:${i.season}:${i.episode}')) i
        ];
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Text('الحلقة التالية', style: Theme.of(context).textTheme.titleLarge),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text('اضغط للتشغيل • مطولاً لتفاصيل المسلسل', style: TextStyle(fontSize: 12, color: Colors.white54)),
            ),
            SizedBox(
              height: posterHeight(context) + 62,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, i) => _UpNextCard(
                  item: items[i],
                  meta: _metas[items[i].show.traktId],
                  onTap: () => _play(items[i]),
                  onLongPress: () => _details(items[i]),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _UpNextCard extends StatelessWidget {
  final UpNextItem item;
  final MetaItem? meta;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  const _UpNextCard({required this.item, required this.meta, required this.onTap, required this.onLongPress});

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
    final poster = meta?.poster;
    final ep = 'S${item.season}E${item.episode}';
    final epTitle = item.progress.nextTitle;
    return FocusCard(
      onTap: onTap,
      onLongPress: onLongPress,
      child: SizedBox(
        width: w,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                children: [
                  poster != null
                      ? CachedNetworkImage(
                          imageUrl: poster,
                          width: w,
                          height: h,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => _placeholder(w, h),
                        )
                      : _placeholder(w, h),
                  const Positioned.fill(
                    child: Center(child: Icon(Icons.play_circle_fill, size: 40, color: Colors.white70)),
                  ),
                  PositionedDirectional(
                    top: 6,
                    start: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.65),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(ep, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Text(meta?.name ?? item.show.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              epTitle.isEmpty ? ep : epTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Colors.white54),
            ),
          ],
        ),
      ),
    );
  }
}
