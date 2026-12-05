import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../core/models.dart';
import '../core/season_download.dart';
import '../core/tmdb.dart';
import '../core/watchlist_store.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../widgets/torrent_settings.dart';
import 'downloads_screen.dart';
import 'streams_screen.dart';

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
  List<SeasonInfo> _seasons = [];
  int? _season;
  Future<List<Episode>>? _episodes;

  MetaItem get item => widget.item;
  bool get isSeries => item.type == 'series';

  @override
  void initState() {
    super.initState();
    _ids = _resolve();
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
    if (isSeries && tmdb != null) {
      _seasons = await Tmdb.seasons(tmdb);
      if (_seasons.isNotEmpty) {
        _season = _seasons.first.number;
        _episodes = Tmdb.episodes(tmdb, _season!);
      }
    }
    return _Ids(imdb, tmdb);
  }

  void _openStreams(String type, String videoId, String title) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => StreamsScreen(title: title, type: type, videoId: videoId, poster: item.poster)),
    );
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
          label: 'عرض',
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const DownloadsScreen()),
          ),
        ),
      ),
    );
  }

  Widget _actions(_Ids ids) {
    if (!isSeries) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: FilledButton.icon(
          icon: const Icon(Icons.play_arrow),
          label: const Text('تشغيل'),
          onPressed: () => _openStreams('movie', ids.imdb ?? item.id, item.name),
        ),
      );
    }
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
              return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
            }
            if (s.hasError) return Padding(padding: const EdgeInsets.all(16), child: Text('تعذر التحميل: ${s.error}'));
            final eps = s.data ?? const <Episode>[];
            return Column(
              children: [
                if (eps.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.download),
                        label: const Text('تنزيل كل الحلقات'),
                        onPressed: () => _downloadSeason(ids, eps),
                      ),
                    ),
                  ),
                for (final ep in eps)
                  ListTile(
                    leading: ep.still != null
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: CachedNetworkImage(imageUrl: ep.still!, width: 96, height: 54, fit: BoxFit.cover),
                          )
                        : const Icon(Icons.tv),
                    title: Text('${ep.number}. ${ep.name}'),
                    subtitle: ep.overview?.isNotEmpty == true
                        ? Text(ep.overview!, maxLines: 2, overflow: TextOverflow.ellipsis)
                        : null,
                    onTap: () {
                      final imdb = ids.imdb;
                      if (imdb == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('ما لقيت معرّف IMDb لهذا المسلسل')),
                        );
                        return;
                      }
                      _openStreams('series', '$imdb:${ep.season}:${ep.number}',
                          '${item.name} S${ep.season}E${ep.number}');
                    },
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final img = item.background ?? item.poster;
    return Scaffold(
      appBar: AppBar(
        title: Text(item.name),
        actions: [
          ValueListenableBuilder<Box>(
            valueListenable: WatchlistStore.box.listenable(),
            builder: (_, __, ___) {
              final saved = WatchlistStore.contains(item);
              return IconButton(
                tooltip: saved ? 'إزالة من قائمتي' : 'أريد مشاهدته',
                icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
                onPressed: () async {
                  final added = await WatchlistStore.toggle(item);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(added ? 'أضيف إلى قائمتي' : 'أزيل من قائمتي'),
                    duration: const Duration(seconds: 1),
                  ));
                },
              );
            },
          ),
        ],
      ),
      body: ListView(
        children: [
          if (img != null)
            AspectRatio(
              aspectRatio: 16 / 9,
              child: CachedNetworkImage(imageUrl: img, fit: BoxFit.cover),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name, style: Theme.of(context).textTheme.headlineSmall),
                if (item.year != null) Text(item.year!),
                const SizedBox(height: 8),
                if (item.description?.isNotEmpty == true) Text(item.description!),
              ],
            ),
          ),
          FutureBuilder<_Ids>(
            future: _ids,
            builder: (context, s) {
              if (s.connectionState != ConnectionState.done) {
                return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
              }
              if (s.hasError) return Padding(padding: const EdgeInsets.all(16), child: Text('تعذر التحميل: ${s.error}'));
              return _actions(s.data!);
            },
          ),
        ],
      ),
    );
  }
}
