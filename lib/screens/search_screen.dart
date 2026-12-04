import 'dart:async';
import 'package:flutter/material.dart';
import '../core/models.dart';
import '../core/tmdb.dart';
import '../widgets/poster_row.dart';

/// بحث عن أفلام ومسلسلات (TMDB). ينفّذ البحث بعد ما توقف عن الكتابة نص ثانية.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  Future<List<MetaItem>>? _future;

  void _run(String v) {
    setState(() => _future = v.trim().isEmpty ? null : Tmdb.search(v));
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () => _run(v));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _ctrl,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: 'ابحث عن فيلم أو مسلسل',
            border: InputBorder.none,
          ),
          onChanged: _onChanged,
          onSubmitted: (v) {
            _debounce?.cancel();
            _run(v);
          },
        ),
        actions: [
          if (_ctrl.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear),
              onPressed: () {
                _ctrl.clear();
                _run('');
              },
            ),
        ],
      ),
      body: _future == null
          ? const Center(child: Text('اكتب اسم فيلم أو مسلسل'))
          : FutureBuilder<List<MetaItem>>(
              future: _future,
              builder: (context, s) {
                if (s.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (s.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('تعذر البحث: ${s.error}', textAlign: TextAlign.center),
                    ),
                  );
                }
                final items = s.data ?? const <MetaItem>[];
                if (items.isEmpty) return const Center(child: Text('ما لكينا نتائج'));
                return GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 150,
                    mainAxisExtent: 250,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                  ),
                  itemCount: items.length,
                  itemBuilder: (_, i) => PosterCard(item: items[i]),
                );
              },
            ),
    );
  }
}
