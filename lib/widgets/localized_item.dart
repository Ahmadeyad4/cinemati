import 'package:flutter/material.dart';
import '../core/models.dart';
import '../core/tmdb.dart';

/// يعرض عنصراً (فيلم/مسلسل) باسمه ووصفه بلغة التطبيق الحالية.
/// العناصر المخزّنة أو الجاية من الإضافات تنعرض فوراً بلغتها القديمة، ثم تتبدل
/// أول ما توصل الترجمة من TMDB (والنتيجة تنحفظ بالكاش فما تتكرر الطلبات).
class LocalizedItem extends StatefulWidget {
  final MetaItem item;
  final Widget Function(BuildContext context, MetaItem item) builder;
  const LocalizedItem({super.key, required this.item, required this.builder});

  @override
  State<LocalizedItem> createState() => _LocalizedItemState();
}

class _LocalizedItemState extends State<LocalizedItem> {
  late MetaItem _cur;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(LocalizedItem old) {
    super.didUpdateWidget(old);
    if (old.item.id != widget.item.id || old.item.type != widget.item.type) _resolve();
  }

  void _resolve() {
    final src = widget.item;
    _cur = Tmdb.localizedNow(src);
    if (Tmdb.needsLocalize(src)) {
      Tmdb.localize(src).then((m) {
        if (mounted && widget.item.id == src.id && m.lang != src.lang) setState(() => _cur = m);
      });
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _cur);
}
