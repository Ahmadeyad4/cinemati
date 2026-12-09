import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import '../core/models.dart';
import '../core/tmdb.dart';
import '../widgets/poster_row.dart';

/// تصفح نوع معين (أكشن، دراما..) بتبويبين: أفلام / مسلسلات
class GenreScreen extends StatelessWidget {
  final GenreRef genre;
  final String initialType; // movie | tv
  const GenreScreen({super.key, required this.genre, this.initialType = 'movie'});

  @override
  Widget build(BuildContext context) {
    final tabs = <MapEntry<String, int>>[
      if (genre.movieId != null) MapEntry('movie', genre.movieId!),
      if (genre.tvId != null) MapEntry('tv', genre.tvId!),
    ];
    final start = tabs.indexWhere((t) => t.key == initialType);
    return DefaultTabController(
      length: tabs.length,
      initialIndex: start < 0 ? 0 : start,
      child: Scaffold(
        appBar: AppBar(
          title: Text(genre.name),
          bottom: tabs.length < 2
              ? null
              : TabBar(
                  tabs: [for (final t in tabs) Tab(text: tr(t.key == 'movie' ? 'أفلام' : 'مسلسلات'))],
                ),
        ),
        body: TabBarView(
          children: [for (final t in tabs) _GenreGrid(key: ValueKey('${t.key}${t.value}'), type: t.key, genreId: t.value)],
        ),
      ),
    );
  }

}

class _GenreGrid extends StatefulWidget {
  final String type;
  final int genreId;
  const _GenreGrid({super.key, required this.type, required this.genreId});

  @override
  State<_GenreGrid> createState() => _GenreGridState();
}

class _GenreGridState extends State<_GenreGrid> with AutomaticKeepAliveClientMixin {
  final _scroll = ScrollController();
  final _items = <MetaItem>[];
  final _seen = <String>{};
  int _page = 0;
  int _total = 1;
  bool _loading = false;
  Object? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 600) _loadMore();
    });
    _loadMore();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadMore() async {
    if (_loading || _page >= _total) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await Tmdb.byGenre(widget.type, widget.genreId, page: _page + 1);
      if (!mounted) return;
      setState(() {
        _page++;
        _total = r.totalPages;
        for (final x in r.items) {
          if (_seen.add(x.id)) _items.add(x);
        }
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_items.isEmpty) {
      if (_loading) return const Center(child: CircularProgressIndicator());
      if (_error != null) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('تعذر التحميل: $_error', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: _loadMore, child: const Text('إعادة المحاولة')),
            ]),
          ),
        );
      }
      return const Center(child: Text('ما لكينا نتائج'));
    }
    return GridView.builder(
      controller: _scroll,
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 150,
        mainAxisExtent: 250,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
      ),
      itemCount: _items.length + (_loading || _error != null ? 1 : 0),
      itemBuilder: (_, i) {
        if (i < _items.length) return PosterCard(item: _items[i]);
        return Center(
          child: _error != null
              ? IconButton(icon: const Icon(Icons.refresh), onPressed: _loadMore)
              : const CircularProgressIndicator(),
        );
      },
    );
  }
}
