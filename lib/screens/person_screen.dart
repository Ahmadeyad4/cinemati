import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import '../core/models.dart';
import '../core/tmdb.dart';
import '../widgets/poster_metrics.dart';
import '../widgets/poster_row.dart';
import '../widgets/shimmer.dart';

/// صفحة الممثل: صورته ونبذة عنه، ثم أفلامه ومسلسلاته (اضغط على أي عمل لفتح تفاصيله)
class PersonScreen extends StatefulWidget {
  final String id;
  final String name;
  final String? profile;
  const PersonScreen({super.key, required this.id, required this.name, this.profile});

  @override
  State<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends State<PersonScreen> {
  late Future<PersonInfo> _info;
  late Future<PersonCredits> _credits;
  int _tab = 0; // 0 أفلام، 1 مسلسلات
  bool _bioOpen = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _info = Tmdb.person(widget.id);
    _credits = Tmdb.personCredits(widget.id);
  }

  Widget _avatar(String? url, double size) => ClipOval(
        child: SizedBox(
          width: size,
          height: size,
          child: url != null
              ? CachedNetworkImage(
                  imageUrl: url,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => _avatarPlaceholder(),
                )
              : _avatarPlaceholder(),
        ),
      );

  Widget _avatarPlaceholder() => Container(
        color: Colors.grey.shade900,
        child: const Icon(Icons.person, size: 48, color: Colors.white38),
      );

  Widget _header(PersonInfo? info) {
    final name = info?.name.isNotEmpty == true ? info!.name : widget.name;
    final bio = info?.biography;
    final facts = [
      if (info?.birthday != null) 'الميلاد: ${info!.birthday}',
      if (info?.place != null) info!.place!,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _avatar(info?.profile ?? widget.profile, 110),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    for (final f in facts)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(f, style: const TextStyle(fontSize: 13, color: Colors.white60)),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (bio != null) ...[
            const SizedBox(height: 12),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              alignment: Alignment.topCenter,
              child: Text(
                bio,
                maxLines: _bioOpen ? null : 4,
                overflow: _bioOpen ? TextOverflow.visible : TextOverflow.ellipsis,
                style: const TextStyle(height: 1.5, color: Colors.white70),
              ),
            ),
            if (bio.length > 160)
              TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 32)),
                onPressed: () => setState(() => _bioOpen = !_bioOpen),
                child: Text(_bioOpen ? 'أقل' : 'المزيد'),
              ),
          ],
        ],
      ),
    );
  }

  Widget _tabs(PersonCredits? c) {
    final m = c?.movies.length;
    final s = c?.series.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: SegmentedButton<int>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(value: 0, icon: const Icon(Icons.movie_outlined), label: Text(m == null ? 'أفلام' : 'أفلام ($m)')),
          ButtonSegment(value: 1, icon: const Icon(Icons.tv), label: Text(s == null ? 'مسلسلات' : 'مسلسلات ($s)')),
        ],
        selected: {_tab},
        onSelectionChanged: (v) => setState(() => _tab = v.first),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cell = posterWidth(context) + 16;
    return Scaffold(
      appBar: AppBar(title: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: FutureBuilder<PersonCredits>(
        future: _credits,
        builder: (context, cs) {
          final credits = cs.data;
          final loading = cs.connectionState != ConnectionState.done;
          final list = credits == null ? const <MetaItem>[] : (_tab == 0 ? credits.movies : credits.series);
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: FutureBuilder<PersonInfo>(
                  future: _info,
                  builder: (_, is_) => _header(is_.data),
                ),
              ),
              SliverToBoxAdapter(child: _tabs(credits)),
              if (loading)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: SkeletonBox(height: 200, radius: 12),
                  ),
                )
              else if (cs.hasError)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        Text('تعذر التحميل: ${cs.error}', textAlign: TextAlign.center),
                        const SizedBox(height: 8),
                        FilledButton.tonal(
                          onPressed: () => setState(_load),
                          child: const Text('إعادة المحاولة'),
                        ),
                      ],
                    ),
                  ),
                )
              else if (list.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Center(child: Text(_tab == 0 ? 'لا توجد أفلام' : 'لا توجد مسلسلات')),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 32 + MediaQuery.paddingOf(context).bottom),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: cell,
                      mainAxisExtent: posterHeight(context) + 64,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 8,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (_, i) => PosterCard(item: list[i]),
                      childCount: list.length,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
