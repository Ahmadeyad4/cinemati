import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../core/models.dart';
import '../core/tmdb.dart';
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
            return Column(
              children: [
                for (final ep in s.data ?? const <Episode>[])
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
      appBar: AppBar(title: Text(item.name)),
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
