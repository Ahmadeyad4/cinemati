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
          final items = s.data ?? const <DirectoryEntry>[];
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'التطبيق بحد ذاته فارغ من المحتوى. الإضافات هي اللي تجيب القوائم والمصادر والترجمات. '
                'اضغط على أي إضافة لتثبيتها.',
              ),
              const SizedBox(height: 12),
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
