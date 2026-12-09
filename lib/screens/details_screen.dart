import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/models.dart';
import '../core/progress_store.dart';
import '../core/season_download.dart';
import '../core/tmdb.dart';
import '../core/trakt.dart';
import '../core/trakt_dropped.dart';
import '../core/trakt_history.dart';
import '../core/trakt_ratings.dart';
import '../core/watchlist_store.dart';
import '../widgets/continue_row.dart';
import '../widgets/focus_card.dart';
import '../widgets/poster_metrics.dart';
import '../widgets/poster_row.dart';
import '../widgets/shimmer.dart';
import '../widgets/torrent_settings.dart';
import 'downloads_screen.dart';
import 'genre_screen.dart';
import 'person_screen.dart';
import 'streams_screen.dart';
import 'trakt_screen.dart';

const _bg = Color(0xFF0B0B10);
const _card = Color(0xFF14141B);
const _expandedHeight = 300.0;

class _Ids {
  final String? imdb;
  final String? tmdb;
  const _Ids(this.imdb, this.tmdb);
}

class DetailsScreen extends StatefulWidget {
  final MetaItem item;
  const DetailsScreen({super.key, required this.item});

  @override
  State<DetailsScreen> createState() => _DetailsScreenState();
}

class _DetailsScreenState extends State<DetailsScreen> {
  late final Future<_Ids> _ids;
  final _extra = ValueNotifier<TmdbExtra?>(null);
  final _scroll = ScrollController();
  final _titleOpacity = ValueNotifier<double>(0);
  double _collapseAt = _expandedHeight - kToolbarHeight - 24;
  List<SeasonInfo> _seasons = [];
  int? _season;
  Future<List<Episode>>? _episodes;
  List<Episode> _curEps = const []; // حلقات الموسم المعروض (لـ "علّم لحد هنا")
  Future<List<CastMember>>? _cast;
  Future<MovieCollection?>? _collection;
  Future<List<MetaItem>>? _similar;

  MetaItem? _loc; // نفس العنصر باسمه ووصفه بلغة التطبيق الحالية
  MetaItem get item => _loc ?? Tmdb.localizedNow(widget.item);
  bool get isSeries => item.type == 'series';

  @override
  void initState() {
    super.initState();
    if (Tmdb.needsLocalize(widget.item)) {
      Tmdb.localize(widget.item).then((m) {
        if (mounted && m.lang != widget.item.lang) setState(() => _loc = m);
      });
    }
    _ids = _resolve();
    // مسلسل: نسحب علاماته من Trakt الآن (يبين اللي علّمته بالتطبيق الرسمي)
    if (isSeries) {
      _ids.then((ids) => TraktHistory.refreshShow(imdb: ids.imdb, tmdb: ids.tmdb)).catchError((_) {});
    }
    _scroll.addListener(() {
      _titleOpacity.value = ((_scroll.offset - (_collapseAt - 60)) / 60).clamp(0.0, 1.0);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _titleOpacity.dispose();
    _extra.dispose();
    super.dispose();
  }

  /// نجيب معرّفي IMDb و TMDB مهما كان مصدر العنصر (TMDB أو كتالوج إضافة)
  Future<_Ids> _resolve() async {
    String? imdb;
    String? tmdb;
    if (item.isTmdb) {
      tmdb = item.id;
      imdb = await Tmdb.imdbId(item);
    } else if (item.id.startsWith('tt')) {
      imdb = item.id;
      tmdb = await Tmdb.findByImdb(item.id, item.type);
    }
    if (tmdb != null) {
      // الممثلين والأجزاء المرتبطة اختيارية: ما ننتظرها
      _cast = Tmdb.cast(tmdb, item.type);
      if (!isSeries) _collection = Tmdb.collectionOf(tmdb);
      final tmdbId = tmdb;
      _similar = () async {
        final list = await Tmdb.similar(tmdbId, item.type);
        // نستبعد العنوان نفسه وأجزاء سلسلته (لأن لها صفها الخاص)
        final skip = <String>{tmdbId, item.id};
        final col = await _collection;
        if (col != null) skip.addAll(col.parts.map((p) => p.id));
        return [for (final m in list) if (!skip.contains(m.id)) m];
      }();
      // التقييم والتصنيفات اختيارية: ما ننتظرها
      Tmdb.extra(tmdb, item.type).then((e) {
        if (mounted) _extra.value = e;
      });
    }
    if (isSeries && tmdb != null) {
      _seasons = await Tmdb.seasons(tmdb);
      if (_seasons.isNotEmpty) {
        _season = _seasons.first.number;
        _episodes = Tmdb.episodes(tmdb, _season!);
      }
    }
    return _Ids(imdb, tmdb);
  }

  void _openStreams(String type, String videoId, String title, {bool download = false}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StreamsScreen(
          title: title,
          type: type,
          videoId: videoId,
          poster: item.poster,
          downloadMode: download,
        ),
      ),
    );
  }

