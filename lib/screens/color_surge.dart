import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A wash of [color] that surges out from the middle of [context]'s widget and
/// fades, while the theme itself blends to its new colours underneath.
void colorSurge(BuildContext context, Color color) {
  final box = context.findRenderObject() as RenderBox?;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (box == null || !box.hasSize || overlay == null) return;
  final origin = box.localToGlobal(box.size.center(Offset.zero));
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) =>
        _Surge(origin: origin, color: color, onDone: () => entry.remove()),
  );
  overlay.insert(entry);
}

class _Surge extends StatefulWidget {
  final Offset origin;
  final Color color;
  final VoidCallback onDone;
  const _Surge({
    required this.origin,
    required this.color,
    required this.onDone,
  });
  @override
  State<_Surge> createState() => _SurgeState();
}

class _SurgeState extends State<_Surge> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  )..forward().whenComplete(widget.onDone);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedBuilder(
      animation: _c,
      builder: (_, _) => CustomPaint(
        size: Size.infinite,
        painter: _SurgePainter(widget.origin, widget.color, _c.value),
      ),
    ),
  );
}

class _SurgePainter extends CustomPainter {
  final Offset origin;
  final Color color;
  final double t;
  _SurgePainter(this.origin, this.color, this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final reach = [
      Offset.zero,
      Offset(size.width, 0),
      Offset(0, size.height),
      Offset(size.width, size.height),
    ].map((c) => (c - origin).distance).reduce(math.max);
    final radius = reach * Curves.easeOutCubic.transform(t);
    final fade = 0.5 * (1 - Curves.easeIn.transform(t));
    canvas.drawCircle(
      origin,
      radius,
      Paint()..color = color.withValues(alpha: fade),
    );
  }

  @override
  bool shouldRepaint(_SurgePainter o) => o.t != t;
}
