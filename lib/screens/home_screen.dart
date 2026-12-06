import '../widgets/update_dialog.dart';
import 'package:flutter/material.dart';
import '../core/addon.dart';
import '../core/addon_search.dart';
import '../core/addon_store.dart';
import '../core/models.dart';
import '../core/tmdb.dart';
import '../core/trakt.dart';
import '../core/trakt_history.dart';
import '../core/trakt_manage.dart';
import '../core/trakt_sync.dart';
import '../widgets/continue_row.dart';
import '../widgets/hero_banner.dart';
import '../widgets/poster_row.dart';
import '../widgets/up_next_row.dart';
import '../widgets/watchlist_row.dart';
import 'discover_screen.dart';
import 'settings_screen.dart';
import 'trakt_screen.dart';

class _RowData {
  final String title;
  final Future<List<MetaItem>> future;
  final bool calendar; // صف الحلقات القادمة (ما يصلح يكون Hero)
  _RowData(this.title, this.future, {this.calendar = false});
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

  /// وضع "الاعتماد الكامل على Trakt": فعّال فقط إذا الحساب مربوط
  bool get _only => TraktManage.traktOnly && Trakt.loggedIn;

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
    if (_only) {
      // ما نطلب شي من TMDB (الرائج) ولا من الإضافات: كل الرئيسية من Trakt
      _hero = Future.value(const <MetaItem>[]);
      _tmdbRows = <_RowData>[];
      _addonRows = Future.value(<_RowData>[]);
    } else {
      final movies = Tmdb.trending('movie');
      _hero = movies;
      _tmdbRows = [
        _RowData('أفلام رائجة', movies),
        _RowData('مسلسلات رائجة', Tmdb.trending('tv')),
      ];
      _addonRows = _loadAddonRows();
    }
    _traktRows = _loadTraktRows();
  }

  /// ترشيحات Trakt + القوائم اللي فعّلتها من شاشة Trakt (أول 20 عنصر من كل قائمة)
  Future<List<_RowData>> _loadTraktRows() async {
    final rows = <_RowData>[];
    if (!Trakt.loggedIn) return rows;
    if (TraktStore.homeCalendar) {
      try {
        final cal = await Trakt.calendar();
        if (cal.isNotEmpty) {
          rows.add(_RowData('حلقات قادمة هذا الأسبوع', _calendarItems(cal), calendar: true));
        }
      } catch (_) {}
    }
    try {
      if (TraktStore.homeRecs) {
        rows.add(_RowData('ترشيحات Trakt • أفلام', _traktRecs('movie')));
        rows.add(_RowData('ترشيحات Trakt • مسلسلات', _traktRecs('series')));
      }
      final ids = TraktStore.homeLists;
      if (ids.isNotEmpty) {
        final byId = {for (final l in await Trakt.lists()) l.id: l};
        // نحترم الترتيب اللي اخترته بشاشة Trakt
        for (final id in ids) {
          final l = byId[id];
          if (l != null) rows.add(_RowData(l.name, _traktList(l.id)));
        }
      }
    } catch (_) {
      // فشل Trakt (أوفلاين أو انتهت الجلسة): نعرض اللي جهزناه ونكمل
    }
    return rows;
  }

  /// نشيل الأفلام المشاهدة والمسلسلات المكتملة (إذا الخيار شغّال) قبل ما نجيب بياناتها من TMDB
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

  /// وضع Trakt فقط: الـ Hero من أول صف ترشيحات/قائمة (مو صف الحلقات القادمة)
  Widget _traktHero() => FutureBuilder<List<_RowData>>(
        future: _traktRows,
        builder: (context, s) {
          final top = MediaQuery.of(context).padding.top + kToolbarHeight;
          final rows = s.data?.where((r) => !r.calendar).toList() ?? <_RowData>[];
          if (rows.isEmpty) return SizedBox(height: top);
          return HeroBanner(future: rows.first.future);
        },
      );

  /// وضع Trakt فقط بس ما كو أي صف (ما فعّلت شي أو ما كو إنترنت)
  Widget _emptyTrakt() => Card(
        margin: const EdgeInsets.all(16),
        child: ListTile(
          leading: const Icon(Icons.sync_alt, size: 32),
          title: const Text('ما كو شي لعرضه من Trakt'),
          subtitle: const Text('فعّل الترشيحات أو اختر قوائم تظهر بالرئيسية. اضغط للفتح.'),
          trailing: const Icon(Icons.chevron_left),
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const TraktScreen()));
            if (mounted) reload();
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF0B0B10);
    final only = _only;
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
                  if (mounted) reload(); // ممكن تغيّرت الإضافات أو وضع Trakt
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
            if (only) _traktHero() else HeroBanner(future: _hero),
            if (!only && AddonStore.urls.isEmpty) _discoverBanner(),
            const ContinueRow(),
            if (Trakt.loggedIn && TraktStore.homeUpNext) const UpNextRow(),
            const WatchlistRow(),
            FutureBuilder<List<_RowData>>(
              future: _traktRows,
              builder: (context, s) {
                if (!s.hasData) return const SizedBox.shrink();
                if (only && s.data!.isEmpty) return _emptyTrakt();
                return Column(children: [
                  for (final r in s.data!) PosterRow(title: r.title, future: r.future),
                ]);
              },
            ),
            if (!only) ...[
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
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
