import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';

/// بطاقة تنتقل لها بالريموت (D-pad) وتتكبّر وتظهر لها حدود وقت التحديد
class FocusCard extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  const FocusCard({super.key, required this.child, this.onTap, this.onLongPress});

  @override
  State<FocusCard> createState() => _FocusCardState();
}

class _FocusCardState extends State<FocusCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onFocusChange: (f) => setState(() => _focused = f),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedScale(
        scale: _focused ? 1.08 : 1.0,
        duration: const Duration(milliseconds: 150),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _focused ? Colors.white : Colors.transparent, width: 3),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
