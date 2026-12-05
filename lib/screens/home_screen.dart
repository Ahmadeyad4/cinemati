import '../widgets/update_dialog.dart';
import 'package:flutter/material.dart';
import '../core/addon.dart';
import '../core/addon_store.dart';
import '../core/models.dart';
import '../core/tmdb.dart';
import '../widgets/continue_row.dart';
import '../widgets/poster_row.dart';
import '../widgets/watchlist_row.dart';
import 'addons_screen.dart';
import 'discover_screen.dart';
import 'downloads_screen.dart';
import 'search_screen.dart';

class _RowData {
  final String title;
  final Future<List<MetaItem>> future;
  _RowData(this.title, this.future);
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late List<_RowData> _tmdbRows;
  late Future<List<_RowData>> _addonRows;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _tmdbRows = [
      _RowData('أفلام رائجة', Tmdb.trending('movie')),
      _RowData('مسلسلات رائجة', Tmdb.trending('tv')),
    ];
    _addonRows = _loadAddonRows();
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
          subtitle: const Text('الإضافات هي مصادر المحتوى والترجمات. اضغط لتشوف المقترحة.'),
          trailing: const Icon(Icons.chevron_left),
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const DiscoverScreen()));
            setState(_load);
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('سينماتي'),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: 'بحث',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SearchScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.download),
            tooltip: 'التنزيلات',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const DownloadsScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.system_update),
            tooltip: 'التحقق من تحديث',
            onPressed: () => checkForUpdate(context, manual: true),
          ),
          IconButton(
            icon: const Icon(Icons.extension),
            tooltip: 'الإضافات',
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const AddonsScreen()));
              setState(_load);
            },
          ),
        ],
      ),
      body: ListView(
        children: [
          if (AddonStore.urls.isEmpty) _discoverBanner(),
          const ContinueRow(),
          const WatchlistRow(),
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
      ),
    );
  }
}
