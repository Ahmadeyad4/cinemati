import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import 'package:flutter/services.dart';
import '../core/addon.dart';
import '../core/addon_search.dart';
import '../core/addon_store.dart';
import 'discover_screen.dart';

class AddonsScreen extends StatefulWidget {
  const AddonsScreen({super.key});

  @override
  State<AddonsScreen> createState() => _AddonsScreenState();
}

class _AddonsScreenState extends State<AddonsScreen> {
  final _ctrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fillMissingNames();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _snack(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  /// إضافات مثبّتة قبل هذا التحديث ما عدها اسم محفوظ: نجيبه من الـ manifest مرة وحدة
  Future<void> _fillMissingNames() async {
    final missing = AddonStore.urls.where((u) => AddonStore.nameOf(u) == null).toList();
    if (missing.isEmpty) return;
    await Future.wait(missing.map((u) async {
      try {
        final m = await AddonClient.fetchManifest(u);
        await AddonStore.setName(u, m.name);
      } catch (_) {}
    }));
    if (mounted) setState(() {});
  }

  Future<void> _add() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final m = await AddonClient.fetchManifest(text); // نتأكد إنه manifest صالح
      await AddonStore.add(AddonClient.normalize(text), name: m.name);
      _ctrl.clear();
      _snack('تمت إضافة ${m.name}');
    } catch (e) {
      _error = 'رابط غير صالح: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  String _label(String url) => AddonStore.nameOf(url) ?? 'إضافة';

  Future<void> _copy(String text, String msg) async {
    await Clipboard.setData(ClipboardData(text: text));
    _snack(msg);
  }

  /// كل الإضافات: اسم + رابط، جاهزة للإرسال أو للحفظ (مثلاً برسائلك المحفوظة بالتلكرام)
  String _allAsText() => AddonStore.urls.map((u) => '${_label(u)}\n$u').join('\n\n');

  /// يلصق نص فيه روابط (مثل اللي نسخته من "نسخ الكل") ويثبّت كل الروابط الصالحة
  Future<void> _importFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    final links = RegExp(r'(?:https?|stremio)://\S+')
        .allMatches(text)
        .map((m) => m.group(0)!)
        .map(AddonClient.normalize)
        .toSet()
        .where((u) => !AddonStore.urls.contains(u))
        .toList();
    if (links.isEmpty) {
      _snack('ما لقيت روابط جديدة بالنسخ');
      return;
    }
    setState(() => _busy = true);
    var ok = 0;
    var fail = 0;
    for (final u in links) {
      try {
        final m = await AddonClient.fetchManifest(u);
        await AddonStore.add(u, name: m.name);
        ok++;
      } catch (_) {
        fail++;
      }
    }
    if (mounted) setState(() => _busy = false);
    _snack(fail == 0 ? 'تم استيراد $ok إضافة' : 'تم استيراد $ok وفشل $fail');
  }

  @override
  Widget build(BuildContext context) {
    final urls = AddonStore.urls;
    return Scaffold(
      appBar: AppBar(
        title: const Text('الإضافات'),
        actions: [
          IconButton(
            tooltip: tr('استيراد من النسخ'),
            icon: const Icon(Icons.content_paste_go),
            onPressed: _busy ? null : _importFromClipboard,
          ),
          IconButton(
            tooltip: tr('نسخ كل الإضافات'),
            icon: const Icon(Icons.copy_all),
            onPressed: urls.isEmpty ? null : () => _copy(_allAsText(), 'تم نسخ ${urls.length} إضافة'),
          ),
          TextButton.icon(
            icon: const Icon(Icons.explore),
            label: const Text('اكتشف'),
            onPressed: () => AddonSearch.open(context), // يفتح المتصفح ببحث عن الإضافات
          ),
          TextButton.icon(
            icon: const Icon(Icons.star_outline),
            label: const Text('مقترحة'),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const DiscoverScreen()));
              setState(() {});
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ctrl,
                    decoration: InputDecoration(
                      hintText: tr('الصق رابط الإضافة (manifest.json)'),
                      errorText: _error == null ? null : tr(_error!),
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _add(),
                  ),
                ),
                const SizedBox(width: 8),
                _busy
                    ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                    : FilledButton(onPressed: _add, child: const Text('إضافة')),
              ],
            ),
          ),
          Expanded(
            child: urls.isEmpty
                ? const Center(child: Text('ما كو إضافات مثبّتة'))
                : ListView.builder(
                    itemCount: urls.length,
                    itemBuilder: (_, i) {
                      final u = urls[i];
                      return Card(
                        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        child: ListTile(
                          title: Text(_label(u), style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(u, maxLines: 2, overflow: TextOverflow.ellipsis),
                          ),
                          onTap: () => _copy(u, 'تم نسخ رابط ${_label(u)}'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: tr('نسخ الاسم والرابط'),
                                icon: const Icon(Icons.copy),
                                onPressed: () => _copy('${_label(u)}\n$u', 'تم النسخ'),
                              ),
                              IconButton(
                                tooltip: tr('حذف'),
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () async {
                                  await AddonStore.remove(u);
                                  setState(() {});
                                },
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
