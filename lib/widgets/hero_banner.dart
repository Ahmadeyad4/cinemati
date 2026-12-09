import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../core/models.dart';
import '../core/tmdb.dart';
import '../core/watchlist_store.dart';
import '../screens/details_screen.dart';
import '../screens/streams_screen.dart';
import 'localized_item.dart';
import 'shimmer.dart';

const _bg = Color(0xFF0B0B10);

/// بانر كبير بأول الرئيسية: يتقلّب تلقائياً بين أشهر العناصر.
/// يمتد خلف الـ AppBar الشفاف، فلازم الشاشة تستخدم extendBodyBehindAppBar.
class HeroBanner extends StatefulWidget {
  final Future<List<MetaItem>> future;
  const HeroBanner({super.key, required this.future});

  @override
  State<HeroBanner> createState() => _HeroBannerState();
}

class _HeroBannerState extends State<HeroBanner> {
  final _page = PageController();
  Timer? _timer;
  int _index = 0;
  int _count = 0;
  bool _busy = false;

  @override
  void dispose() {
    _timer?.cancel();
    _page.dispose();
    super.dispose();
  }

  void _startTimer() {
    _timer?.cancel();
    if (_count < 2) return;
    _timer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (!mounted || !_page.hasClients) return;
      _page.animateToPage(
        (_index + 1) % _count,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeInOut,
      );
    });
  }

  void _details(MetaItem item) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => DetailsScreen(item: item)));
  }

  /// الفيلم: نجيب معرّف IMDb ونفتح شاشة المصادر مباشرة. المسلسل: شاشة التفاصيل (يحتاج اختيار حلقة).
  Future<void> _play(MetaItem item) async {
    if (item.type != 'movie') {
      _details(item);
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    String? imdb;
    try {
      imdb = item.isTmdb ? await Tmdb.imdbId(item) : (item.id.startsWith('tt') ? item.id : null);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _busy = false);
    if (imdb == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ما لقيت معرّف IMDb لهذا الفيلم')),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StreamsScreen(title: item.name, type: 'movie', videoId: imdb!, poster: item.poster),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final top = mq.padding.top + kToolbarHeight;
    final height = (mq.size.height * 0.58).clamp(380.0, 560.0);

    return FutureBuilder<List<MetaItem>>(
      future: widget.future,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) {
          return SizedBox(height: height, child: const SkeletonBox(radius: 0));
        }
        final items = [
          for (final i in s.data ?? const <MetaItem>[])
            if (i.background != null) i
        ].take(6).toList();
        // ما كو بيانات (مثلاً مفتاح TMDB ناقص): نترك مسافة بس حتى ما يتغطى أول صف بالـ AppBar
        if (s.hasError || items.isEmpty) return SizedBox(height: top);

        if (_count != items.length) {
          _count = items.length;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _startTimer();
          });
        }

        return SizedBox(
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              PageView.builder(
                controller: _page,
                itemCount: items.length,
                onPageChanged: (i) {
                  setState(() => _index = i);
                  _startTimer(); // نعيد العدّ حتى ما يقلب مباشرة بعد سحب المستخدم
                },
                itemBuilder: (_, i) => _slide(items[i]),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 10,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < items.length; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == _index ? 18 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: i == _index ? Colors.white : Colors.white38,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _slide(MetaItem item) {
    return Stack(
      fit: StackFit.expand,
      children: [
        CachedNetworkImage(
          imageUrl: item.background!,
          fit: BoxFit.cover,
          errorWidget: (_, __, ___) => Container(color: Colors.grey.shade900),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black54, Colors.transparent, Color(0x330B0B10), _bg],
              stops: [0.0, 0.3, 0.6, 1.0],
            ),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 28,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              LocalizedItem(
                item: item,
                builder: (_, loc) => Text(
                  loc.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    shadows: const [Shadow(blurRadius: 8, color: Colors.black87)],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  if (item.year != null) _chip(item.year!),
                  if (item.year != null) const SizedBox(width: 8),
                  _chip(item.type == 'series' ? 'مسلسل' : 'فيلم'),
                ],
              ),
              LocalizedItem(
                item: item,
                builder: (_, loc) => loc.description?.isNotEmpty == true
                    ? Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          loc.description!,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, height: 1.4, color: Colors.white70),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  FilledButton.icon(
                    icon: _busy
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : Icon(item.type == 'movie' ? Icons.play_arrow : Icons.info_outline),
                    label: Text(item.type == 'movie' ? 'تشغيل' : 'التفاصيل'),
                    onPressed: () => _play(item),
                  ),
                  const SizedBox(width: 8),
                  ValueListenableBuilder<Box>(
                    valueListenable: WatchlistStore.box.listenable(),
                    builder: (_, __, ___) {
                      final saved = WatchlistStore.contains(item);
                      return IconButton.filledTonal(
                        tooltip: tr(saved ? 'إزالة من قائمتي' : 'أريد مشاهدته'),
                        icon: Icon(saved ? Icons.bookmark : Icons.bookmark_add_outlined),
                        onPressed: () async {
                          final added = await WatchlistStore.toggle(item);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(added ? 'أضيف إلى قائمتي' : 'أزيل من قائمتي'),
                            duration: const Duration(seconds: 1),
                          ));
                        },
                      );
                    },
                  ),
                  if (item.type == 'movie') ...[
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: tr('التفاصيل'),
                      icon: const Icon(Icons.info_outline),
                      onPressed: () => _details(item),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _chip(String t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.white12,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(t, style: const TextStyle(fontSize: 12)),
      );
}
