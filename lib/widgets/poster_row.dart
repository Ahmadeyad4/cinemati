import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../core/models.dart';
import '../screens/details_screen.dart';
import 'focus_card.dart';
import 'shimmer.dart';

class PosterRow extends StatelessWidget {
  final String title;
  final Future<List<MetaItem>> future;
  const PosterRow({super.key, required this.title, required this.future});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
        ),
        SizedBox(
          height: 250,
          child: FutureBuilder<List<MetaItem>>(
            future: future,
            builder: (context, s) {
              if (s.connectionState != ConnectionState.done) {
                return const PosterSkeletonRow();
              }
              if (s.hasError) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('تعذر التحميل: ${s.error}'),
                );
              }
              final items = s.data ?? const [];
              if (items.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('فارغ'));
              return ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, i) => PosterCard(item: items[i]),
              );
            },
          ),
        ),
      ],
    );
  }
}

class PosterCard extends StatelessWidget {
  final MetaItem item;
  const PosterCard({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    return FocusCard(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => DetailsScreen(item: item)),
      ),
      child: SizedBox(
        width: 130,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: item.poster != null
                  ? CachedNetworkImage(
                      imageUrl: item.poster!,
                      width: 130,
                      height: 195,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) => _placeholder(),
                    )
                  : _placeholder(),
            ),
            const SizedBox(height: 4),
            Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }

  Widget _placeholder() => Container(
        width: 130,
        height: 195,
        color: Colors.grey.shade900,
        child: const Icon(Icons.movie, size: 40),
      );
}
