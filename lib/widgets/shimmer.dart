import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import 'poster_metrics.dart';

/// يعطي لوناً ينبض بين درجتين، لاستخدامه بهياكل التحميل (Skeleton)
class Pulse extends StatefulWidget {
  final Widget Function(BuildContext context, Color color) builder;
  const Pulse({super.key, required this.builder});

  @override
  State<Pulse> createState() => _PulseState();
}

class _PulseState extends State<Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (ctx, _) => widget.builder(
        ctx,
        Color.lerp(const Color(0xFF1A1A22), const Color(0xFF2A2A35), Curves.easeInOut.transform(_c.value))!,
      ),
    );
  }
}

class SkeletonBox extends StatelessWidget {
  final double? width;
  final double? height;
  final double radius;
  const SkeletonBox({super.key, this.width, this.height, this.radius = 8});

  @override
  Widget build(BuildContext context) {
    return Pulse(
      builder: (_, c) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(radius)),
      ),
    );
  }
}

/// صف بوسترات وهمية أثناء التحميل (بنفس قياس PosterCard)
class PosterSkeletonRow extends StatelessWidget {
  const PosterSkeletonRow({super.key});

  @override
  Widget build(BuildContext context) {
    final w = posterWidth(context);
    return Pulse(
      builder: (_, c) => ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: 8,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, __) => SizedBox(
          width: w,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: w,
                height: w * 1.5,
                decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(8)),
              ),
              const SizedBox(height: 8),
              Container(
                width: w * 0.7,
                height: 12,
                decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
