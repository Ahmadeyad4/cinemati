import 'package:flutter/material.dart';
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
  void dispose() {
    _ctrl.dispose();
    super.dispose();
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
      await AddonStore.add(AddonClient.normalize(text));
      _ctrl.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تمت إضافة ${m.name}')));
      }
    } catch (e) {
      _error = 'رابط غير صالح: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final urls = AddonStore.urls;
    return Scaffold(
      appBar: AppBar(
        title: const Text('الإضافات'),
        actions: [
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
                      hintText: 'الصق رابط الإضافة (manifest.json)',
                      errorText: _error,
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
                    itemBuilder: (_, i) => ListTile(
                      title: Text(urls[i], maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          await AddonStore.remove(urls[i]);
                          setState(() {});
                        },
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
