import 'dart:math';

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';

import '../theme.dart';
import '../util.dart';

const _step = 10000; // ₹100 in paise

/// The monthly limit on a slider, with the saved and recent-average amounts
/// marked on the track. All amounts are paise.
class LimitSlider extends StatefulWidget {
  final int value;
  final int? saved, average;
  final ValueChanged<int> onChanged;
  const LimitSlider({
    super.key,
    required this.value,
    required this.saved,
    required this.average,
    required this.onChanged,
  });
  @override
  State<LimitSlider> createState() => _LimitSliderState();
}

class _LimitSliderState extends State<LimitSlider> {
  int _max = 1000000; // ₹10,000, grows as needed and never shrinks
  bool _dragging = false;
  Offset _down = Offset.zero;

  /// Room above the marks; [LimitSlider.value] itself only has to fit.
  void _grow() {
    final need = [
      widget.value,
      (widget.saved ?? 0) * 2,
      (widget.average ?? 0) * 2,
    ].reduce(max);
    const thousand = _step * 10;
    if (need > _max) _max = (need / thousand).ceil() * thousand;
  }

  void _set(num paise) =>
      widget.onChanged(max(_step, (paise / _step).round() * _step));

  @override
  Widget build(BuildContext context) {
    _grow();
    final value = widget.value;
    final saved = widget.saved;
    final average = widget.average;
    final cs = Theme.of(context).colorScheme;
    // under the finger the thumb must not lag; jumps glide
    final glide = _dragging || MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);

    Widget tween(int end, Widget Function(double) child) =>
        TweenAnimationBuilder<double>(
          tween: Tween(end: end.toDouble()),
          duration: glide,
          curve: Curves.easeOutCubic,
          builder: (_, v, _) => child(v),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Limit per month',
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
        Row(
          children: [
            IconButton(
              key: const Key('limit-minus'),
              tooltip: '₹100 less',
              icon: const Icon(Icons.remove),
              onPressed: value <= _step
                  ? null
                  : () => _set((value - 1) ~/ _step * _step),
            ),
            Expanded(
              child: tween(
                value,
                (v) => FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    // whole rupees while gliding, the exact amount at rest
                    money(v == value ? value : v ~/ 100 * 100, compact: true),
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                      fontFeatures: kTabularFigures,
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              key: const Key('limit-plus'),
              tooltip: '₹100 more',
              icon: const Icon(Icons.add),
              onPressed: () => _set((value ~/ _step + 1) * _step),
            ),
          ],
        ),
        Listener(
          onPointerDown: (e) => _down = e.position,
          onPointerMove: (e) {
            // the slop the slider itself uses, so short drags do not trail
            final slop =
                MediaQuery.maybeGestureSettingsOf(context)?.touchSlop ??
                kTouchSlop;
            if (!_dragging && (e.position - _down).distance > slop) {
              setState(() => _dragging = true);
            }
          },
          onPointerUp: (_) => setState(() => _dragging = false),
          onPointerCancel: (_) => setState(() => _dragging = false),
          child: tween(
            _max,
            (top) => tween(
              value,
              (v) => SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackShape: _MarkedTrack(
                    saved: saved == null ? null : saved / top,
                    average: average == null ? null : average / top,
                    color: cs.onSurface,
                  ),
                ),
                child: Slider(
                  key: const Key('budget-amount'),
                  max: top,
                  // a swipe to scroll the sheet must not move the limit
                  allowedInteraction: SliderInteraction.slideThumb,
                  value: v.clamp(0, top),
                  semanticFormatterCallback: (v) =>
                      money(v.round(), compact: true),
                  onChanged: _set,
                  // released at the far end: make room to go higher
                  // [v], not widget.value: a quick flick ends before a rebuild
                  onChangeEnd: (v) {
                    if ((v / _step).round() * _step >= _max) {
                      setState(() => _max *= 2);
                    }
                  },
                ),
              ),
            ),
          ),
        ),
        // the key to the marks; tapping one glides there
        Wrap(
          spacing: 8,
          children: [
            if (saved != null)
              ActionChip(
                key: const Key('budget-saved'),
                avatar: const Icon(Icons.arrow_drop_down),
                label: Text('Saved ${money(saved, compact: true)}'),
                onPressed: () => widget.onChanged(saved),
              ),
            if (average != null)
              ActionChip(
                key: const Key('budget-suggest'),
                avatar: const Icon(Icons.arrow_drop_up),
                label: Text('Recent average ${money(average, compact: true)}'),
                onPressed: () => widget.onChanged(average),
              ),
          ],
        ),
      ],
    );
  }
}

/// The normal track plus a triangle above it (saved) and one below (average),
/// so two close amounts never hide each other.
class _MarkedTrack extends RoundedRectSliderTrackShape {
  final double? saved, average; // 0..1 along the track
  final Color color;
  const _MarkedTrack({
    required this.saved,
    required this.average,
    required this.color,
  });

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );
    final track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    void mark(double? at, double side) {
      if (at == null) return;
      final x = track.left + track.width * at.clamp(0, 1);
      final tip = track.center.dy + side * 11;
      context.canvas.drawPath(
        Path()
          ..moveTo(x, tip)
          ..lineTo(x - 6, tip + side * 8)
          ..lineTo(x + 6, tip + side * 8)
          ..close(),
        Paint()..color = color,
      );
    }

    mark(saved, -1);
    mark(average, 1);
  }
}
