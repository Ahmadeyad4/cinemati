import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/account.dart';
import '../core/models.dart';
import '../core/trakt.dart';
import '../core/trakt_history.dart';
import '../core/trakt_ratings.dart';
import '../core/trakt_sync.dart';
import '../widgets/poster_row.dart';

/// ربط الحساب مع Trakt: تسجيل دخول، مزامنة قائمتي، عرض القوائم المخصصة
class TraktScreen extends StatefulWidget {
  const TraktScreen({super.key});

  @override
  State<TraktScreen> createState() => _TraktScreenState();
}

class _TraktScreenState extends State<TraktScreen> {
  DeviceCode? _code;
  bool _cancel = false;
  bool _syncing = false;
  Future<List<TraktList>>? _lists;
  Set<int> _home = TraktStore.homeLists.toSet(); // القوائم المعروضة بالرئيسية
  bool _recs = TraktStore.homeRecs;
  bool _cal = TraktStore.homeCalendar;
  bool _hide = TraktStore.homeHideWatched;

  @override
  void initState() {
    super.initState();
    if (Trakt.loggedIn) _lists = Trakt.lists();
  }

  @override
  void dispose() {
    _cancel = true;
    super.dispose();
  }

  void _snack(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _login() async {
    _cancel = false;
    try {
      final c = await Trakt.startLogin();
      if (!mounted) return;
      setState(() => _code = c);
      launchUrl(Uri.parse(c.url), mode: LaunchMode.externalApplication);
      final ok = await Trakt.pollLogin(c, cancelled: () => _cancel);
      if (!mounted) return;
      setState(() => _code = null);
      if (ok) {
        setState(() => _lists = Trakt.lists());
        await _sync();
      }
    } catch (e) {
      if (mounted) setState(() => _code = null);
      _snack('$e');
    }
  }

  Future<void> _sync() async {
    setState(() => _syncing = true);
    try {
      _snack(await TraktSync.syncWatchlist());
    } catch (e) {
      _snack('$e');
      if (!Trakt.loggedIn && mounted) setState(() {});
    }
    if (mounted) setState(() => _syncing = false);
  }

  Future<void> _logout() async {
    await Trakt.logout();
    TraktHistory.reset(); // نمسح كاش المشاهدة الخاص بالحساب
    TraktRatings.reset();
    if (mounted) {
      setState(() {
        _lists = null;
        _home = {};
        _recs = false;
        _cal = false;
        _hide = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Trakt')),
      body: ListView(padding: const EdgeInsets.all(16), children: _body()),
    );
  }

  List<Widget> _body() {
    if (!Trakt.configured) {
      return const [
        Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text('مفتاح Trakt (TRAKT_CLIENT_ID) غير مضاف بالبناء.'),
          ),
        ),
      ];
    }
    if (!Trakt.loggedIn) return [_loginCard()];
    return [
      Card(
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: Colors.grey.shade800,
            backgroundImage: Account.avatar,
            child: Account.avatar == null ? const Icon(Icons.person) : null,
          ),
          title: Text(Account.fromTrakt
              ? Account.name
              : (TraktStore.username.isEmpty ? 'مربوط مع Trakt' : TraktStore.username)),
          subtitle: const Text('قائمتي وما شاهدته يتزامنون مع Trakt'),
          trailing: TextButton(onPressed: _logout, child: const Text('خروج')),
        ),
      ),
      const SizedBox(height: 8),
      Card(
        child: ListTile(
          leading: _syncing
              ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.sync),
          title: const Text('مزامنة الآن (القائمة + المشاهدة)'),
          onTap: _syncing ? null : _sync,
        ),
      ),
      const SizedBox(height: 8),
      Card(
        child: SwitchListTile(
          secondary: const Icon(Icons.auto_awesome),
          title: const Text('ترشيحات Trakt بالرئيسية'),
          subtitle: const Text('أفلام ومسلسلات مقترحة لك'),
          value: _recs,
          onChanged: (v) {
            setState(() => _recs = v);
            TraktStore.setHomeRecs(v);
          },
        ),
      ),
      Card(
        child: SwitchListTile(
          secondary: const Icon(Icons.event),
          title: const Text('حلقات قادمة بالرئيسية'),
          subtitle: const Text('مسلسلاتك اللي تتابعها: أقرب حلقة خلال 7 أيام'),
          value: _cal,
          onChanged: (v) {
            setState(() => _cal = v);
            TraktStore.setHomeCalendar(v);
          },
        ),
      ),
      Card(
        child: SwitchListTile(
          secondary: const Icon(Icons.visibility_off_outlined),
          title: const Text('إخفاء الأفلام اللي شفتها'),
          subtitle: const Text('من ترشيحات Trakt وقوائمك بالرئيسية'),
          value: _hide,
          onChanged: (v) {
            setState(() => _hide = v);
            TraktStore.setHomeHideWatched(v);
          },
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 4),
        child: Text('قوائمي', style: Theme.of(context).textTheme.titleLarge),
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text('فعّل المفتاح لعرض القائمة بالشاشة الرئيسية', style: TextStyle(fontSize: 12, color: Colors.white54)),
      ),
      FutureBuilder<List<TraktList>>(
        future: _lists,
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done) {
            return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
          }
          if (s.hasError) return Text('تعذر التحميل: ${s.error}');
          final lists = s.data ?? const [];
          if (lists.isEmpty) return const Text('ما عندك قوائم مخصصة على Trakt');
          return Column(children: [
            for (final l in lists)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.list_alt),
                  title: Text(l.name),
                  subtitle: Text('${l.count} عنصر'),
                  trailing: Switch(
                    value: _home.contains(l.id),
                    onChanged: (v) {
                      setState(() => v ? _home.add(l.id) : _home.remove(l.id));
                      TraktStore.setHomeLists(_home.toList());
                    },
                  ),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TraktListScreen(list: l))),
                ),
              ),
          ]);
        },
      ),
    ];
  }

  Widget _loginCard() {
    final c = _code;
    if (c == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            const Text('اربط حسابك مع Trakt حتى تتزامن قائمتك وقوائمك المخصصة.'),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.login),
              label: const Text('تسجيل الدخول بـ Trakt'),
              onPressed: _login,
            ),
          ]),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          const Text('افتح الرابط وأدخل هذا الرمز:'),
          const SizedBox(height: 12),
          SelectableText(
            c.userCode,
            style: const TextStyle(fontSize: 34, fontWeight: FontWeight.bold, letterSpacing: 4),
            textDirection: TextDirection.ltr,
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.copy),
              label: const Text('نسخ'),
              onPressed: () => Clipboard.setData(ClipboardData(text: c.userCode)),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.open_in_new),
              label: const Text('فتح صفحة التفعيل'),
              onPressed: () => launchUrl(Uri.parse(c.url), mode: LaunchMode.externalApplication),
            ),
          ]),
          const SizedBox(height: 16),
          const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 10),
            Text('بانتظار التفعيل...'),
          ]),
          TextButton(
            onPressed: () => setState(() {
              _cancel = true;
              _code = null;
            }),
            child: const Text('إلغاء'),
          ),
        ]),
      ),
    );
  }
}

