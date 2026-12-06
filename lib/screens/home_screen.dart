import '../widgets/update_dialog.dart';
import 'package:flutter/material.dart';
import '../core/addon.dart';
import '../core/addon_search.dart';
import '../core/addon_store.dart';
import '../core/models.dart';
import '../core/tmdb.dart';
import '../core/trakt.dart';
import '../core/trakt_history.dart';
import '../core/trakt_sync.dart';
import '../widgets/continue_row.dart';
import '../widgets/hero_banner.dart';
import '../widgets/poster_row.dart';
import '../widgets/watchlist_row.dart';
import 'discover_screen.dart';
import 'settings_screen.dart';

class _RowData {
  final String title;
  final Future<List<MetaItem>> future;
  _RowData(this.title, this.future);
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => HomeScreenState();
}

class HomeScreenState extends State<HomeScreen> {
  late Future<List<MetaItem>> _hero;
  late List<_RowData> _tmdbRows;
  late Future<List<_RowData>> _addonRows;
  late Future<List<_RowData>> _traktRows;
  final _scroll = ScrollController();
  final _barOpacity = ValueNotifier<double>(0);

  /// يستدعيه الهيكل لما يرجع المستخدم من صفحة الإضافات
  void reload() => setState(_load);

  @override
  void dispose() {
    _scroll.dispose();
    _barOpacity.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => _barOpacity.value = (_scroll.offset / 260).clamp(0.0, 1.0));
    _load();
  }

  void _load() {
    final movies = Tmdb.trending('movie');
    _hero = movies;
    _tmdbRows = [
      _RowData('أفلام رائجة', movies),
      _RowData('مسلسلات رائجة', Tmdb.trending('tv')),
    ];
    _addonRows = _loadAddonRows();
    _traktRows = _loadTraktRows();
  }

  /// ترشيحات Trakt + القوائم اللي فعّلتها من شاشة Trakt (أول 20 عنصر من كل قائمة)
  Future<List<_RowData>> _loadTraktRows() async {
    final rows = <_RowData>[];
    if (!Trakt.loggedIn) return rows;
    if (TraktStore.homeCalendar) {
      try {
        final cal = await Trakt.calendar();
        if (cal.isNotEmpty) rows.add(_RowData('حلقات قادمة هذا الأسبوع', _calendarItems(cal)));
      } catch (_) {}
    }
    try {
      if (TraktStore.homeRecs) {
        rows.add(_RowData('ترشيحات Trakt • أفلام', _traktRecs('movie')));
        rows.add(_RowData('ترشيحات Trakt • مسلسلات', _traktRecs('series')));
      }
      final ids = TraktStore.homeLists;
      if (ids.isNotEmpty) {
        for (final l in await Trakt.lists()) {
          if (ids.contains(l.id)) rows.add(_RowData(l.name, _traktList(l.id)));
        }
      }
    } catch (_) {
      // فشل Trakt (أوفلاين أو انتهت الجلسة): نعرض اللي جهزناه ونكمل
    }
    return rows;
  }

  /// نشيل الأفلام المشاهدة (إذا الخيار شغّال) قبل ما نجيب بياناتها من TMDB
  List<TraktEntry> _visible(List<TraktEntry> e) =>
      TraktStore.homeHideWatched ? [for (final x in e) if (!TraktHistory.isEntryWatched(x)) x] : e;

  Future<List<MetaItem>> _traktRecs(String type) async {
    final e = _visible(await Trakt.recommendations(type));
    return [for (final r in await TraktSync.resolve(e)) r.value];
  }

  Future<List<MetaItem>> _traktList(int id) async {
    final e = _visible(await Trakt.listItems(id));
    return [for (final r in await TraktSync.resolve(e.take(20).toList())) r.value];
  }

  /// بوستر المسلسل مع رقم الحلقة وتاريخها مكان السنة (مثل: S2E5 · 12/9)
  Future<List<MetaItem>> _calendarItems(List<TraktCalendarItem> cal) async {
    final res = await TraktSync.resolve([for (final c in cal) c.show]);
    final out = <MetaItem>[];
    for (final r in res) {
      final c = cal.firstWhere((x) => identical(x.show, r.key));
      final d = c.airs.toLocal();
      final m = r.value;
      out.add(MetaItem(
        id: m.id,
        type: m.type,
        name: m.name,
        poster: m.poster,
        background: m.background,
        description: m.description,
        year: 'S${c.season}E${c.number} · ${d.day}/${d.month}',
        rating: m.rating,
        isTmdb: m.isTmdb,
      ));
    }
    return out;
  }

  /// كل كتالوج من كل إضافة مثبّتة يصير صف
  Future<List<_RowData>> _loadAddonRows() async {
    final rows = <_RowData>[];
    for (final url in AddonStore.urls) {
      try {
        final m = await AddonClient.fetchManifest(url);
        for (final c in m.catalogs.where((c) => !c.requiresExtra).take(3)) {
          rows.add(_RowData('${c.name} • ${m.name}', AddonClient.catalog(m, c)));
        }
      } catch (_) {
        // إضافة معطلة: نتجاوزها
      }
    }
    return rows;
  }

  /// يظهر بس إذا ما كو ولا إضافة مثبّتة
  Widget _discoverBanner() => Card(
        margin: const EdgeInsets.all(16),
        child: ListTile(
          leading: const Icon(Icons.extension, size: 32),
          title: const Text('ابدأ بتثبيت إضافات'),
          subtitle: const Text('الإضافات هي مصادر المحتوى والترجمات. اضغط للبحث عنها بالمتصفح.'),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => AddonSearch.open(context),
          onLongPress: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const DiscoverScreen()));
            setState(_load);
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF0B0B10);
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: ValueListenableBuilder<double>(
          valueListenable: _barOpacity,
          builder: (_, o, __) => AppBar(
            backgroundColor: bg.withOpacity(o),
            elevation: 0,
            scrolledUnderElevation: 0,
            surfaceTintColor: Colors.transparent,
            title: const Text('سينماتي', style: TextStyle(fontWeight: FontWeight.w800)),
            actions: [
              IconButton(
                tooltip: 'الإعدادات',
                icon: const Icon(Icons.settings),
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()));
                  if (mounted) reload(); // ممكن تغيّرت الإضافات
                },
              ),
            ],
          ),
        ),
      ),
      body: RefreshIndicator(
        edgeOffset: MediaQuery.of(context).padding.top + kToolbarHeight,
        onRefresh: () async {
          setState(_load);
          await Future.delayed(const Duration(milliseconds: 600));
        },
        child: ListView(
          controller: _scroll,
          padding: EdgeInsets.zero,
          children: [
            HeroBanner(future: _hero),
            if (AddonStore.urls.isEmpty) _discoverBanner(),
            const ContinueRow(),
            const WatchlistRow(),
            FutureBuilder<List<_RowData>>(
              future: _traktRows,
              builder: (context, s) {
                if (!s.hasData) return const SizedBox.shrink();
                return Column(children: [
                  for (final r in s.data!) PosterRow(title: r.title, future: r.future),
                ]);
              },
            ),
            for (final r in _tmdbRows) PosterRow(title: r.title, future: r.future),
            FutureBuilder<List<_RowData>>(
              future: _addonRows,
              builder: (context, s) {
                if (!s.hasData) return const SizedBox.shrink();
                return Column(children: [
                  for (final r in s.data!) PosterRow(title: r.title, future: r.future),
                ]);
              },
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
