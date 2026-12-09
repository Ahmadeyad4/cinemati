import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../core/trakt.dart';
import '../core/trakt_dropped.dart';
import '../core/trakt_history.dart';
import '../core/trakt_progress.dart';
import '../core/watchlist_store.dart';
import 'poster_metrics.dart';
import 'poster_row.dart';

/// صف "قائمتي" (أريد مشاهدته) بالرئيسية. يتحدث لحاله، ويختفي إذا فارغ.
/// إذا مربوط مع Trakt وخيار "إخفاء اللي شفته" شغّال، الأفلام المشاهدة والمسلسلات المكتملة
/// ما تظهر هنا (تبقى بالقائمة نفسها، بس مخفية من الرئيسية).
class WatchlistRow extends StatelessWidget {
  const WatchlistRow({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Box>(
      valueListenable: WatchlistStore.box.listenable(),
      builder: (context, _, __) => AnimatedBuilder(
        // يتحدّث لما تتغيّر المشاهدة أو يوصل تقدّم المسلسلات من Trakt
        animation: Listenable.merge([TraktHistory.version, TraktProgress.version, TraktDropped.version]),
        builder: (context, _) {
          final hide = Trakt.loggedIn && TraktStore.homeHideWatched;
          final items = [
            for (final m in WatchlistStore.items())
              if (!(hide && TraktHistory.isItemHidden(m))) m
          ];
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
      ),
    );
  }
}