/// محتويات قائمة مخصصة من Trakt
class TraktListScreen extends StatelessWidget {
  final TraktList list;
  const TraktListScreen({super.key, required this.list});

  Future<List<MetaItem>> _load() async {
    final entries = await Trakt.listItems(list.id);
    return [for (final e in await TraktSync.resolve(entries)) e.value];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(list.name)),
      body: FutureBuilder<List<MetaItem>>(
        future: _load(),
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (s.hasError) return Center(child: Text('تعذر التحميل: ${s.error}'));
          final items = s.data ?? const [];
          if (items.isEmpty) return const Center(child: Text('القائمة فارغة'));
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 12,
              runSpacing: 16,
              children: [for (final m in items) PosterCard(item: m)],
            ),
          );
        },
      ),
    );
  }
}

/// نافذة "أضف إلى قائمة Trakt" من صفحة التفاصيل
Future<void> showAddToTraktList(BuildContext context, MetaItem item) async {
  final messenger = ScaffoldMessenger.of(context);
  await showModalBottomSheet(
    context: context,
    builder: (c) => SafeArea(
      child: FutureBuilder<List<TraktList>>(
        future: Trakt.lists(),
        builder: (c, s) {
          if (s.connectionState != ConnectionState.done) {
            return const SizedBox(height: 140, child: Center(child: CircularProgressIndicator()));
          }
          if (s.hasError) return Padding(padding: const EdgeInsets.all(24), child: Text('${s.error}'));
          final lists = s.data ?? const [];
          if (lists.isEmpty) {
            return const Padding(padding: EdgeInsets.all(24), child: Text('ما عندك قوائم مخصصة على Trakt'));
          }
          return ListView(shrinkWrap: true, children: [
            const Padding(padding: EdgeInsets.all(16), child: Text('أضف إلى قائمة Trakt')),
            for (final l in lists)
              ListTile(
                leading: const Icon(Icons.playlist_add),
                title: Text(l.name),
                onTap: () async {
                  Navigator.pop(c);
                  try {
                    await Trakt.addToList(l.id, item);
                    messenger.showSnackBar(SnackBar(content: Text('أضيف إلى ${l.name}')));
                  } catch (e) {
                    messenger.showSnackBar(SnackBar(content: Text('$e')));
                  }
                },
              ),
          ]);
        },
      ),
    ),
  );
}
