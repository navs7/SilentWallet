import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../core/models.dart';
import '../theme.dart';
import '../util.dart';
import 'motion.dart';
import 'tx_list.dart' show TxTile;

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

TextStyle _bigStyle(double size, Color color) => TextStyle(
  fontSize: size,
  fontWeight: FontWeight.w700,
  letterSpacing: -1,
  color: color,
  fontFeatures: kTabularFigures,
);

TextStyle _paiseStyle(double size, Color color) =>
    TextStyle(fontSize: size * 0.6, color: color.withValues(alpha: 0.65));

/// "₹39,035.50" with the paise drawn smaller; its digits roll when it changes.
class RollingMoney extends StatelessWidget {
  final int paise;
  final Color color;
  final double size;
  const RollingMoney(
    this.paise, {
    super.key,
    required this.color,
    this.size = 36,
  });

  @override
  Widget build(BuildContext context) {
    final s = money(paise);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: RollingText(
        s,
        value: paise.abs(),
        style: _bigStyle(size, color),
        minorFrom: s.lastIndexOf('.'),
        minorStyle: _paiseStyle(size, color),
      ),
    );
  }
}

/// The deep-coloured summary card at the top of a page. Text on it is white.
class HeroCard extends StatelessWidget {
  final List<Widget> children;
  final VoidCallback? onTap;
  final Widget? corner; // a button in the top right
  const HeroCard({super.key, required this.children, this.onTap, this.corner});

  @override
  Widget build(BuildContext context) => Card(
    color: AppColors.of(context).hero,
    margin: const EdgeInsets.fromLTRB(10, 4, 10, 4),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    clipBehavior: Clip.antiAlias,
    child: Stack(
      children: [
        InkWell(
          onTap: onTap,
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
        ),
        // in line with the 3-dot buttons of the list rows below
        if (corner != null) Positioned(top: 0, right: 4, child: corner!),
      ],
    ),
  );
}

/// Small caption over a value, as used on a [HeroCard].
class HeroStat extends StatelessWidget {
  static const _statStyle = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w600,
    fontFeatures: kTabularFigures,
  );
  final String label;
  final String value;
  final bool end;
  final int rolling; // the amount in [value]: its digits roll when it changes
  const HeroStat(
    this.label,
    this.value, {
    super.key,
    this.end = false,
    required this.rolling,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
      // a long amount shrinks rather than being cut
      FittedBox(
        fit: BoxFit.scaleDown,
        child: RollingText(
          value,
          value: rolling,
          style: _statStyle.copyWith(color: Colors.white),
        ),
      ),
    ],
  );
}

/// Backup state, first on the page: losing the phone loses everything.
class BackupHero extends StatelessWidget {
  final DateTime? last;
  final bool due;
  final String button;
  final VoidCallback? onPressed;
  const BackupHero({
    super.key,
    required this.last,
    required this.due,
    required this.button,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return HeroCard(
      children: [
        Row(
          children: [
            Icon(
              due
                  ? Icons.warning_amber_rounded
                  : last == null
                  ? Icons.backup_outlined
                  : Icons.check_circle_outline,
              size: 18,
              color: colors.accent,
            ),
            const SizedBox(width: 6),
            const Text(
              'Last backup',
              style: TextStyle(fontSize: 13, color: Colors.white70),
            ),
          ],
        ),
        Text(
          last == null ? 'Never' : DateFormat('d MMM yyyy').format(last!),
          style: const TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.8,
          ),
        ),
        Text(
          due
              ? 'Your data exists only on this phone. Export an encrypted backup.'
              : last == null
              ? 'On a new phone? Restore your backup file first.'
              : 'Saved at ${DateFormat('h:mm a').format(last!)}, encrypted with your password.',
          style: const TextStyle(fontSize: 12, color: Colors.white70),
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('backup-button'),
          style: FilledButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: colors.hero,
          ),
          onPressed: onPressed,
          child: Text(button),
        ),
      ],
    );
  }
}

/// A caption over one card of related settings.
class SettingsSection extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final bool dividers;
  const SettingsSection(
    this.title,
    this.children, {
    super.key,
    this.dividers = true,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 14, 24, 2),
        child: Text(title, style: Theme.of(context).textTheme.titleSmall),
      ),
      Card(
        clipBehavior: Clip.antiAlias,
        // roomier than the app-wide compact rows: few settings, tapped rarely
        child: ListTileTheme.merge(
          minVerticalPadding: 10,
          child: Column(
            children: [
              for (final (n, c) in children.indexed) ...[
                if (dividers && n > 0) const Divider(height: 1),
                c,
              ],
            ],
          ),
        ),
      ),
    ],
  );
}

/// The unfolded panel: a soft wash of the category colour around the same rows
/// as on Transactions, so each one shows its extras and opens for editing.
class TxEntries extends StatelessWidget {
  final List<Tx> txs;
  final Color color;
  final int limit;
  final EdgeInsets margin;
  const TxEntries({
    super.key,
    required this.txs,
    required this.color,
    required this.limit,
    this.margin = const EdgeInsets.fromLTRB(0, 2, 0, 8),
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final shown = txs.take(limit).toList();
    return Padding(
      key: const Key('cat-entries'),
      padding: margin,
      // a Material, not a Container: tap ripples must show on the wash
      child: Material(
        color: color.withValues(alpha: dark ? 0.12 : 0.10),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: ListTileTheme.merge(
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          horizontalTitleGap: 10,
          child: Column(
            children: [
              for (var i = 0; i < shown.length; i++) ...[
                if (i > 0) Divider(height: 1, color: cs.outlineVariant),
                TxTile(tx: shown[i], dated: true),
              ],
              if (txs.length > limit)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Latest $limit of ${txs.length}',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [TxEntries] in its own scroll area, so a long list does not push the rows
/// below it off the screen.
class ScrollingEntries extends StatefulWidget {
  final List<Tx> txs;
  final Color color;
  final int? limit;
  const ScrollingEntries({
    super.key,
    required this.txs,
    required this.color,
    this.limit,
  });
  @override
  State<ScrollingEntries> createState() => _ScrollingEntriesState();
}

class _ScrollingEntriesState extends State<ScrollingEntries> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxHeight: 280),
    child: Scrollbar(
      controller: _scroll,
      child: SingleChildScrollView(
        controller: _scroll,
        child: TxEntries(
          txs: widget.txs,
          color: widget.color,
          limit: widget.limit ?? widget.txs.length,
          margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        ),
      ),
    ),
  );
}

/// The icon and colour choices of a category or a goal.
class IconColorPicker extends StatelessWidget {
  final String icon;
  final int color;
  final ValueChanged<String> onIcon;
  final ValueChanged<int> onColor;
  const IconColorPicker({
    super.key,
    required this.icon,
    required this.color,
    required this.onIcon,
    required this.onColor,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Icon'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in categoryIcons.entries)
              InkWell(
                onTap: () => onIcon(e.key),
                borderRadius: BorderRadius.circular(24),
                child: CircleAvatar(
                  backgroundColor: icon == e.key
                      ? cs.primary
                      : cs.surfaceContainerHighest,
                  child: Icon(
                    e.value,
                    color: icon == e.key ? cs.onPrimary : null,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        const Text('Colour'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final col in categoryColors)
              InkWell(
                onTap: () => onColor(col),
                borderRadius: BorderRadius.circular(24),
                child: CircleAvatar(
                  radius: 18,
                  backgroundColor: Color(col),
                  child: color == col
                      ? const Icon(Icons.check, color: Colors.white)
                      : null,
                ),
              ),
          ],
        ),
      ],
    );
  }
}
