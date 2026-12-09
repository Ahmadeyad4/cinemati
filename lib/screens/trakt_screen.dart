import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/account.dart';
import '../core/episode_alerts.dart';
import '../core/models.dart';
import '../core/trakt.dart';
import '../core/trakt_history.dart';
import '../core/trakt_manage.dart';
import '../core/trakt_ratings.dart';
import '../core/trakt_sync.dart';
import '../widgets/poster_metrics.dart';
import '../widgets/poster_row.dart';

/// ربط الحساب مع Trakt: تسجيل دخول، مزامنة قائمتي، إدارة القوائم المخصصة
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
  List<int> _home = TraktStore.homeLists.toList(); // القوائم المعروضة بالرئيسية (بالترتيب)
  bool _recs = TraktStore.homeRecs;
  bool _cal = TraktStore.homeCalendar;
  bool _upNext = TraktStore.homeUpNext;
  bool _hide = TraktStore.homeHideWatched;
  bool _only = TraktManage.traktOnly;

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
    EpisodeAlerts.disable(); // نلغي إشعارات الحلقات المجدولة لهذا الحساب
    TraktRatings.reset();
    await TraktManage.setTraktOnly(false);
    if (mounted) {
      setState(() {
        _lists = null;
        _home = [];
        _recs = false;
        _cal = false;
        _upNext = true; // الافتراضي بعد مسح الجلسة
        _hide = true;
        _only = false;
      });
    }
  }

  void _setOnly(bool v) {
    setState(() => _only = v);
    TraktManage.setTraktOnly(v);
    // إذا ما فعّلت أي صف للرئيسية، الشاشة راح تطلع فاضية: نفعّل الترشيحات تلقائياً
    if (v && !_recs && _home.isEmpty && !_cal && !_upNext) {
      setState(() => _recs = true);
      TraktStore.setHomeRecs(true);
      _snack('فعّلت ترشيحات Trakt حتى ما تكون الرئيسية فاضية');
    }
  }

  void _refreshLists() {
    if (mounted) setState(() => _lists = Trakt.lists());
  }

  /// نموذج إنشاء/تعديل قائمة. يرجع null عند الإلغاء.
  Future<({String name, String desc, bool priv})?> _listForm({TraktList? existing}) async {
    final name = TextEditingController(text: existing?.name ?? '');
    final desc = TextEditingController(text: existing?.description ?? '');
    var priv = existing == null ? true : existing.privacy != 'public';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Directionality(
          textDirection: L10n.dir,
          child: AlertDialog(
            title: Text(existing == null ? 'قائمة جديدة' : 'تعديل القائمة'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(
                  controller: name,
                  autofocus: true,
                  maxLength: 60,
                  decoration: InputDecoration(labelText: tr('اسم القائمة'), border: OutlineInputBorder()),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: desc,
                  maxLines: 2,
                  decoration: InputDecoration(labelText: tr('وصف (اختياري)'), border: OutlineInputBorder()),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('قائمة خاصة'),
                  subtitle: const Text('ما يشوفها غيرك'),
                  value: priv,
                  onChanged: (v) => set(() => priv = v),
                ),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text(existing == null ? 'إنشاء' : 'حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
    final n = name.text.trim();
    final d = desc.text.trim();
    name.dispose();
    desc.dispose();
    if (ok != true || n.isEmpty) return null;
    return (name: n, desc: d, priv: priv);
  }

  Future<void> _createList() async {
    final f = await _listForm();
    if (f == null) return;
    try {
      await TraktManage.createList(f.name, description: f.desc, isPrivate: f.priv);
      _snack('تم إنشاء "${f.name}"');
      _refreshLists();
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _editList(TraktList l) async {
    final f = await _listForm(existing: l);
    if (f == null) return;
    try {
      await TraktManage.updateList(l.id, name: f.name, description: f.desc, isPrivate: f.priv);
      _snack('تم حفظ التعديل');
      _refreshLists();
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _deleteList(TraktList l) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => Directionality(
        textDirection: L10n.dir,
        child: AlertDialog(
          title: Text('حذف "${l.name}"؟'),
          content: const Text('تنحذف القائمة من حسابك على Trakt نهائياً. الأفلام والمسلسلات نفسها ما تنحذف.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await TraktManage.deleteList(l.id);
      if (_home.contains(l.id)) {
        if (mounted) setState(() => _home = _home.where((x) => x != l.id).toList());
        await TraktStore.setHomeLists(List<int>.of(_home));
      }
      _snack('حُذفت "${l.name}"');
      _refreshLists();
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _openList(TraktList l) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => TraktListScreen(list: l)));
    _refreshLists(); // عدد العناصر ممكن تغيّر
  }

  void _move(int id, int delta) {
    final i = _home.indexOf(id);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= _home.length) return;
    setState(() {
      final list = [..._home];
      final t = list[i];
      list[i] = list[j];
      list[j] = t;
      _home = list;
    });
    TraktStore.setHomeLists(List<int>.of(_home));
  }

  void _listActions(TraktList l) {
    final pos = _home.indexOf(l.id);
    showModalBottomSheet(
      context: context,
      builder: (c) => SafeArea(
        child: Directionality(
          textDirection: L10n.dir,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: const Icon(Icons.edit_note),
              title: const Text('فتح القائمة وتعديل عناصرها'),
              onTap: () {
                Navigator.pop(c);
                _openList(l);
              },
            ),
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: const Text('تعديل الاسم والوصف'),
              onTap: () {
                Navigator.pop(c);
                _editList(l);
              },
            ),
            if (pos > 0)
              ListTile(
                leading: const Icon(Icons.arrow_upward),
                title: const Text('تقديم بالرئيسية'),
                onTap: () {
                  Navigator.pop(c);
                  _move(l.id, -1);
                },
              ),
            if (pos >= 0 && pos < _home.length - 1)
              ListTile(
                leading: const Icon(Icons.arrow_downward),
                title: const Text('تأخير بالرئيسية'),
                onTap: () {
                  Navigator.pop(c);
                  _move(l.id, 1);
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('حذف القائمة', style: TextStyle(color: Colors.redAccent)),
              onTap: () {
                Navigator.pop(c);
                _deleteList(l);
              },
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Trakt')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
        children: _body(),
      ),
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
        child: SwitchListTile(
          secondary: const Icon(Icons.cloud_sync),
          title: const Text('الاعتماد الكامل على Trakt'),
          subtitle: const Text('الرئيسية تعرض ترشيحاتك وقوائمك من Trakt فقط، بدون الرائج وكتالوجات الإضافات'),
          value: _only,
          onChanged: _setOnly,
        ),
      ),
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
          secondary: const Icon(Icons.skip_next),
          title: const Text('الحلقة التالية بالرئيسية'),
          subtitle: const Text('لكل مسلسل تتابعه: الحلقة اللي بعد آخر وحدة شفتها، اضغط وتشتغل'),
          value: _upNext,
          onChanged: (v) {
            setState(() => _upNext = v);
            TraktStore.setHomeUpNext(v);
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
          title: const Text('إخفاء اللي شفته'),
          subtitle: const Text('الأفلام المشاهدة والمسلسلات اللي خلّصت كل حلقاتها، من ترشيحات Trakt وقوائمك وقائمتي'),
          value: _hide,
          onChanged: (v) {
            setState(() => _hide = v);
            TraktStore.setHomeHideWatched(v);
            TraktHistory.version.value++; // يحدّث صف قائمتي بالرئيسية
          },
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 4),
        child: Row(children: [
          Expanded(child: Text('قوائمي', style: Theme.of(context).textTheme.titleLarge)),
          FilledButton.tonalIcon(
            icon: const Icon(Icons.add),
            label: const Text('قائمة جديدة'),
            onPressed: _createList,
          ),
        ]),
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(
          'فعّل المفتاح لعرض القائمة بالرئيسية. اضغط للفتح، واضغط مطولاً لتعديل القائمة أو حذفها أو تغيير ترتيبها.',
          style: TextStyle(fontSize: 12, color: Colors.white54),
        ),
      ),
      FutureBuilder<List<TraktList>>(
        future: _lists,
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done) {
            return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
          }
          if (s.hasError) return Text('تعذر التحميل: ${s.error}');
          final lists = s.data ?? const <TraktList>[];
          if (lists.isEmpty) return const Text('ما عندك قوائم مخصصة على Trakt');
          return Column(children: [
            for (final l in lists)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.list_alt),
                  title: Text(l.name),
                  subtitle: Text(
                    '${l.count} عنصر${_home.contains(l.id) ? ' • رقم ${_home.indexOf(l.id) + 1} بالرئيسية' : ''}',
                  ),
                  trailing: Switch(
                    value: _home.contains(l.id),
                    onChanged: (v) {
                      setState(() {
                        final list = [..._home];
                        if (v) {
                          if (!list.contains(l.id)) list.add(l.id);
                        } else {
                          list.remove(l.id);
                        }
                        _home = list;
                      });
                      TraktStore.setHomeLists(List<int>.of(_home));
                    },
                  ),
                  onTap: () => _openList(l),
                  onLongPress: () => _listActions(l),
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

/// محتويات قائمة مخصصة من Trakt: عرض + إخفاء المشاهَد + وضع تعديل (حذف عناصر)
class TraktListScreen extends StatefulWidget {
  final TraktList list;
  const TraktListScreen({super.key, required this.list});

  @override
  State<TraktListScreen> createState() => _TraktListScreenState();
}

class _TraktListScreenState extends State<TraktListScreen> {
  List<MapEntry<TraktEntry, MetaItem>>? _items;
  Object? _error;
  bool _edit = false;
  bool _hide = TraktStore.homeHideWatched;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final entries = await Trakt.listItems(widget.list.id);
      final res = await TraktSync.resolve(entries);
      if (mounted) {
        setState(() {
          _items = res;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _remove(MapEntry<TraktEntry, MetaItem> e) async {
    final messenger = ScaffoldMessenger.of(context);
    final before = _items!;
    final idx = before.indexOf(e);
    setState(() {
      final l = [...before];
      l.remove(e);
      _items = l;
    });
    try {
      await TraktManage.removeFromList(widget.list.id, e.key);
      messenger.showSnackBar(SnackBar(content: Text('حُذف "${e.value.name}" من القائمة')));
    } catch (err) {
      // فشل الحذف: نرجّع العنصر مكانه
      if (mounted && _items != null) {
        setState(() {
          final l = [..._items!];
          l.insert(idx < 0 ? l.length : idx.clamp(0, l.length), e);
          _items = l;
        });
      }
      messenger.showSnackBar(SnackBar(content: Text('$err')));
    }
  }

  Widget _card(MapEntry<TraktEntry, MetaItem> e) => Stack(
        children: [
          PosterCard(item: e.value),
          if (_edit)
            Positioned(
              top: 4,
              right: 4,
              child: Material(
                color: Colors.black87,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => _remove(e),
                  child: const Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(Icons.close, size: 18, color: Colors.redAccent),
                  ),
                ),
              ),
            ),
        ],
      );

  Widget _body() {
    if (_error != null) return Center(child: Text('تعذر التحميل: $_error'));
    final all = _items;
    if (all == null) return const Center(child: CircularProgressIndicator());
    if (all.isEmpty) return const Center(child: Text('القائمة فارغة'));
    final shown = _hide ? [for (final e in all) if (!TraktHistory.isEntryHidden(e.key)) e] : all;
    final hidden = all.length - shown.length;
    // شبكة بعرض الشاشة كاملاً (نفس شاشة المكتبة): كانت Wrap بعرض المحتوى فقط فتطلع البوسترات مزاحة وتترك فراغ جنب الشاشة
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (_edit)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('اضغط ✕ على أي عنصر لحذفه من القائمة', style: TextStyle(color: Colors.white54)),
                ),
              if (hidden > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text('أُخفي $hidden عنصر شفته', style: const TextStyle(color: Colors.white54)),
                ),
            ]),
          ),
        ),
        if (shown.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(padding: EdgeInsets.all(24), child: Center(child: Text('كل عناصر القائمة شفتها'))),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.paddingOf(context).bottom),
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
                  child: _card(shown[i]),
                ),
                childCount: shown.length,
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.list.name),
        actions: [
          IconButton(
            tooltip: tr(_hide ? 'إظهار اللي شفته' : 'إخفاء اللي شفته'),
            icon: Icon(_hide ? Icons.visibility_off : Icons.visibility_outlined),
            onPressed: () {
              setState(() => _hide = !_hide);
              TraktStore.setHomeHideWatched(_hide);
              TraktHistory.version.value++;
            },
          ),
          IconButton(
            tooltip: tr(_edit ? 'تم' : 'تعديل القائمة'),
            icon: Icon(_edit ? Icons.done : Icons.edit_outlined),
            onPressed: () => setState(() => _edit = !_edit),
          ),
        ],
      ),
      body: _body(),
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
