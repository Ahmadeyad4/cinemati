import 'package:flutter/material.dart';
import '../core/addon.dart';
import '../core/addon_directory.dart';
import '../core/addon_store.dart';

/// "اكتشف الإضافات": قائمة مقترحة بتثبيت بضغطة وحدة
class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key});

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  late final Future<List<DirectoryEntry>> _future = AddonDirectory.load();
  final Set<String> _busy = {};
  final _search = TextEditingController();
  String _query = '';
  String? _tag; // null = الكل

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static const _tagNames = {
    'catalog': 'كتالوج',
    'subtitles': 'ترجمات',
    'streams': 'مصادر تشغيل',
  };

  bool _installed(DirectoryEntry e) => AddonStore.urls.contains(AddonClient.normalize(e.url));

  void _snack(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _install(DirectoryEntry e) async {
    setState(() => _busy.add(e.url));
    try {
      await AddonClient.fetchManifest(e.url); // نتأكد إنها تشتغل قبل الحفظ
      await AddonStore.add(AddonClient.normalize(e.url));
      _snack('تم تثبيت ${e.name}');
    } catch (err) {
      _snack('تعذر التثبيت: $err');
    }
    if (mounted) setState(() => _busy.remove(e.url));
  }

  List<DirectoryEntry> _filter(List<DirectoryEntry> all) {
    final q = _query.trim().toLowerCase();
    return all.where((e) {
      if (_tag != null && !e.tags.contains(_tag)) return false;
      if (q.isEmpty) return true;
      final hay = [e.name, e.description, e.url, ...e.tags.map((t) => _tagNames[t] ?? t)].join(' ').toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('اكتشف الإضافات')),
      body: FutureBuilder<List<DirectoryEntry>>(
        future: _future,
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final all = s.data ?? const <DirectoryEntry>[];
          final items = _filter(all);
          final looksLikeUrl = _query.trim().startsWith('http');
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'ابحث عن إضافة بالاسم أو الوصف',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _search.clear();
                            setState(() => _query = '');
                          },
                        ),
                  border: const OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('الكل'),
                    selected: _tag == null,
                    onSelected: (_) => setState(() => _tag = null),
                  ),
                  for (final t in _tagNames.entries)
                    ChoiceChip(
                      label: Text(t.value),
                      selected: _tag == t.key,
                      onSelected: (_) => setState(() => _tag = _tag == t.key ? null : t.key),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (_query.isEmpty && _tag == null)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'التطبيق بحد ذاته فارغ من المحتوى. الإضافات هي اللي تجيب القوائم والمصادر والترجمات. '
                    'اضغط على أي إضافة لتثبيتها.',
                  ),
                ),
              if (looksLikeUrl)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.link),
                    title: const Text('تثبيت هذا الرابط كإضافة'),
                    subtitle: Text(_query.trim(), maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: _busy.contains(_query.trim())
                        ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.download),
                    onTap: _busy.contains(_query.trim())
                        ? null
                        : () => _install(DirectoryEntry(name: 'الإضافة', description: '', url: _query.trim())),
                  ),
                ),
              if (items.isEmpty && !looksLikeUrl)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: Text('ما لكينا إضافة بهذا الاسم')),
                ),
              for (final e in items)
                Card(
                  child: ListTile(
                    title: Text(e.name),
                    subtitle: Text(
                      [e.description, if (e.tags.isNotEmpty) e.tags.map((t) => _tagNames[t] ?? t).join(' • ')]
                          .where((x) => x.isNotEmpty)
                          .join('\n'),
                    ),
                    isThreeLine: e.tags.isNotEmpty,
                    trailing: _busy.contains(e.url)
                        ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                        : Icon(_installed(e) ? Icons.check_circle : Icons.download, color: _installed(e) ? Colors.green : null),
                    onTap: (_installed(e) || _busy.contains(e.url)) ? null : () => _install(e),
                  ),
                ),
              const SizedBox(height: 8),
              const Text('عندك رابط إضافة ثانية؟ ضيفها يدوياً من شاشة الإضافات.'),
            ],
          );
        },
      ),
    );
  }
}
