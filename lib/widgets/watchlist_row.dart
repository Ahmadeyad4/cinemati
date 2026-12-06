import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../core/watchlist_store.dart';
import 'poster_metrics.dart';
import 'poster_row.dart';

/// صف "قائمتي" (أريد مشاهدته) بالرئيسية. يتحدث لحاله، ويختفي إذا فارغ.
class WatchlistRow extends StatelessWidget {
  const WatchlistRow({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Box>(
      valueListenable: WatchlistStore.box.listenable(),
      builder: (context, _, __) {
        final items = WatchlistStore.items();
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text('قائمتي', style: Theme.of(context).textTheme.titleLarge),
            ),
            SizedBox(
              height: posterRowHeight(context),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, i) => PosterCard(item: items[i]),
              ),
            ),
          ],
        );
      },
    );
  }
}
