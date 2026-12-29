import 'dart:math';

import 'package:flutter/material.dart';

import 'widgets.dart';

/// One choice in an [AppDropdown].
class AppOption<T> {
  final T value;
  final String label;
  final IconData icon;
  final Color? color; // of the icon tile; the theme's primary when null
  const AppOption(this.value, this.label, this.icon, [this.color]);
}

/// The frame shared by every field that opens a list of choices.
InputDecoration dropdownDecoration(
  BuildContext context,
  String label, {
  bool open = false,
}) {
  final cs = Theme.of(context).colorScheme;
  OutlineInputBorder line(Color c, double w) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: c, width: w),
  );
  final border = open ? line(cs.primary, 1.6) : line(cs.outlineVariant, 1);
  return InputDecoration(
    labelText: label,
    filled: true,
    fillColor: cs.surfaceContainer,
    border: border,
    enabledBorder: border,
    contentPadding: const EdgeInsets.fromLTRB(
      10,
      14,
      8,
      14,
    ), // clear of the label
  );
}

/// The same frame for a typed field of an editor sheet.
InputDecoration fieldDecoration(
  BuildContext context,
  String label, {
  String? prefixText,
  String? helperText,
  String? errorText,
}) {
  final frame = dropdownDecoration(context, label);
  return frame.copyWith(
    prefixText: prefixText,
    helperText: helperText,
    errorText: errorText,
    focusedBorder: dropdownDecoration(context, label, open: true).border,
    contentPadding: const EdgeInsets.all(18),
  );
}

/// The arrow of such a field; it turns over while the list is open.
class DropdownChevron extends StatelessWidget {
  final bool open;
  const DropdownChevron({super.key, this.open = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AnimatedRotation(
      turns: open ? 0.5 : 0,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: cs.primaryContainer,
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.expand_more, size: 18, color: cs.primary),
      ),
    );
  }
}

/// A form field that opens a themed menu as wide as itself.
class AppDropdown<T> extends StatefulWidget {
  final String label;
  final T value;
  final List<AppOption<T>> options;
  final ValueChanged<T> onChanged;
  const AppDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  @override
  State<AppDropdown<T>> createState() => _AppDropdownState<T>();
}

class _AppDropdownState<T> extends State<AppDropdown<T>> {
  late T _value = widget.value;
  bool _open = false;

  @override
  void didUpdateWidget(AppDropdown<T> old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value) _value = widget.value;
  }

  Widget _row(AppOption<T> o, {required bool inMenu, bool tile = true}) {
    final cs = Theme.of(context).colorScheme;
    final selected = inMenu && o.value == _value;
    final row = Row(
      children: [
        if (tile) ...[
          IconBox(o.icon, o.color ?? cs.primary, size: 28),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Text(
            o.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? cs.onPrimaryContainer : cs.onSurface,
            ),
          ),
        ),
        if (selected)
          Icon(
            Icons.check_rounded,
            size: 18,
            color: cs.primary,
            semanticLabel: 'Selected',
          ),
      ],
    );
    if (!inMenu) return row;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: selected ? cs.primaryContainer : null,
        borderRadius: BorderRadius.circular(12),
      ),
      child: row,
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.options.where((o) => o.value == _value).firstOrNull;
    return LayoutBuilder(
      builder: (context, box) {
        final width = max(box.maxWidth, 200.0);
        // boxed in a record: a menu takes a bare null to mean "dismissed"
        return PopupMenuButton<(T,)>(
          tooltip: widget.label,
          position: PopupMenuPosition.under,
          offset: const Offset(0, 4),
          constraints: BoxConstraints(
            minWidth: width,
            maxWidth: width,
            maxHeight: 360,
          ),
          borderRadius: BorderRadius.circular(14),
          onOpened: () => setState(() => _open = true),
          onCanceled: () => setState(() => _open = false),
          onSelected: (picked) {
            setState(() {
              _value = picked.$1;
              _open = false;
            });
            widget.onChanged(picked.$1);
          },
          itemBuilder: (_) => [
            for (final o in widget.options)
              PopupMenuItem(
                value: (o.value,),
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: _row(o, inMenu: true),
              ),
          ],
          child: InputDecorator(
            isEmpty: current == null,
            decoration: dropdownDecoration(context, widget.label, open: _open),
            child: Row(
              children: [
                Expanded(
                  child: current == null
                      ? const SizedBox(height: 28)
                      // a narrow box gives the icon's room to the name
                      : SizedBox(
                          height: 28,
                          child: _row(
                            current,
                            inMenu: false,
                            tile: box.maxWidth >= 200,
                          ),
                        ),
                ),
                const SizedBox(width: 6),
                DropdownChevron(open: _open),
              ],
            ),
          ),
        );
      },
    );
  }
}
