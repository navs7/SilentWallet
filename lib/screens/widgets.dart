import 'package:flutter/material.dart';

import '../theme.dart';
import '../util.dart';

/// A category's icon on a soft rounded square of its own colour.
class IconBox extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  final bool solid;
  const IconBox(
    this.icon,
    this.color, {
    super.key,
    this.size = 36,
    this.solid = false,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    // category colours are pastels: deepen them on light, lift them on dark
    final strong = Color.lerp(color, Colors.black, 0.3)!;
    final fg = solid
        ? Colors.white
        : (dark ? Color.lerp(color, Colors.white, 0.25)! : strong);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: solid ? strong : color.withValues(alpha: dark ? 0.26 : 0.18),
        borderRadius: BorderRadius.circular(size * 0.33),
      ),
      child: Icon(icon, size: size * 0.54, color: fg),
    );
  }
}

const kTilesPerRow = 5;

/// Height of an [IconTile]: icon box plus two lines of its small label.
double iconTileHeight(BuildContext context) =>
    38 + MediaQuery.textScalerOf(context).scale(10) * 2.3;

/// One cell of a five-across category grid.
class IconTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final bool selected;
  final bool editing;
  final VoidCallback? onTap;
  const IconTile({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    this.selected = false,
    this.editing = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = DefaultTextStyle.of(context).style.copyWith(
      fontSize: 10,
      height: 1.15,
      letterSpacing: -0.1,
      color: cs.onSurface,
      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
    );
    return Material(
      color: selected ? cs.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: SizedBox(
          height: iconTileHeight(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(1, 3, 1, 0),
            child: Column(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    IconBox(icon, color, size: 30, solid: selected),
                    if (editing)
                      Positioned(
                        right: -9,
                        top: -3,
                        child: Icon(
                          Icons.edit_outlined,
                          size: 13,
                          color: cs.primary,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                LayoutBuilder(
                  builder: (context, box) {
                    // shrink rather than break a long word in the middle
                    final p = TextPainter(
                      text: TextSpan(text: label, style: style),
                      textDirection: TextDirection.ltr,
                      textScaler: MediaQuery.textScalerOf(context),
                    )..layout();
                    final word = p.minIntrinsicWidth;
                    p.dispose();
                    return Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: word > box.maxWidth
                          ? style.copyWith(fontSize: 10 * box.maxWidth / word)
                          : style,
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Equal-width cells, [kTilesPerRow] to a row.
class TileGrid extends StatelessWidget {
  final List<Widget> children;
  const TileGrid({super.key, required this.children});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = (box.maxWidth / kTilesPerRow).floorToDouble();
      return SizedBox(
        width: box.maxWidth,
        child: Wrap(
          runSpacing: 2,
          children: [for (final c in children) SizedBox(width: w, child: c)],
        ),
      );
    },
  );
}

/// "₹39,035.50" with the paise drawn smaller.
class BigMoney extends StatelessWidget {
  final int paise;
  final Color color;
  final double size;
  const BigMoney(this.paise, {super.key, required this.color, this.size = 36});

  @override
  Widget build(BuildContext context) {
    final s = money(paise);
    final dot = s.lastIndexOf('.');
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text.rich(
        TextSpan(
          text: s.substring(0, dot),
          children: [
            TextSpan(
              text: s.substring(dot),
              style: TextStyle(
                fontSize: size * 0.6,
                color: color.withValues(alpha: 0.65),
              ),
            ),
          ],
        ),
        style: TextStyle(
          fontSize: size,
          fontWeight: FontWeight.w700,
          letterSpacing: -1,
          color: color,
          fontFeatures: kTabularFigures,
        ),
      ),
    );
  }
}

/// The deep-coloured summary card at the top of a page. Text on it is white.
class HeroCard extends StatelessWidget {
  final List<Widget> children;
  const HeroCard({super.key, required this.children});

  @override
  Widget build(BuildContext context) => Card(
    color: AppColors.of(context).hero,
    margin: const EdgeInsets.fromLTRB(10, 4, 10, 4),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Colors.white),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

/// Small caption over a value, as used on a [HeroCard].
class HeroStat extends StatelessWidget {
  final String label;
  final String value;
  final bool end;
  const HeroStat(this.label, this.value, {super.key, this.end = false});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
      Text(
        value,
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          fontFeatures: kTabularFigures,
        ),
      ),
    ],
  );
}
