import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import '../core/models.dart';
import '../core/trakt.dart';
import '../core/trakt_dropped.dart';
import '../core/trakt_sync.dart';
import '../widgets/poster_metrics.dart';
import '../widgets/poster_row.dart';

/// الأفلام والمسلسلات اللي شفتها (من سجل Trakt)، الأحدث مشاهدة أول.
/// وتاب "موقوفة" للمسلسلات اللي أوقفت متابعتها (Drop على Trakt).
/// تُفتح من بطاقة الأرقام بصفحة "حسابي".
class WatchedScreen extends StatelessWidget {
  final int initialTab; // 0 أفلام، 1 مسلسلات، 2 موقوفة
  const WatchedScreen({super.key, this.initialTab = 0});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      initialIndex: initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('شاهدته'),
          bottom: const TabBar(tabs: [Tab(child: Text('أفلام')), Tab(child: Text('مسلسلات')), Tab(child: Text('موقوفة'))]),
        ),
        body: const TabBarView(
          children: [
            _WatchedTab(type: 'movie'),
            _WatchedTab(type: 'series'),
            _DroppedTab(),
          ],
        ),
      ),
    );
  }
}

class _WatchedTab extends StatefulWidget {
  final String type; // movie | series
  const _WatchedTab({required this.type});

  @override
  State<_WatchedTab> createState() => _WatchedTabState();
}

class _WatchedTabState extends State<_WatchedTab> with AutomaticKeepAliveClientMixin {
  final _items = <MetaItem>[];
  int _total = 0;
  bool _loading = true;
  Object? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// كل اللي شفته من Trakt، الأحدث مشاهدة أول
  Future<List<TraktEntry>> _entries() async {
    final isMovie = widget.type == 'movie';
    final data = await Trakt.get(isMovie ? '/sync/watched/movies' : '/sync/watched/shows?extended=noseasons') as List? ?? const [];
    final out = <TraktEntry>[];
    for (final x in data) {
      if (x is! Map) continue;
      final m = (isMovie ? x['movie'] : x['show']) as Map?;
      if (m == null) continue;
      final ids = (m['ids'] as Map?) ?? const {};
      final ts = DateTime.tryParse('${x['last_watched_at'] ?? ''}')?.millisecondsSinceEpoch ?? 0;
      out.add(TraktEntry(
        widget.type,
        (m['title'] ?? '').toString(),
        (m['year'] as num?)?.toInt(),
        (ids['tmdb'] as num?)?.toInt(),
        ids['imdb'] as String?,
        ts,
      ));
    }
    out.sort((a, b) => b.listedAt.compareTo(a.listedAt));
    return out;
  }

  /// نجيب القائمة بطلب وحد، وبعدين البوسترات دفعات (حتى تبين أول العناصر بسرعة وما ننتظر المئات)
  Future<void> _load() async {
    try {
      final entries = await _entries();
      if (!mounted) return;
      setState(() => _total = entries.length);
      for (var i = 0; i < entries.length; i += 18) {
        final res = await TraktSync.resolve(entries.skip(i).take(18).toList());
        if (!mounted) return;
        setState(() => _items.addAll([for (final e in res) e.value]));
      }
      if (mounted) setState(() => _loading = false);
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
      if (_error != null) return Center(child: Text('تعذر التحميل: $_error'));
      if (_loading) return const Center(child: CircularProgressIndicator());
      return Center(child: Text(widget.type == 'movie' ? 'ما شفت أي فيلم بعد' : 'ما شفت أي مسلسل بعد'));
    }
    final label = widget.type == 'movie' ? 'فيلم' : 'مسلسل';
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text('$_total $label', style: const TextStyle(color: Colors.white54)),
          ),
        ),
        if (_loading)
          SliverToBoxAdapter(
            child: LinearProgressIndicator(value: _total > 0 ? (_items.length / _total).clamp(0.0, 1.0) : null, minHeight: 2),
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.paddingOf(context).bottom),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: posterWidth(context) + 16,
              mainAxisExtent: posterHeight(context) + 56,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            delegate: SliverChildBuilderDelegate(
              (_, i) => Align(
                alignment: AlignmentDirectional.topStart,
                child: PosterCard(item: _items[i]),
              ),
              childCount: _items.length,
            ),
          ),
        ),
      ],
    );
  }
}

/// المسلسلات الموقوفة: القائمة من الكاش فوراً (تشتغل بدون إنترنت) والبوسترات تنجلب دفعات،
/// وتتحدّث لحالها لما توقف مسلسل أو ترجّعه.
class _DroppedTab extends StatefulWidget {
  const _DroppedTab();

  @override
  State<_DroppedTab> createState() => _DroppedTabState();
}

class _DroppedTabState extends State<_DroppedTab> with AutomaticKeepAliveClientMixin {
  /// بيانات المسلسلات (من TMDB) حتى ما نعيد جلبها كل ما تتغيّر القائمة
  static final Map<String, MetaItem> _metas = {};

  List<TraktEntry> _entries = TraktDropped.entries();
  bool _loading = true;

  @override
  bool get wantKeepAlive => true;

  static String _k(TraktEntry e) => e.keys.isNotEmpty ? e.keys.first : e.title;

  @override
  void initState() {
    super.initState();
    TraktDropped.version.addListener(_onChange);
    TraktDropped.refresh().catchError((_) {}); // آخر نسخة من Trakt (إذا تغيّرت من جهاز ثاني)
    _resolve();
  }

  @override
  void dispose() {
    TraktDropped.version.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    setState(() => _entries = TraktDropped.entries());
    _resolve();
  }

  Future<void> _resolve() async {
    final missing = [for (final e in _entries) if (!_metas.containsKey(_k(e))) e];
    if (missing.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      for (var i = 0; i < missing.length; i += 18) {
        final res = await TraktSync.resolve(missing.skip(i).take(18).toList());
        for (final r in res) {
          _metas[_k(r.key)] = r.value;
        }
        if (!mounted) return;
        setState(() {});
      }
    } catch (_) {
      // بدون إنترنت: نعرض اللي عندنا
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_entries.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'ما عندك مسلسلات موقوفة.\nافتح أي مسلسل واضغط "أوقف مشاهدته" وراح يظهر هنا.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white54),
          ),
        ),
      );
    }
    final items = [
      for (final e in _entries)
        if (_metas[_k(e)] != null) _metas[_k(e)]!
    ];
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text('${_entries.length} مسلسل موقوف', style: const TextStyle(color: Colors.white54)),
          ),
        ),
        if (_loading)
          SliverToBoxAdapter(
            child: LinearProgressIndicator(
              value: _entries.isNotEmpty ? (items.length / _entries.length).clamp(0.0, 1.0) : null,
              minHeight: 2,
            ),
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.paddingOf(context).bottom),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: posterWidth(context) + 16,
              mainAxisExtent: posterHeight(context) + 56,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            delegate: SliverChildBuilderDelegate(
              (_, i) => Align(
                alignment: AlignmentDirectional.topStart,
                child: PosterCard(item: items[i]),
              ),
              childCount: items.length,
            ),
          ),
        ),
      ],
    );
  }
}