  void _openEpisode(_Ids ids, Episode ep, {bool download = false}) {
    final imdb = ids.imdb;
    if (imdb == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ما لقيت معرّف IMDb لهذا المسلسل')),
      );
      return;
    }
    _openStreams('series', '$imdb:${ep.season}:${ep.number}', '${item.name} S${ep.season}E${ep.number}',
        download: download);
  }

  /// علامة "شفته" للفيلم (تنرسل لـ Trakt)
  /// إيقاف متابعة المسلسل (Drop) أو استئنافه. ينحفظ على حساب Trakt، فيرجع على أي جهاز.
  Future<void> _toggleDropped(_Ids ids) async {
    final messenger = ScaffoldMessenger.of(context);
    final tmdb = ids.tmdb ?? (item.isTmdb ? item.id : null);
    final now = TraktDropped.isDroppedIds(imdb: ids.imdb, tmdb: tmdb);
    try {
      await TraktDropped.set(
        title: item.name,
        year: int.tryParse(item.year ?? ''),
        imdb: ids.imdb,
        tmdb: tmdb,
        dropped: !now,
      );
      messenger.showSnackBar(SnackBar(
        content: Text(now
            ? 'رجّعت متابعة ${item.name}'
            : 'أوقفت ${item.name}. ما راح يطلع بالحلقة التالية، وسجل مشاهدتك يبقى'),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('تعذر حفظ الإيقاف: $e')));
    }
  }

  Future<void> _toggleMovieWatched(_Ids ids) async {
    final now = TraktHistory.isMovieWatched(item);
    final ok = await TraktHistory.setWatched(type: 'movie', imdb: ids.imdb, tmdb: ids.tmdb ?? (item.isTmdb ? item.id : null), watched: !now);
    if (!ok) _traktRejected('الفيلم');
  }

  /// علامة "شفتها" للحلقة (تنرسل لـ Trakt)
  Future<void> _toggleEpWatched(_Ids ids, Episode ep) async {
    final now = TraktHistory.isEpisodeWatched(imdb: ids.imdb, tmdb: ids.tmdb, season: ep.season, episode: ep.number);
    final ok = await TraktHistory.setWatched(
      type: 'series',
      imdb: ids.imdb,
      tmdb: ids.tmdb,
      season: ep.season,
      episode: ep.number,
      watched: !now,
    );
    if (!ok) _traktRejected('الحلقة');
  }

  /// Trakt ردّ وما لقى العنصر: العلامة تنلغي محلياً حتى ما تبين مشاهَدة وهي مو مسجّلة عنده
  void _traktRejected(String what) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Trakt ما قبل $what (غالباً الترقيم أو المعرّف يختلف عنده)، ما انسجلت مشاهَدة'),
    ));
  }

  /// علّم كل حلقات الموسم المعروض مشاهَدة (أو ألغِ العلامة إذا كلها مشاهَدة أصلاً)
  Future<void> _toggleSeasonWatched(_Ids ids, List<Episode> eps) async {
    if (eps.isEmpty) return;
    final allWatched = eps.every((e) => TraktHistory.isEpisodeWatched(
        imdb: ids.imdb, tmdb: ids.tmdb, season: e.season, episode: e.number));
    final target = !allWatched;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(target ? 'علّم الموسم كله مشاهَد؟' : 'إلغاء المشاهدة عن الموسم؟'),
        content: Text(target
            ? 'راح تتعلّم ${eps.length} حلقة من الموسم ${eps.first.season} كمشاهَدة وتنرسل لـ Trakt.'
            : 'راح تنشال علامة المشاهدة عن ${eps.length} حلقة من الموسم ${eps.first.season}.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تأكيد')),
        ],
      ),
    );
    if (ok != true) return;
    final done = await TraktHistory.setSeasonWatched(
      imdb: ids.imdb,
      tmdb: ids.tmdb,
      season: eps.first.season,
      episodes: [for (final e in eps) e.number],
      watched: target,
    );
    if (!done) _traktRejected('كل حلقات الموسم');
  }

  /// ضغطة مطوّلة على حلقة: علّم من أول الموسم لحد هذي الحلقة كمشاهَدة
  Future<void> _markUpTo(_Ids ids, Episode ep) async {
    final upTo = [for (final e in _curEps) if (e.number <= ep.number) e.number];
    if (upTo.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('علّم لحد هنا؟'),
        content: Text('راح تتعلّم ${upTo.length} حلقة (من أول الموسم ${ep.season} لحد الحلقة ${ep.number}) كمشاهَدة وتنرسل لـ Trakt.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تأكيد')),
        ],
      ),
    );
    if (ok != true) return;
    final done = await TraktHistory.setSeasonWatched(
      imdb: ids.imdb,
      tmdb: ids.tmdb,
      season: ep.season,
      episodes: upTo,
      watched: true,
    );
    if (!done) _traktRejected('كل هالحلقات');
  }

  /// فتح الإعلان التشويقي على يوتيوب (تطبيق يوتيوب أو المتصفح)
  Future<void> _openTrailer(_Ids ids) async {
    final messenger = ScaffoldMessenger.of(context);
    final tmdb = ids.tmdb ?? (item.isTmdb ? item.id : null);
    if (tmdb == null) {
      messenger.showSnackBar(const SnackBar(content: Text('ما لقيت إعلان لهذا العمل')));
      return;
    }
    String? url;
    try {
      url = await Tmdb.trailerUrl(tmdb, item.type);
    } catch (_) {}
    if (url == null) {
      messenger.showSnackBar(const SnackBar(content: Text('ما لقيت إعلان لهذا العمل')));
      return;
    }
    var ok = false;
    try {
      ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok) messenger.showSnackBar(const SnackBar(content: Text('تعذر فتح الإعلان')));
  }

  Widget _trailerBtn(_Ids ids, {required bool labeled}) => labeled
      ? FilledButton.tonalIcon(
          icon: const Icon(Icons.ondemand_video),
          label: const Text('الإعلان'),
          onPressed: () => _openTrailer(ids),
        )
      : IconButton.filledTonal(
          tooltip: tr('الإعلان التشويقي'),
          icon: const Icon(Icons.ondemand_video),
          onPressed: () => _openTrailer(ids),
        );

  Future<void> _toggleList() async {
    final added = await WatchlistStore.toggle(item);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(added ? 'أضيف إلى قائمتي' : 'أزيل من قائمتي'),
      duration: const Duration(seconds: 1),
    ));
  }

  /// تنزيل كل حلقات الموسم المعروض: نختار الجودة، ثم نبحث عن مصدر لكل حلقة ونبدأ التنزيل
  Future<void> _downloadSeason(_Ids ids, List<Episode> eps) async {
    final imdb = ids.imdb;
    if (imdb == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ما لقيت معرّف IMDb لهذا المسلسل')),
      );
      return;
    }
    if (eps.isEmpty) return;
    final quality = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('تنزيل ${eps.length} حلقة من الموسم ${_season ?? ''}'),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text('اختر الجودة:'),
          ),
          for (final e in SeasonDownloader.qualityOptions.entries)
            ListTile(title: Text(e.value), onTap: () => Navigator.pop(c, e.key)),
        ],
      ),
    );
    if (quality == null || !mounted) return;
    if (!await confirmTorrentNotice(context) || !mounted) return;

    final status = ValueNotifier<String>('جاري البحث عن المصادر...');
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
            child: const Text('إيقاف'),
          ),
        ],
      ),
    );

    SeasonDownloadResult? res;
    Object? err;
    try {
      res = await SeasonDownloader.download(
        poster: item.poster,
        imdb: imdb,
        title: item.name,
        episodes: eps,
        quality: quality,
        onProgress: (d, t) => status.value = 'جاري تجهيز الحلقات $d/$t',
        isCancelled: () => cancelled,
      );
    } catch (e) {
      err = e;
    }
    if (!mounted) return;
    if (!cancelled) Navigator.pop(context); // يسكّر الحوار
    final r = res;
    final msg = r == null
        ? 'تعذر التنزيل: $err'
        : 'بدأ تنزيل ${r.started} حلقة'
            '${r.skipped > 0 ? ' • ${r.skipped} موجودة مسبقاً' : ''}'
            '${r.missing.isNotEmpty ? ' • بدون مصدر: ${r.missing.join('، ')}' : ''}';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: tr('عرض'),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const DownloadsScreen()),
          ),
        ),
      ),
    );
  }

  // ---------- الواجهة ----------

  Widget _chip(String text, {IconData? icon, Color? iconColor, VoidCallback? onTap}) => Material(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[Icon(icon, size: 14, color: iconColor ?? Colors.white70), const SizedBox(width: 4)],
                Text(text, style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
      );

  /// الضغط على النوع يفتح كل أفلام/مسلسلات هذا النوع
  Future<void> _openGenre(int id, String name) async {
    final type = isSeries ? 'tv' : 'movie';
    GenreRef? ref;
    try {
      final all = await Tmdb.genres();
      for (final g in all) {
        if ((isSeries ? g.tvId : g.movieId) == id) {
          ref = g;
          break;
        }
      }
    } catch (_) {}
    ref ??= GenreRef(name: name, movieId: isSeries ? null : id, tvId: isSeries ? id : null);
    if (!mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => GenreScreen(genre: ref!, initialType: type)));
  }

  Widget _meta() {
    return ValueListenableBuilder<TmdbExtra?>(
      valueListenable: _extra,
      builder: (_, e, __) {
        final rt = e?.runtime;
        final runtime = rt == null ? null : (rt >= 60 ? '${rt ~/ 60}س ${rt % 60}د' : '${rt}د');
        return Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (item.year != null) _chip(item.year!),
            _chip(isSeries ? 'مسلسل' : 'فيلم'),
            if (e?.rating != null) _chip(e!.rating!.toStringAsFixed(1), icon: Icons.star_rounded, iconColor: Colors.amber),
            if (runtime != null) _chip(runtime, icon: Icons.schedule),
            for (var i = 0; i < (e?.genres.length ?? 0) && i < 3; i++)
              _chip(
                e!.genres[i],
                onTap: i < e.genreIds.length ? () => _openGenre(e.genreIds[i], e.genres[i]) : null,
              ),
          ],
        );
      },
    );
  }

  String _epLabel(String videoId) {
    final p = videoId.split(':');
    return p.length == 3 ? 'الموسم ${p[1]} • الحلقة ${p[2]}' : 'تابع من حيث وقفت';
  }

  Widget _resumeBanner(WatchEntry e) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Material(
        color: _card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: scheme.primary.withOpacity(0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openWatchEntry(context, e),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Row(
                  children: [
                    Icon(Icons.play_circle_fill, size: 34, color: scheme.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('تابع المشاهدة', style: TextStyle(fontWeight: FontWeight.bold)),
                          Text(
                            '${_epLabel(e.videoId)} • ${(e.fraction * 100).round()}%',
                            style: const TextStyle(fontSize: 12, color: Colors.white60),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(value: e.fraction, minHeight: 4),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _watchBtn({required bool labeled}) => Row(mainAxisSize: MainAxisSize.min, children: [
        _watchBtnBase(labeled: labeled),
        if (Trakt.loggedIn) ...[
          const SizedBox(width: 8),
          IconButton.filledTonal(
            tooltip: tr('أضف إلى قائمة Trakt'),
            icon: const Icon(Icons.playlist_add),
            onPressed: () => showAddToTraktList(context, item),
          ),
        ],
      ]);

  Widget _watchBtnBase({required bool labeled}) => ValueListenableBuilder<Box>(
        valueListenable: WatchlistStore.box.listenable(),
        builder: (_, __, ___) {
          final saved = WatchlistStore.contains(item);
          final icon = Icon(saved ? Icons.bookmark : Icons.bookmark_add_outlined);
          if (labeled) {
            return FilledButton.tonalIcon(
              icon: icon,
              label: Text(saved ? 'في قائمتي' : 'أضف لقائمتي'),
              onPressed: _toggleList,
            );
          }
          return IconButton.filledTonal(
            tooltip: tr(saved ? 'إزالة من قائمتي' : 'أريد مشاهدته'),
            icon: icon,
            onPressed: _toggleList,
          );
        },
      );

  /// أزرار Trakt: "شفته" (للأفلام) وتقييمك
  Widget _traktActions(_Ids ids) {
    final tmdb = ids.tmdb ?? (item.isTmdb ? item.id : null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        if (!isSeries)
          ValueListenableBuilder<int>(
            valueListenable: TraktHistory.version,
            builder: (_, __, ___) {
              final w = TraktHistory.isMovieWatched(item);
              return FilledButton.tonalIcon(
                icon: Icon(w ? Icons.check_circle : Icons.check_circle_outline,
                    color: w ? const Color(0xFF66BB6A) : null),
                label: Text(w ? 'شفته' : 'علّم كمشاهَد'),
                onPressed: () => _toggleMovieWatched(ids),
              );
            },
          ),
        if (isSeries)
          ValueListenableBuilder<int>(
            valueListenable: TraktDropped.version,
            builder: (_, __, ___) {
              final d = TraktDropped.isDroppedIds(imdb: ids.imdb, tmdb: tmdb);
              return FilledButton.tonalIcon(
                icon: Icon(d ? Icons.play_circle_outline : Icons.pause_circle_outline,
                    color: d ? const Color(0xFFFFA726) : null),
                label: Text(d ? 'موقوف • اضغط للاستئناف' : 'أوقف مشاهدته'),
                onPressed: () => _toggleDropped(ids),
              );
            },
          ),
        ValueListenableBuilder<int>(
          valueListenable: TraktRatings.version,
          builder: (_, __, ___) {
            final r = TraktRatings.ratingFor(type: item.type, imdb: ids.imdb, tmdb: tmdb);
            return FilledButton.tonalIcon(
              icon: Icon(r == null ? Icons.star_outline : Icons.star, color: r == null ? null : Colors.amber),
              label: Text(r == null ? 'قيّم' : 'تقييمك $r/10'),
              onPressed: () => _rate(ids),
            );
          },
        ),
      ]),
    );
  }

  /// نافذة اختيار تقييمك من 1 إلى 10 (وإزالته)
  Future<void> _rate(_Ids ids) async {
    final messenger = ScaffoldMessenger.of(context);
    final tmdb = ids.tmdb ?? (item.isTmdb ? item.id : null);
    final cur = TraktRatings.ratingFor(type: item.type, imdb: ids.imdb, tmdb: tmdb);
    final v = await showModalBottomSheet<int>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('قيّم ${item.name}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (var i = 1; i <= 10; i++)
                ChoiceChip(label: Text('$i'), selected: cur == i, onSelected: (_) => Navigator.pop(c, i)),
            ]),
            if (cur != null)
              TextButton(onPressed: () => Navigator.pop(c, 0), child: const Text('إزالة التقييم')),
          ]),
        ),
      ),
    );
    if (v == null) return;
    try {
      await TraktRatings.set(type: item.type, imdb: ids.imdb, tmdb: tmdb, rating: v == 0 ? null : v);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('تعذر إرسال التقييم: $e')));
    }
  }

  Widget _buttons(_Ids ids) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [_buttonsRow(ids), if (Trakt.loggedIn) _traktActions(ids)],
      );

  Widget _buttonsRow(_Ids ids) {
    if (isSeries) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [_watchBtn(labeled: true), _trailerBtn(ids, labeled: true)],
          ),
        ),
      );
    }
    final vid = ids.imdb ?? item.id;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              icon: const Icon(Icons.play_arrow),
              label: const Text('تشغيل'),
              onPressed: () => _openStreams('movie', vid, item.name),
            ),
          ),
          const SizedBox(width: 8),
          _watchBtn(labeled: false),
          const SizedBox(width: 8),
          _trailerBtn(ids, labeled: false),
          const SizedBox(width: 8),
          IconButton.filledTonal(
            tooltip: tr('تنزيل'),
            icon: const Icon(Icons.download),
            onPressed: () => _openStreams('movie', vid, item.name, download: true),
          ),
        ],
      ),
    );
  }

  Widget _episodeTile(_Ids ids, Episode ep, WatchEntry? resume) {
    final scheme = Theme.of(context).colorScheme;
    final vid = ids.imdb == null ? null : '${ids.imdb}:${ep.season}:${ep.number}';
    final isCur = resume != null && vid != null && resume.videoId == vid;
    return ValueListenableBuilder<int>(
      valueListenable: TraktHistory.version,
      builder: (_, __, ___) => _episodeTileBody(ids, ep, resume, scheme, isCur),
    );
  }

  Widget _episodeTileBody(_Ids ids, Episode ep, WatchEntry? resume, ColorScheme scheme, bool isCur) {
    final watched = TraktHistory.isEpisodeWatched(imdb: ids.imdb, tmdb: ids.tmdb, season: ep.season, episode: ep.number);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Material(
        color: _card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: isCur ? BorderSide(color: scheme.primary, width: 1.5) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openEpisode(ids, ep),
          onLongPress: Trakt.loggedIn ? () => _markUpTo(ids, ep) : null,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                SizedBox(
                  width: 120,
                  height: 68,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ep.still != null
                            ? CachedNetworkImage(imageUrl: ep.still!, fit: BoxFit.cover)
                            : Container(color: Colors.grey.shade900, child: const Icon(Icons.tv)),
                        const Center(child: Icon(Icons.play_circle_outline, color: Colors.white70, size: 30)),
                        if (watched)
                          PositionedDirectional(
                            top: 4,
                            end: 4,
                            child: Container(
                              padding: const EdgeInsets.all(2),
                              decoration: const BoxDecoration(color: Color(0xFF2E7D32), shape: BoxShape.circle),
                              child: const Icon(Icons.check, size: 12, color: Colors.white),
                            ),
                          ),
                        if (isCur)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: LinearProgressIndicator(value: resume!.fraction, minHeight: 3),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${ep.number}. ${ep.name}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (ep.overview?.isNotEmpty == true)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            ep.overview!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: Colors.white60),
                          ),
                        ),
                      if (isCur)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'متابعة • ${(resume!.fraction * 100).round()}%',
                            style: TextStyle(fontSize: 12, color: scheme.primary, fontWeight: FontWeight.bold),
                          ),
                        ),
                    ],
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: tr('تنزيل الحلقة'),
                      icon: const Icon(Icons.download_outlined),
                      onPressed: () => _openEpisode(ids, ep, download: true),
                    ),
                    if (Trakt.loggedIn)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: tr(watched ? 'شفتها (اضغط لإلغاء العلامة)' : 'علّم كمشاهَدة'),
                        icon: Icon(watched ? Icons.check_circle : Icons.check_circle_outline,
                            color: watched ? const Color(0xFF66BB6A) : null),
                        onPressed: () => _toggleEpWatched(ids, ep),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _episodesSection(_Ids ids, WatchEntry? resume) {
    if (ids.tmdb == null || _seasons.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('تعذر جلب المواسم والحلقات لهذا المسلسل'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 56,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            itemCount: _seasons.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final s = _seasons[i];
              return ChoiceChip(
                label: Text('الموسم ${s.number}'),
                selected: s.number == _season,
                onSelected: (_) => setState(() {
                  _season = s.number;
                  _episodes = Tmdb.episodes(ids.tmdb!, s.number);
                }),
              );
            },
          ),
        ),
        FutureBuilder<List<Episode>>(
          future: _episodes,
          builder: (context, s) {
            if (s.connectionState != ConnectionState.done) {
              return Column(
                children: [
                  for (var i = 0; i < 3; i++)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      child: SkeletonBox(height: 84, radius: 12),
                    ),
                ],
              );
            }
            if (s.hasError) return Padding(padding: const EdgeInsets.all(16), child: Text('تعذر التحميل: ${s.error}'));
            final eps = s.data ?? const <Episode>[];
            _curEps = eps;
            return Column(
              children: [
                if (eps.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                    child: Row(
                      children: [
                        Text(
                          'الحلقات (${eps.length})',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const Spacer(),
                        if (Trakt.loggedIn)
                          ValueListenableBuilder<int>(
                            valueListenable: TraktHistory.version,
                            builder: (_, __, ___) {
                              final all = eps.every((e) => TraktHistory.isEpisodeWatched(
                                  imdb: ids.imdb, tmdb: ids.tmdb, season: e.season, episode: e.number));
                              return IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: tr(all ? 'إلغاء مشاهدة الكل' : 'علّم الكل مشاهَد'),
                                icon: Icon(all ? Icons.check_circle : Icons.done_all,
                                    color: all ? const Color(0xFF66BB6A) : null),
                                onPressed: () => _toggleSeasonWatched(ids, eps),
                              );
                            },
                          ),
                        TextButton.icon(
                          icon: const Icon(Icons.download, size: 18),
                          label: const Text('تنزيل الكل'),
                          onPressed: () => _downloadSeason(ids, eps),
                        ),
                      ],
                    ),
                  ),
                for (final ep in eps) _episodeTile(ids, ep, resume),
              ],
            );
          },
        ),
      ],
    );
  }

  // ---------- الممثلين والأجزاء المرتبطة ----------

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(
          text,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
      );

  void _openPerson(CastMember c) => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => PersonScreen(id: c.id, name: c.name, profile: c.profile)),
      );

  Widget _castTile(CastMember c) => FocusCard(
        onTap: () => _openPerson(c),
        child: SizedBox(
          width: 88,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Column(
              children: [
                ClipOval(
                  child: SizedBox(
                    width: 72,
                    height: 72,
                    child: c.profile != null
                        ? CachedNetworkImage(
                            imageUrl: c.profile!,
                            fit: BoxFit.cover,
                            errorWidget: (_, __, ___) => _faceFallback(),
                          )
                        : _faceFallback(),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  c.name,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                if (c.character != null)
                  Text(
                    c.character!,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Colors.white54),
                  ),
              ],
            ),
          ),
        ),
      );

  Widget _faceFallback() => Container(
        color: Colors.grey.shade900,
        child: const Icon(Icons.person, color: Colors.white38, size: 36),
      );

  Widget _castSection() {
    final f = _cast;
    if (f == null) return const SizedBox.shrink();
    return FutureBuilder<List<CastMember>>(
      future: f,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: SkeletonBox(height: 110, radius: 12),
          );
        }
        final cast = s.data ?? const <CastMember>[];
        if (cast.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle('طاقم التمثيل'),
            SizedBox(
              height: 148,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                itemCount: cast.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, i) => _castTile(cast[i]),
              ),
            ),
          ],
        );
      },
    );
  }

  /// كل أجزاء السلسلة (للأفلام فقط). الجزء المعروض حالياً بإطار ملوّن،
  /// والأجزاء التي شاهدتها (من Trakt) تظهر باهتة، مع تقدّمك وزر «الجزء التالي».
  Widget _collectionSection(_Ids ids) {
    final f = _collection;
    if (f == null) return const SizedBox.shrink();
    final currentId = ids.tmdb ?? (item.isTmdb ? item.id : null);
    return FutureBuilder<MovieCollection?>(
      future: f,
      builder: (context, s) {
        final c = s.data;
        if (s.connectionState != ConnectionState.done || c == null || c.parts.length < 2) {
          return const SizedBox.shrink();
        }
        return ValueListenableBuilder<int>(
          valueListenable: TraktHistory.version,
          builder: (context, _, __) {
            final scheme = Theme.of(context).colorScheme;
            final loggedIn = Trakt.loggedIn;
            final watched = loggedIn ? c.parts.where(TraktHistory.isMovieWatched).length : 0;
            MetaItem? next;
            if (loggedIn) {
              for (final p in c.parts) {
                if (!TraktHistory.isMovieWatched(p)) {
                  next = p;
                  break;
                }
              }
            }
            final finished = loggedIn && next == null;
            final title = loggedIn
                ? '${c.name} • شاهدت $watched من ${c.parts.length}'
                : '${c.name} • ${c.parts.length} أجزاء';
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionTitle(title),
                if (loggedIn)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(value: watched / c.parts.length, minHeight: 4),
                    ),
                  ),
                if (finished)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                    child: Row(
                      children: const [
                        Icon(Icons.check_circle, size: 18, color: Color(0xFF66BB6A)),
                        SizedBox(width: 6),
                        Text('أنهيت السلسلة كاملة'),
                      ],
                    ),
                  )
                else if (next != null && next.id != currentId)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FilledButton.tonalIcon(
                        icon: const Icon(Icons.skip_next),
                        label: Text(
                          watched == 0 ? 'ابدأ السلسلة: ${next.name}' : 'الجزء التالي: ${next.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => DetailsScreen(item: next!)),
                        ),
                      ),
                    ),
                  ),
                SizedBox(
                  height: posterRowHeight(context),
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    itemCount: c.parts.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 12),
                    itemBuilder: (_, i) {
                      final p = c.parts[i];
                      final card = PosterCard(item: p);
                      if (p.id != currentId) return card;
                      // الجزء الحالي: إطار بلون التطبيق
                      return DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: scheme.primary, width: 2),
                        ),
                        child: card,
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// «قد يعجبك»: أعمال مشابهة. يختفي إذا ما في نتائج.
  Widget _similarSection() {
    final f = _similar;
    if (f == null) return const SizedBox.shrink();
    return FutureBuilder<List<MetaItem>>(
      future: f,
      builder: (context, s) {
        final items = s.data ?? const <MetaItem>[];
        if (s.connectionState != ConnectionState.done || items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle('قد يعجبك'),
            SizedBox(
              height: posterRowHeight(context),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, i) => PosterCard(item: items[i]),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _actions(_Ids ids) {
    final baseId = ids.imdb ?? item.id;
    return ValueListenableBuilder<Box>(
      valueListenable: ProgressStore.watchingBox.listenable(),
      builder: (context, _, __) {
        WatchEntry? resume;
        for (final e in ProgressStore.watching()) {
          if (e.videoId.split(':').first == baseId) {
            resume = e;
            break;
          }
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (resume != null) _resumeBanner(resume),
            _buttons(ids),
            _castSection(),
            if (!isSeries) _collectionSection(ids),
            if (isSeries) _episodesSection(ids, resume),
            _similarSection(),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    _collapseAt = _expandedHeight - kToolbarHeight - MediaQuery.of(context).padding.top;
    final img = item.background ?? item.poster;
    return Scaffold(
      body: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: _expandedHeight,
            backgroundColor: _bg,
            surfaceTintColor: Colors.transparent,
            title: ValueListenableBuilder<double>(
              valueListenable: _titleOpacity,
              builder: (_, o, __) => Opacity(
                opacity: o,
                child: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
            flexibleSpace: FlexibleSpaceBar(
              collapseMode: CollapseMode.parallax,
              background: Stack(
                fit: StackFit.expand,
                children: [
                  if (img != null)
                    CachedNetworkImage(imageUrl: img, fit: BoxFit.cover, alignment: Alignment.topCenter)
                  else
                    Container(color: Colors.grey.shade900),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.black54, Colors.transparent, Colors.transparent, _bg],
                        stops: [0.0, 0.3, 0.6, 1.0],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  _meta(),
                  if (item.description?.isNotEmpty == true) ...[
                    const SizedBox(height: 12),
                    _ExpandableText(item.description!),
                  ],
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: FutureBuilder<_Ids>(
              future: _ids,
              builder: (context, s) {
                if (s.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: SkeletonBox(height: 48, radius: 24),
                  );
                }
                if (s.hasError) return Padding(padding: const EdgeInsets.all(16), child: Text('تعذر التحميل: ${s.error}'));
                return _actions(s.data!);
              },
            ),
          ),
          SliverToBoxAdapter(child: SizedBox(height: 32 + MediaQuery.paddingOf(context).bottom)),
        ],
      ),
    );
  }
}

/// وصف يُقصّ بعد 4 أسطر مع زر «المزيد»
class _ExpandableText extends StatefulWidget {
  final String text;
  const _ExpandableText(this.text);

  @override
  State<_ExpandableText> createState() => _ExpandableTextState();
}

class _ExpandableTextState extends State<_ExpandableText> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final long = widget.text.length > 160;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: Text(
            widget.text,
            maxLines: _open ? null : 4,
            overflow: _open ? TextOverflow.visible : TextOverflow.ellipsis,
            style: const TextStyle(height: 1.5, color: Colors.white70),
          ),
        ),
        if (long)
          TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 32)),
            onPressed: () => setState(() => _open = !_open),
            child: Text(_open ? 'أقل' : 'المزيد'),
          ),
      ],
    );
  }
}
