import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../core/models.dart';
import '../core/trakt.dart';
import '../core/trakt_dropped.dart';
import '../core/trakt_history.dart';
import '../core/trakt_progress.dart';
import '../core/watchlist_store.dart';
import '../widgets/poster_metrics.dart';
import '../widgets/poster_row.dart';
import 'trakt_screen.dart';

/// "مكتبتي": مكان واحد لكل ما يخصّ المستخدم (قائمتي + قوائم Trakt).
/// كانت قائمتي بصف بالرئيسية فقط، وقوائم Trakt مدفونة داخل الإعدادات.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  int _tick = 0; // يتغيّر لإعادة تحميل قوائم Trakt (مثلاً بعد تسجيل الدخول من الإعدادات)

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('مكتبتي'),
          actions: [
            IconButton(
              tooltip: tr('تحديث'),
              icon: const Icon(Icons.refresh),
              onPressed: () => setState(() => _tick++),
            ),
          ],
          bottom: const TabBar(tabs: [Tab(child: Text('قائمتي')), Tab(child: Text('قوائم Trakt'))]),
        ),
        body: TabBarView(
          children: [
            const _WatchlistTab(),
            _TraktListsTab(key: ValueKey(_tick)),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── قائمتي ─────────────────────────

class _WatchlistTab extends StatefulWidget {
  const _WatchlistTab();

  @override
  State<_WatchlistTab> createState() => _WatchlistTabState();
}

class _WatchlistTabState extends State<_WatchlistTab> with AutomaticKeepAliveClientMixin {
  String _type = 'all'; // all | movie | series
  bool _byName = false; // false = الأحدث إضافة أولاً
  bool _hideWatched = false;

  @override
  bool get wantKeepAlive => true;

  List<MetaItem> _visible() {
    var items = WatchlistStore.items();
    if (_type != 'all') items = [for (final m in items) if (m.type == _type) m];
    if (_hideWatched) items = [for (final m in items) if (!TraktHistory.isItemHidden(m)) m];
    if (_byName) items.sort((a, b) => a.name.compareTo(b.name));
    return items;
  }

  Widget _filters() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final t in const [('all', 'الكل'), ('movie', 'أفلام'), ('series', 'مسلسلات')])
            ChoiceChip(
              label: Text(t.$2),
              selected: _type == t.$1,
              onSelected: (_) => setState(() => _type = t.$1),
            ),
          FilterChip(
            label: const Text('إخفاء المشاهَد'),
            selected: _hideWatched,
            onSelected: (v) => setState(() => _hideWatched = v),
          ),
          ActionChip(
            avatar: Icon(_byName ? Icons.sort_by_alpha : Icons.schedule, size: 18),
            label: Text(_byName ? 'ترتيب: الاسم' : 'ترتيب: الأحدث'),
            onPressed: () => setState(() => _byName = !_byName),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ValueListenableBuilder<Box>(
      valueListenable: WatchlistStore.box.listenable(),
      builder: (context, _, __) => AnimatedBuilder(
        animation: Listenable.merge([TraktHistory.version, TraktProgress.version, TraktDropped.version]),
        builder: (context, _) {
          if (WatchlistStore.items().isEmpty) {
            return const _Empty(
              icon: Icons.bookmark_border,
              text: 'قائمتك فارغة.\nأضف أفلاماً ومسلسلات من صفحة تفاصيلها وستظهر هنا.',
            );
          }
          final items = _visible();
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: _filters()),
              if (items.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: _Empty(icon: Icons.filter_alt_off, text: 'لا توجد عناصر بهذا الفلتر.'),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.all(16),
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
        },
      ),
    );
  }
}

// ───────────────────────── قوائم Trakt ─────────────────────────

class _TraktListsTab extends StatefulWidget {
  const _TraktListsTab({super.key});

  @override
  State<_TraktListsTab> createState() => _TraktListsTabState();
}

class _TraktListsTabState extends State<_TraktListsTab> with AutomaticKeepAliveClientMixin {
  Future<List<TraktList>>? _future;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (Trakt.loggedIn) _future = Trakt.lists();
  }

  Future<void> _refresh() async {
    final f = Trakt.lists();
    setState(() => _future = f);
    try {
      await f;
    } catch (_) {}
  }

  Future<void> _openTraktSettings() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const TraktScreen()));
    if (!mounted) return;
    setState(() => _future = Trakt.loggedIn ? Trakt.lists() : null);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final f = _future;
    if (!Trakt.loggedIn || f == null) {
      return _Empty(
        icon: Icons.link_off,
        text: 'اربط حسابك مع Trakt لتظهر قوائمك المخصصة هنا.',
        action: FilledButton(onPressed: _openTraktSettings, child: const Text('ربط Trakt')),
      );
    }
    return FutureBuilder<List<TraktList>>(
      future: f,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (s.hasError) {
          return _Empty(
            icon: Icons.error_outline,
            text: 'تعذر التحميل: ${s.error}',
            action: OutlinedButton(onPressed: _refresh, child: const Text('إعادة المحاولة')),
          );
        }
        final lists = s.data ?? const [];
        if (lists.isEmpty) {
          return const _Empty(icon: Icons.list_alt, text: 'ما عندك قوائم مخصصة على Trakt.');
        }
        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: lists.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final l = lists[i];
              return ListTile(
                leading: const Icon(Icons.video_library_outlined),
                title: Text(l.name),
                subtitle: Text('${l.count} عنصر'),
                trailing: Icon(chevronIcon),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => TraktListScreen(list: l)),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget? action;
  const _Empty({required this.icon, required this.text, this.action});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Colors.white38),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}
