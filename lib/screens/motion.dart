import 'package:flutter/material.dart';

bool motionless(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context);

/// Text whose digits roll like an odometer when it changes. At rest it is one
/// plain [Text], so it reads, finds and wraps like any other.
class RollingText extends StatefulWidget {
  final String text;
  final int value; // decides whether the digits roll up or down
  final TextStyle style;
  final int? minorFrom; // from this character on, [minorStyle] applies
  final TextStyle? minorStyle;
  const RollingText(
    this.text, {
    super.key,
    required this.value,
    required this.style,
    this.minorFrom,
    this.minorStyle,
  });

  @override
  State<RollingText> createState() => _RollingTextState();
}

class _RollingTextState extends State<RollingText>
    with SingleTickerProviderStateMixin {
  static const _roll = Duration(milliseconds: 520);
  late final _ctl = AnimationController(vsync: this);
  // where each digit started, counted from the right so the units stay units
  List<double> _from = const [];
  bool _up = true;
  bool _first = true;
  Duration _delay = Duration.zero;

  static int? _digit(String c) => int.tryParse(c);

  double _position(int fromRight, int target, double t) {
    final a = fromRight < _from.length ? _from[fromRight] : 0.0;
    final d = _up ? (target - a) % 10 : -((a - target) % 10);
    return a + d * t;
  }

  double get _t => Interval(
    _delay.inMilliseconds / (_delay + _roll).inMilliseconds,
    1,
    curve: Curves.easeOutCubic,
  ).transform(_ctl.value);

  List<double> _positions(String text) {
    final t = _t;
    final chars = text.split('');
    return [
      for (var i = 0; i < chars.length; i++)
        switch (_digit(chars[chars.length - 1 - i])) {
          final d? => _position(i, d, t),
          null => 0.0,
        },
    ];
  }

  void _start() {
    if (motionless(context)) {
      _ctl.value = 1;
    } else {
      // coming back from another page: let it get out of the way first
      final returning =
          ModalRoute.of(context)?.secondaryAnimation?.isAnimating ?? false;
      _delay = returning ? const Duration(milliseconds: 200) : Duration.zero;
      _ctl.duration = _delay + _roll;
      _ctl.forward(from: 0);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_first) {
      _first = false;
      _start();
    }
  }

  @override
  void didUpdateWidget(RollingText old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    _from = _positions(old.text); // carry on from what is on screen
    _up = widget.value >= old.value;
    _start();
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  TextStyle _styleAt(int i) =>
      widget.minorFrom != null && i >= widget.minorFrom!
      ? widget.style.merge(widget.minorStyle)
      : widget.style;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _ctl,
    builder: (context, _) {
      final text = widget.text;
      if (_ctl.value == 1) {
        final cut = widget.minorFrom ?? text.length;
        return Text.rich(
          TextSpan(
            text: text.substring(0, cut),
            children: [
              if (cut < text.length)
                TextSpan(text: text.substring(cut), style: widget.minorStyle),
            ],
          ),
          style: widget.style,
          maxLines: 1,
        );
      }
      final at = _positions(text);
      return Semantics(
        label: text,
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            for (var i = 0; i < text.length; i++)
              _digit(text[i]) == null
                  ? Text(text[i], style: _styleAt(i))
                  : _column(at[text.length - 1 - i], text[i], _styleAt(i)),
          ],
        ),
      );
    },
  );

  Widget _column(double at, String target, TextStyle style) {
    final low = at.floor();
    final part = at - low;
    Widget digit(int d, double dy) => FractionalTranslation(
      translation: Offset(0, dy),
      child: Text('${d % 10}', style: style),
    );
    return ClipRect(
      child: Stack(
        children: [
          // gives the column its size and baseline
          Opacity(opacity: 0, child: Text(target, style: style)),
          digit(low, -part),
          digit(low + 1, 1 - part),
        ],
      ),
    );
  }
}

/// Folds its child away, then says so.
class Collapsing extends StatefulWidget {
  final bool leaving;
  final VoidCallback? onGone;
  final Widget child;
  const Collapsing({
    super.key,
    required this.leaving,
    required this.child,
    this.onGone,
  });

  @override
  State<Collapsing> createState() => _CollapsingState();
}

class _CollapsingState extends State<Collapsing>
    with SingleTickerProviderStateMixin {
  // the first part waits, so the edit screen is out of the way
  late final _ctl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );
  late final _size = ReverseAnimation(
    CurvedAnimation(
      parent: _ctl,
      curve: const Interval(0.4, 1, curve: Curves.easeInOutCubic),
    ),
  );
  bool _started = false;
  bool _seen = false;

  void _sync() {
    if (widget.leaving == _started) return;
    _started = widget.leaving;
    if (!_started) {
      _ctl.value = 0;
      return;
    }
    // already gone when first built (a row far off screen): nothing to watch
    if (!_seen || motionless(context)) _ctl.duration = Duration.zero;
    _ctl.forward().then((_) {
      if (mounted) widget.onGone?.call();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
    _seen = true;
  }

  @override
  void didUpdateWidget(Collapsing old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: widget.leaving,
    child: SizeTransition(
      sizeFactor: _size,
      alignment: Alignment.topCenter,
      child: FadeTransition(opacity: _size, child: widget.child),
    ),
  );
}
