import 'dart:async';
import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import '../core/models.dart';
import '../core/tmdb.dart';
import '../widgets/focus_card.dart';
import '../widgets/poster_row.dart';
import 'genre_screen.dart';
import 'person_screen.dart';
import 'package:cached_network_image/cached_network_image.dart';

/// بحث عن أفلام ومسلسلات (TMDB). ينفّذ البحث بعد ما توقف عن الكتابة نص ثانية.
/// نتيجة البحث: ممثلين + أعمال
class _Results {
  final List<CastMember> people;
  final List<MetaItem> items;
  const _Results(this.people, this.items);
}

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  Future<_Results>? _future;
  late final Future<List<GenreRef>> _genres = Tmdb.genres();

  Widget _genreBrowser() {
    return FutureBuilder<List<GenreRef>>(
      future: _genres,
      builder: (context, s) {
        final list = s.data;
        if (list == null || list.isEmpty) {
          return Center(
            child: s.connectionState != ConnectionState.done
                ? const CircularProgressIndicator()
                : const Text('اكتب اسم فيلم أو مسلسل'),
          );
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('تصفح حسب النوع', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final g in list)
                  ActionChip(
                    label: Text(g.name),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => GenreScreen(genre: g)),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  void _run(String v) {
    setState(() => _future = v.trim().isEmpty ? null : _search(v));
  }

  Future<_Results> _search(String v) async {
    // بحث الممثلين اختياري: لو فشل نكمل بالأعمال فقط
    final r = await Future.wait<Object>([
      Tmdb.search(v),
      Tmdb.searchPeople(v).catchError((_) => const <CastMember>[]),
    ]);
    return _Results(r[1] as List<CastMember>, r[0] as List<MetaItem>);
  }

  Widget _personTile(CastMember p) => FocusCard(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => PersonScreen(id: p.id, name: p.name, profile: p.profile)),
        ),
        child: SizedBox(
          width: 96,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Column(
              children: [
                ClipOval(
                  child: SizedBox(
                    width: 72,
                    height: 72,
                    child: p.profile != null
                        ? CachedNetworkImage(
                            imageUrl: p.profile!,
                            fit: BoxFit.cover,
                            errorWidget: (_, __, ___) => _face(),
                          )
                        : _face(),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  p.name,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                if (p.character != null)
                  Text(
                    p.character!,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10, color: Colors.white54),
                  ),
              ],
            ),
          ),
        ),
      );

  Widget _face() => Container(
        color: Colors.grey.shade900,
        child: const Icon(Icons.person, color: Colors.white38, size: 36),
      );

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () => _run(v));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _ctrl,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: tr('ابحث عن فيلم أو مسلسل'),
            border: InputBorder.none,
          ),
          onChanged: _onChanged,
          onSubmitted: (v) {
            _debounce?.cancel();
            _run(v);
          },
        ),
        actions: [
          if (_ctrl.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear),
              onPressed: () {
                _ctrl.clear();
                _run('');
              },
            ),
        ],
      ),
      body: _future == null
          ? _genreBrowser()
          : FutureBuilder<_Results>(
              future: _future,
              builder: (context, s) {
                if (s.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (s.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('تعذر البحث: ${s.error}', textAlign: TextAlign.center),
                    ),
                  );
                }
                final items = s.data?.items ?? const <MetaItem>[];
                final people = s.data?.people ?? const <CastMember>[];
                if (items.isEmpty && people.isEmpty) return const Center(child: Text('ما لكينا نتائج'));
                return CustomScrollView(
                  slivers: [
                    if (people.isNotEmpty) ...[
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                          child: Text('ممثلون', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height: 140,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            itemCount: people.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 6),
                            itemBuilder: (_, i) => _personTile(people[i]),
                          ),
                        ),
                      ),
                    ],
                    if (items.isNotEmpty) ...[
                      if (people.isNotEmpty)
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                            child: Text('أفلام ومسلسلات', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                          ),
                        ),
                      SliverPadding(
                        padding: const EdgeInsets.all(16),
                        sliver: SliverGrid(
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 150,
                            mainAxisExtent: 250,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (_, i) => PosterCard(item: items[i]),
                            childCount: items.length,
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
    );
  }
}
