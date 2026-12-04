import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// iOS 主屏编辑态的轻微抖动。
class Jiggle extends StatefulWidget {
  const Jiggle({
    super.key,
    required this.active,
    required this.child,
    this.phase = 0,
    this.amplitude = 0.022,
  });

  final bool active;
  final Widget child;
  final double phase;
  final double amplitude;

  @override
  State<Jiggle> createState() => _JiggleState();
}

class _JiggleState extends State<Jiggle> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant Jiggle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _sync();
  }

  void _sync() {
    if (widget.active) {
      _controller.repeat(reverse: true);
    } else {
      _controller.stop();
      _controller.value = 0.5;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return widget.child;
    return AnimatedBuilder(
      animation: _controller,
      builder: (BuildContext context, Widget? child) {
        final double wave = math.sin(
          _controller.value * math.pi * 2 + widget.phase,
        );
        return Transform.rotate(angle: wave * widget.amplitude, child: child);
      },
      child: widget.child,
    );
  }
}
