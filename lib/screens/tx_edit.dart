import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/budget.dart';
import '../core/calc.dart';
import '../core/models.dart';
import '../core/repo.dart';
import '../core/search.dart';
import '../services/lock.dart';
import '../theme.dart';
import '../util.dart';
import 'amount_pad.dart';
import 'app_dropdown.dart';
import 'motion.dart';
import 'widgets.dart';

/// Add / edit transaction. The amount is typed on an in-app calculator keypad;
/// its Done key moves on to the note with the phone keyboard open, and the page
/// scrolls if needed so the note and Save stay above that keyboard. With no
/// keyboard showing the page is a fixed layout; the category grid scrolls only
/// if it is taller than the space left.
class TxEditScreen extends StatefulWidget {
  final Tx? existing;

  /// Start a NEW entry pre-filled from this one (the Copy button).
  final Tx? copyOf;
  const TxEditScreen({super.key, this.existing, this.copyOf});
  @override
  State<TxEditScreen> createState() => _TxEditScreenState();
}

class _TxEditScreenState extends State<TxEditScreen>
    with SingleTickerProviderStateMixin {
  late TxType _type;
  final _amountCtl = TextEditingController();
  final _amountFocus = FocusNode();
  final _scroll = ScrollController();
  bool _padOpen = false; // in-app amount keypad showing
  int _gst = 5; // GST rate on the calculator key (long-press switches 5 <-> 18)
  bool _calc = false; // calculator row shown on the keypad
  Frequency? _repeat; // null = does not repeat (new entries only)
  DateTime? _repeatEnd; // optional last date of the repeat
  bool _onFirst = false; // monthly expense: enter it on the 1st
  bool get _repeatsOnFirst =>
      _onFirst && _type == TxType.expense && _repeat == Frequency.monthly;
  final _noteCtl = TextEditingController();
  final _noteFocus = FocusNode();
  final _commentCtl = TextEditingController();
  final _commentFocus = FocusNode();
  bool _commentOpen = false; // the comment box is shown on request
  List<NoteEntry> _history = []; // notes used before, for suggestions
  List<Tx> _monthTxs = []; // the month of _date, for the budget pill
  String? _categoryId;
  String? _accountId;
  String? _toAccountId;
  late DateTime _date;

  String? _receiptName; // already stored (encrypted) file
  Uint8List? _newReceipt; // picked, not yet stored
  bool _receiptRemoved = false;
  Uint8List? _receiptPreview;
  bool _saving = false;
  // fixed, so saving again after a failure overwrites instead of adding twice
  late final _entryId = widget.existing?.id ?? newId();
  late final _newRuleId = newId();
  // Save button: 0 as drawn, 0.3 a spinning circle, 1 a tick
  late final _morph = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void initState() {
    super.initState();
    // Editing fills the page from the entry; copying fills it from the copy
    // draft (but it is saved as a new entry, dated today, without a receipt).
    final t = widget.existing ?? widget.copyOf;
    final repo = context.read<Repo>();
    _type = t?.type ?? TxType.expense;
    _padOpen = t == null; // new transaction: start on the amount keypad
    _amountFocus.addListener(_onAmountFocus);
    _noteFocus.addListener(_onNoteFocus);
    _commentFocus.addListener(_onNoteFocus);
    if (t != null && t.amount > 0) {
      var s = (t.amount / 100).toStringAsFixed(2);
      if (s.endsWith('.00')) {
        s = s.substring(0, s.length - 3);
      } else if (s.endsWith('0')) {
        s = s.substring(0, s.length - 1);
      }
      _amountCtl.text = s;
    }
    _noteCtl.text = t?.note ?? '';
    _commentCtl.text = t?.comment ?? '';
    _commentOpen = _commentCtl.text.isNotEmpty;
    _categoryId = t?.categoryId;
    // New transactions start on the account marked as default.
    _accountId = t?.accountId ?? defaultAccountId(repo.accounts);
    repo.noteHistory().then((h) {
      if (mounted) setState(() => _history = h);
    });
    _toAccountId = t?.toAccountId;
    _date = widget.existing?.date ?? DateTime.now();
    _receiptName = widget.existing?.receipt;
    _loadMonth();
    if (_receiptName != null) {
      repo.readReceipt(_receiptName!).then((b) {
        if (mounted) setState(() => _receiptPreview = b);
      });
    }
  }

  Future<void> _loadMonth() async {
    final repo = context.read<Repo>();
    if (repo.budgets.isEmpty) return;
    final m = monthRange(_date);
    final txs = await repo.txBetween(m.from, m.to);
    if (mounted) setState(() => _monthTxs = txs);
  }

  @override
  void dispose() {
    _amountFocus.removeListener(_onAmountFocus);
    _noteFocus.removeListener(_onNoteFocus);
    _commentFocus.removeListener(_onNoteFocus);
    _morph.dispose();
    _noteCtl.dispose();
    _noteFocus.dispose();
    _commentCtl.dispose();
    _commentFocus.dispose();
    _amountCtl.dispose();
    _amountFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onAmountFocus() {
    if (!mounted) return;
    if (_amountFocus.hasFocus) setState(() => _padOpen = true);
  }

  void _onNoteFocus() {
    if (!mounted) return;
    // rebuilds on blur too: the suggestion row follows the note's focus
    setState(() {
      if (_noteFocus.hasFocus || _commentFocus.hasFocus) _padOpen = false;
    });
  }

  // ---------- amount ----------
  int? get _amountPaise => AmountEntry(_amountCtl.text).paise;

  void _setAmountText(String t) {
    _amountCtl.value = TextEditingValue(
      text: t,
      selection: TextSelection.collapsed(offset: t.length),
    );
  }

  void _press(String key) {
    final e = AmountEntry(_amountCtl.text)..press(key);
    _setAmountText(e.text);
  }

  void _addGst() {
    final e = AmountEntry(_amountCtl.text);
    if (e.addPercent(_gst)) {
      _setAmountText(e.text);
    } else {
      toast(context, 'Enter an amount first.');
    }
  }

  void _equals() {
    final e = AmountEntry(_amountCtl.text);
    if (e.equals()) {
      _setAmountText(e.text);
    } else if (e.hasOperator) {
      toast(context, 'Complete the calculation first.');
    }
  }

  void _closePad() {
    setState(() => _padOpen = false);
    _amountFocus.unfocus();
  }

  /// Done: work out any calculation, then go to the note with the phone
  /// keyboard open (the page scrolls so the note and Save sit above it).
  void _amountDone() {
    final e = AmountEntry(_amountCtl.text);
    if (e.paise == null) {
      toast(context, 'Enter an amount greater than 0.');
      return;
    }
    if (e.hasOperator) _setAmountText(formatAmount(e.value!));
    setState(() => _padOpen = false);
    _amountFocus.unfocus();
    // The note field only exists once the keypad is gone, so focus it after
    // the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _noteFocus.requestFocus();
    });
  }

  void _openPad() {
    setState(() => _padOpen = true);
    _amountFocus.requestFocus();
  }

  // ---------- note / date / receipt ----------
  void _openComment() {
    setState(() => _commentOpen = true);
    // the box may not exist until the next frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _commentFocus.requestFocus();
    });
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (d != null) {
      setState(
        () =>
            _date = DateTime(d.year, d.month, d.day, _date.hour, _date.minute),
      );
      _loadMonth();
    }
  }

  Future<void> _pickReceipt(ImageSource src) async {
    final lock = context.read<LockController>();
    final x = await lock.suspendLock(
      () => ImagePicker().pickImage(
        source: src,
        maxWidth: 1600,
        imageQuality: 75,
      ),
    );
    if (x == null) return;
    final bytes = await x.readAsBytes();
    try {
      await File(x.path).delete(); // don't leave a plain copy in the cache
    } catch (_) {}
    setState(() {
      _newReceipt = bytes;
      _receiptPreview = bytes;
      _receiptRemoved = false;
    });
  }

  bool get _hasReceipt => _receiptPreview != null && !_receiptRemoved;

  void _receiptSheet() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_hasReceipt)
              ListTile(
                leading: const Icon(Icons.visibility),
                title: const Text('View receipt'),
                onTap: () {
                  Navigator.pop(ctx);
                  showDialog(
                    context: context,
                    builder: (_) => Dialog(
                      child: InteractiveViewer(
                        child: Image.memory(_receiptPreview!),
                      ),
                    ),
                  );
                },
              ),
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('Take photo'),
              onTap: () {
                Navigator.pop(ctx);
                _pickReceipt(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Choose from gallery'),
              onTap: () {
                Navigator.pop(ctx);
                _pickReceipt(ImageSource.gallery);
              },
            ),
            if (_hasReceipt)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Remove receipt'),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() {
                    _receiptRemoved = true;
                    _newReceipt = null;
                    _receiptPreview = null;
                  });
                },
              ),
          ],
        ),
      ),
    );
  }

  // ---------- repeat ----------
  bool _dueNow(DateTime next) => Recurring(
    id: '',
    title: '',
    type: _type,
    amount: 0,
    accountId: '',
    frequency: _repeat!,
    nextDue: next,
    anchorDay: next.day,
    onFirst: _repeatsOnFirst,
  ).isDue(dayOf(DateTime.now()));

  void _repeatSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final fmt = DateFormat('d MMM yyyy');
          final cs = Theme.of(ctx).colorScheme;
          void choose(Frequency? f) {
            setState(() {
              _repeat = f;
              if (f == null) _repeatEnd = null;
            });
            set(() {});
          }

          final first = dayOf(_date);
          final next = _repeat == null
              ? null
              : nextOccurrence(first, _repeat!, anchorDay: first.day);
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Repeat', style: Theme.of(ctx).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(
                    'Saves this entry now and adds it again on each date.',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      ChoiceChip(
                        key: const Key('repeat-none'),
                        label: const Text('Does not repeat'),
                        selected: _repeat == null,
                        onSelected: (_) => choose(null),
                      ),
                      for (final f in Frequency.values)
                        ChoiceChip(
                          key: Key('repeat-${f.name}'),
                          label: Text(toBeginningOfSentenceCase(f.name)!),
                          selected: _repeat == f,
                          onSelected: (_) => choose(f),
                        ),
                    ],
                  ),
                  if (_repeat != null) ...[
                    const SizedBox(height: 8),
                    if (_type == TxType.expense && _repeat == Frequency.monthly)
                      SwitchListTile(
                        key: const Key('on-first'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Add on the 1st of the month'),
                        subtitle: const Text('Each entry keeps its own date'),
                        value: _onFirst,
                        onChanged: (v) {
                          setState(() => _onFirst = v);
                          set(() {});
                        },
                      ),
                    ListTile(
                      key: const Key('repeat-end'),
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.event_busy),
                      title: Text(
                        _repeatEnd == null
                            ? 'Ends: never'
                            : 'Ends ${fmt.format(_repeatEnd!)}',
                      ),
                      trailing: _repeatEnd == null
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () {
                                setState(() => _repeatEnd = null);
                                set(() {});
                              },
                            ),
                      onTap: () async {
                        final d = await showDatePicker(
                          context: ctx,
                          initialDate: _repeatEnd ?? next!,
                          firstDate: first,
                          lastDate: DateTime.now().add(
                            const Duration(days: 3650),
                          ),
                        );
                        if (d != null) {
                          setState(() => _repeatEnd = dayOf(d));
                          set(() {});
                        }
                      },
                    ),
                    Text(
                      'Next one: ${fmt.format(next!)}'
                      '${_dueNow(next) ? ' — entries due by now will be added automatically' : ''}',
                      key: const Key('repeat-next'),
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      key: const Key('repeat-done'),
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Done'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ---------- save / delete ----------
  Future<void> _save() async {
    final amt = _amountPaise;
    if (amt == null) return toast(context, 'Enter an amount.');
    if (_accountId == null) {
      return toast(context, 'Create an account first (Accounts tab).');
    }
    if (_type == TxType.transfer && _toAccountId == null) {
      return toast(context, 'Choose the destination account.');
    }
    setState(() => _saving = true);
    final still = motionless(context);
    // shrinks and spins while the writing happens
    if (!still) _morph.animateTo(0.65);
    try {
      await _write(amt);
    } catch (_) {
      if (!mounted) return;
      _morph.value = 0;
      setState(() => _saving = false);
      return toast(context, 'Could not save.');
    }
    if (!mounted) return;
    if (!still) await _morph.animateTo(1);
    // back was pressed meanwhile: popping now would close the page beneath
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.pop(context);
    }
  }

  Future<void> _write(int amt) async {
    final repo = context.read<Repo>();
    final old = widget.existing;
    // No category chosen: file it under "Other" instead of "Uncategorized".
    final categoryId = _type == TxType.transfer
        ? null
        : (_categoryId ?? await repo.otherCategoryId(_type));
    String? receipt = _receiptName;
    if (_newReceipt != null) {
      receipt = await repo.saveReceipt(_newReceipt!);
    } else if (_receiptRemoved) {
      receipt = null;
    }
    // Repeat: besides this entry, create a recurring rule that carries on
    // from the next date (the existing recurring engine adds the later ones).
    String? ruleId;
    if (old == null && _repeat != null && _type != TxType.transfer) {
      final first = dayOf(_date);
      final note = _noteCtl.text.trim();
      ruleId = _newRuleId;
      await repo.saveRecurring(
        Recurring(
          id: ruleId,
          title: note.isNotEmpty
              ? note
              : (repo.category(categoryId)?.name ?? 'Recurring'),
          type: _type,
          amount: amt,
          accountId: _accountId!,
          categoryId: categoryId,
          frequency: _repeat!,
          nextDue: nextOccurrence(first, _repeat!, anchorDay: first.day),
          anchorDay: first.day,
          endDate: _repeatEnd,
          onFirst: _repeatsOnFirst,
        ),
      );
    }
    await repo.saveTx(
      Tx(
        id: _entryId,
        type: _type,
        amount: amt,
        accountId: _accountId!,
        toAccountId: _type == TxType.transfer ? _toAccountId : null,
        categoryId: categoryId,
        note: _noteCtl.text.trim(),
        comment: _commentCtl.text.trim(),
        date: _date,
        receipt: receipt,
        // The first entry of a new repeat is the user's own, so it stays unlinked
        // (linked entries count as automatic and do not silence the reminder).
        recurringId: old?.recurringId,
      ),
    );
    // The entry is saved: a failure below must not report otherwise.
    // Only now: had the save failed, the entry would still need the old photo.
    if (old?.receipt != null && old!.receipt != receipt) {
      try {
        await repo.deleteReceipt(old.receipt!);
      } catch (_) {
        // an unused photo file stays behind
      }
    }
    // a back-dated repeat has entries due already
    if (ruleId != null) {
      try {
        await repo.processRecurring();
      } catch (_) {
        // caught up on the next start
      }
    }
    if (ruleId != null && mounted) {
      toast(
        context,
        'Saved. Repeats ${_repeat!.name} — manage it in Accounts → Recurring.',
      );
    }
  }

  /// Copy: open a NEW entry pre-filled with what is on screen (amount, account,
  /// category, note, comment). It is dated today and has no receipt; the
  /// original is left as it was saved.
  void _copy() {
    final draft = Tx(
      id: newId(),
      type: _type,
      amount: _amountPaise ?? 0,
      accountId: _accountId ?? widget.existing!.accountId,
      toAccountId: _type == TxType.transfer ? _toAccountId : null,
      categoryId: _type == TxType.transfer ? null : _categoryId,
      note: _noteCtl.text.trim(),
      comment: _commentCtl.text.trim(),
      date: DateTime.now(),
    );
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => TxEditScreen(copyOf: draft)),
    );
  }

  Future<void> _delete() async {
    final ok = await confirm(
      context,
      'Delete transaction?',
      'This cannot be undone.',
    );
    if (!ok) return;
    if (!mounted) return;
    await context.read<Repo>().deleteTx(widget.existing!);
    if (mounted) Navigator.pop(context);
  }

  // ---------- UI ----------
  /// The category area: stretches to fill the page normally, but takes just its
  /// natural height while the phone keyboard is open (no empty gap).
  Widget _catsSlot(bool compact, Widget child) =>
      compact ? child : Expanded(child: SingleChildScrollView(child: child));

  Widget _accountDropdown(
    List<Account> accounts,
    String label,
    String? value,
    ValueChanged<String?> onChanged, {
    Key? key,
  }) {
    return AppDropdown<String?>(
      key: key,
      label: label,
      value: value,
      options: [
        for (final a in accounts)
          AppOption(
            a.id,
            a.name,
            accountTypes[a.type] ?? Icons.account_balance_wallet,
          ),
      ],
      onChanged: onChanged,
    );
  }

  /// Draws in from a full-width "Save" to a circle: spinner, then tick.
  Widget _saveButton() => SizedBox(
    height: 46,
    child: LayoutBuilder(
      builder: (context, box) => AnimatedBuilder(
        animation: _morph,
        builder: (context, _) {
          final t = Curves.easeInOutCubic.transform(
            (_morph.value / 0.3).clamp(0.0, 1.0),
          );
          final onPrimary = Theme.of(context).colorScheme.onPrimary;
          return Center(
            child: SizedBox(
              width: box.maxWidth + (46 - box.maxWidth) * t,
              height: 46,
              child: FilledButton(
                // taps are absorbed while saving; disabled would turn it grey
                onPressed: _save,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(46, 46),
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14 + 9 * t),
                  ),
                ),
                child: t < 0.5
                    ? const Text('Save', style: TextStyle(fontSize: 16))
                    : _morph.value <= 0.65
                    ? SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: onPrimary,
                        ),
                      )
                    : Transform.scale(
                        scale: Curves.easeOutBack.transform(
                          ((_morph.value - 0.65) / 0.35).clamp(0.0, 1.0),
                        ),
                        child: const Icon(
                          Icons.check_rounded,
                          key: Key('saved-tick'),
                          size: 26,
                        ),
                      ),
              ),
            ),
          );
        },
      ),
    ),
  );

  /// What the tightest budget on this category or note still allows, counting
  /// the amount being typed.
  Widget _budgetPill(List<Budget> budgets) => ListenableBuilder(
    listenable: Listenable.merge([_amountCtl, _noteCtl]),
    builder: (context, _) {
      final draft = Tx(
        id: '',
        type: _type,
        amount: _amountPaise ?? 0,
        accountId: '',
        categoryId: _categoryId,
        note: _noteCtl.text,
        date: _date,
      );
      int? left;
      var limit = 0; // of the tightest budget
      for (final b in budgets) {
        if (b.isOverall || !budgetCovers(b, draft)) continue;
        final spent = spentOn(b, _monthTxs, excludeId: widget.existing?.id);
        final rest = b.amount - spent - draft.amount;
        if (left == null || rest < left) (left, limit) = (rest, b.amount);
      }
      if (left == null) return const SizedBox.shrink();
      final cs = Theme.of(context).colorScheme;
      final used = limit - left;
      // same thresholds as the Budgets tab
      final state = left < 0
          ? cs.error
          : budgetLevel(used, limit) > 0
          ? AppColors.of(context).warning
          : null;
      return Padding(
        key: const Key('budget-left'),
        padding: const EdgeInsets.only(left: 8),
        // shrinks rather than cutting a money figure short
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: (used / limit).clamp(0.0, 1.0)),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 420),
            curve: Curves.easeOutCubic,
            builder: (context, fill, _) => _pill(
              // the shape changes too, so colour is not the only warning
              state == null ? Icons.savings : Icons.warning_amber_rounded,
              left! < 0
                  ? 'Over ${money(-left, compact: true)}'
                  : '${money(left, compact: true)} left',
              roll: left.abs(),
              color: state,
              flex: false,
              fill: fill,
            ),
          ),
        ),
      );
    },
  );

  /// The pill used for the account and the date.
  Widget _pill(
    IconData icon,
    String label, {
    bool menu = false,
    bool flex = true,
    Color? color,
    double? fill, // 0 to 1: how much of the pill is washed with [color]
    int? roll, // the amount in [label]: its digits roll when it changes
  }) {
    final cs = Theme.of(context).colorScheme;
    final style = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: color,
    );
    final text = roll == null
        ? Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          )
        : RollingText(
            label,
            value: roll,
            style: style.copyWith(fontFeatures: kTabularFigures),
          );
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: fill == null ? cs.surfaceContainer : null,
        gradient: fill == null
            ? null
            : budgetFill(fill, color ?? cs.primary, cs.surfaceContainer),
        border: Border.all(color: cs.outlineVariant),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color ?? cs.primary),
          const SizedBox(width: 6),
          if (flex) Flexible(child: text) else text,
          if (menu) const Icon(Icons.expand_more, size: 16),
        ],
      ),
    );
  }

  /// The amount, centred. It is typed on the in-app keypad.
  Widget _amount() {
    final cs = Theme.of(context).colorScheme;
    final big = TextStyle(
      fontSize: 38,
      fontWeight: FontWeight.w700,
      letterSpacing: -1,
      fontFeatures: kTabularFigures,
      color: _type == TxType.income
          ? AppColors.of(context).income
          : cs.onSurface,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openPad,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '₹',
                style: TextStyle(fontSize: 24, color: cs.onSurfaceVariant),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: IntrinsicWidth(
                  child: TextField(
                    key: const Key('amount-field'),
                    controller: _amountCtl,
                    focusNode: _amountFocus,
                    autofocus: widget.existing == null && widget.copyOf == null,
                    readOnly: true,
                    showCursor: true,
                    enableInteractiveSelection: false,
                    keyboardType:
                        TextInputType.none, // the in-app keypad is used
                    textInputAction: TextInputAction.done,
                    style: big,
                    decoration: InputDecoration(
                      hintText: '0',
                      hintStyle: big.copyWith(color: cs.onSurfaceVariant),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 2),
                    ),
                  ),
                ),
              ),
            ],
          ),
          // live result while a calculation is typed
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _amountCtl,
            builder: (context, v, _) {
              final e = AmountEntry(v.text);
              final r = e.hasOperator ? e.value : null;
              if (r == null) return const SizedBox.shrink();
              return Text(
                key: const Key('amount-result'),
                '= ₹ ${formatAmount(r)}',
                style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _noteField() => SizedBox(
    height: 44,
    child: TextField(
      key: const Key('note-field'),
      controller: _noteCtl,
      focusNode: _noteFocus,
      maxLines: 1,
      keyboardType: TextInputType.text, // normal keyboard for notes
      textInputAction: TextInputAction.next,
      textCapitalization: TextCapitalization.sentences,
      style: const TextStyle(fontSize: 15),
      onSubmitted: (_) => _openComment(),
      onTapOutside: (_) => _noteFocus.unfocus(),
      decoration: _boxed('Add a note', Icons.notes),
    ),
  );

  InputDecoration _boxed(String hint, IconData icon) {
    final cs = Theme.of(context).colorScheme;
    OutlineInputBorder line(Color c) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: c, width: 1.5),
    );
    return InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: cs.surfaceContainer,
      prefixIcon: Icon(icon, size: 18, color: cs.primary),
      prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 34),
      enabledBorder: line(cs.outlineVariant),
      focusedBorder: line(cs.primary),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
    );
  }

  /// One row of earlier notes under the note box.
  Widget _suggestions(List<Category> cats) {
    return SizedBox(
      height: 38,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _noteCtl,
        builder: (context, v, _) {
          final list = rankNotes(_history, v.text, limit: 30);
          return ListView.separated(
            key: const Key('note-suggestions'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(top: 6),
            itemCount: list.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (context, i) {
              final e = list[i];
              return ActionChip(
                shape: const StadiumBorder(),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                avatar: const Icon(Icons.history, size: 16),
                label: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 180),
                  child: Text(
                    e.note,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                onPressed: () => _useNote(e, cats),
              );
            },
          );
        },
      ),
    );
  }

  void _useNote(NoteEntry e, List<Category> cats) {
    _noteCtl.value = TextEditingValue(
      text: e.note,
      selection: TextSelection.collapsed(offset: e.note.length),
    );
    // Re-use the category this note had last time, if none is chosen yet.
    if (_categoryId == null &&
        _type != TxType.transfer &&
        e.categoryId != null &&
        cats.any((c) => c.id == e.categoryId)) {
      setState(() => _categoryId = e.categoryId);
    }
  }

  /// A square button beside Save; tinted when it holds something.
  Widget _action({
    Key? key,
    required String tooltip,
    required IconData icon,
    required bool on,
    required VoidCallback onPressed,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Tooltip(
        message: tooltip,
        child: OutlinedButton(
          key: key,
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(46, 46),
            maximumSize: const Size(46, 46),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.standard,
            side: BorderSide(color: cs.outlineVariant),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            backgroundColor: on ? cs.primaryContainer : null,
          ),
          child: Icon(icon, size: 20),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<Repo>();
    final cs = Theme.of(context).colorScheme;
    final accounts = accountsDefaultFirst(
      repo.accounts
          .where(
            (a) => !a.archived || a.id == _accountId || a.id == _toAccountId,
          )
          .toList(),
    );
    final cats = repo.categories
        .where(
          (c) =>
              c.kind ==
              (_type == TxType.income ? TxType.income : TxType.expense),
        )
        .toList();
    final isTransfer = _type == TxType.transfer;
    // Repeat is offered for new income / expense entries only.
    final canRepeat = !isTransfer && widget.existing == null;
    final dateLabel = dayOf(_date) == dayOf(DateTime.now())
        ? 'Today'
        : DateFormat('d MMM yy').format(_date);

    final showPad = _padOpen;
    final isNew = widget.existing == null && widget.copyOf == null;
    final accountName = repo.account(_accountId)?.name ?? 'Account';
    final datePill = InkWell(
      customBorder: const StadiumBorder(),
      onTap: _pickDate,
      child: _pill(Icons.event, dateLabel),
    );
    final typeSwitch = SegmentedButton<TxType>(
      showSelectedIcon: false,
      style: SegmentedButton.styleFrom(
        backgroundColor: cs.outlineVariant,
        selectedBackgroundColor: cs.primary,
        selectedForegroundColor: cs.onPrimary,
        side: BorderSide.none,
      ),
      segments: const [
        ButtonSegment(value: TxType.expense, label: Text('Expense')),
        ButtonSegment(value: TxType.income, label: Text('Income')),
        ButtonSegment(value: TxType.transfer, label: Text('Transfer')),
      ],
      selected: {_type},
      onSelectionChanged: (s) => setState(() {
        _type = s.first;
        _categoryId = null;
        if (_type == TxType.transfer) {
          _repeat = null;
          _repeatEnd = null;
        }
      }),
    );
    return AbsorbPointer(
      absorbing: _saving,
      child: Scaffold(
        // A new entry has just a close button beside the type switch; editing and
        // copying keep a title bar, which says which one it is.
        appBar: isNew
            ? null
            : AppBar(
                title: Text(
                  widget.existing != null
                      ? 'Edit transaction'
                      : 'Copy transaction',
                ),
                actions: [
                  if (widget.existing != null) ...[
                    IconButton(
                      key: const Key('copy-button'),
                      tooltip: 'Copy transaction',
                      onPressed: _copy,
                      icon: const Icon(Icons.content_copy_outlined),
                    ),
                    IconButton(
                      key: const Key('delete-button'),
                      tooltip: 'Delete',
                      onPressed: _delete,
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ],
              ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) {
              // No phone keyboard: a fixed layout that does not scroll. With the
              // phone keyboard open (note / comment) the same layout becomes
              // scrollable.
              final view = View.of(context);
              final keyboard = view.viewInsets.bottom / view.devicePixelRatio;
              final navBar = view.padding.bottom / view.devicePixelRatio;
              final fullH =
                  box.maxHeight + (keyboard > 0 ? keyboard - navBar : 0);
              // While the phone keyboard is open the page uses the content's natural
              // height: the category area shrinks to its tiles instead of
              // stretching, so there is no empty gap above the note.
              final compact = keyboard > 0;
              final padRows = _calc ? 5 : 4;
              // The keys give up height so the whole grid stays visible: ~140px
              // sits above the grid and ~40px frames the keys.
              final gridRows = isTransfer
                  ? 0
                  : (cats.length / kTilesPerRow).ceil();
              final gridH = gridRows * (iconTileHeight(context) + 2);
              final rowH = ((fullH - 140 - gridH - 40) / padRows).clamp(
                38.0,
                50.0,
              );
              final padH = showPad ? AmountPad.heightFor(rowH, _calc) : 0.0;
              if (keyboard > 0 &&
                  (_noteFocus.hasFocus || _commentFocus.hasFocus)) {
                // Scroll up so the note and Save sit above the keyboard.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (_scroll.hasClients) {
                    _scroll.jumpTo(_scroll.position.maxScrollExtent);
                  }
                });
              }
              return SingleChildScrollView(
                controller: _scroll,
                physics: keyboard > 0
                    ? const ClampingScrollPhysics()
                    : const NeverScrollableScrollPhysics(),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: compact ? null : fullH - padH,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                        child: Column(
                          mainAxisSize: compact
                              ? MainAxisSize.min
                              : MainAxisSize.max,
                          children: [
                            Row(
                              children: [
                                if (isNew)
                                  IconButton(
                                    tooltip: 'Close',
                                    onPressed: () =>
                                        Navigator.maybePop(context),
                                    icon: const Icon(Icons.close),
                                  ),
                                Expanded(child: typeSwitch),
                              ],
                            ),
                            const SizedBox(height: 4),
                            _amount(),
                            const SizedBox(height: 4),
                            // Account and date
                            if (isTransfer) ...[
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Expanded(
                                    child: _accountDropdown(
                                      accounts,
                                      'From',
                                      _accountId,
                                      (v) => setState(() {
                                        _accountId = v;
                                        if (_toAccountId == v) {
                                          _toAccountId = null;
                                        }
                                      }),
                                    ),
                                  ),
                                  const Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    child: Icon(Icons.arrow_forward, size: 18),
                                  ),
                                  Expanded(
                                    child: _accountDropdown(
                                      accounts
                                          .where((a) => a.id != _accountId)
                                          .toList(),
                                      'To',
                                      _toAccountId,
                                      (v) => setState(() => _toAccountId = v),
                                      key: ValueKey('to-$_accountId'),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              datePill,
                            ] else
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Flexible(
                                    child: PopupMenuButton<String>(
                                      key: const Key('account-chip'),
                                      tooltip: 'Account',
                                      initialValue: _accountId,
                                      onSelected: (v) =>
                                          setState(() => _accountId = v),
                                      itemBuilder: (_) => [
                                        for (final a in accounts)
                                          PopupMenuItem(
                                            value: a.id,
                                            child: Text(a.name),
                                          ),
                                      ],
                                      child: _pill(
                                        Icons.account_balance_wallet,
                                        accountName,
                                        menu: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  datePill,
                                  if (_type == TxType.expense &&
                                      repo.budgets.isNotEmpty)
                                    Flexible(child: _budgetPill(repo.budgets)),
                                ],
                              ),
                            const SizedBox(height: 6),
                            // Categories fill whatever space is left. Choosing one
                            // while typing the note keeps the keyboard open.
                            _catsSlot(
                              compact,
                              TextFieldTapRegion(
                                child: isTransfer
                                    ? Padding(
                                        padding: const EdgeInsets.all(16),
                                        child: Text(
                                          'Moves money between your accounts',
                                          style: TextStyle(
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                      )
                                    : cats.isEmpty
                                    ? const Text(
                                        'No categories. Add some in the Accounts tab.',
                                      )
                                    : TileGrid(
                                        children: [
                                          for (final c in cats)
                                            IconTile(
                                              key: Key('tag-${c.id}'),
                                              icon: c.iconData,
                                              color: Color(c.color),
                                              label: c.name,
                                              selected: c.id == _categoryId,
                                              onTap: () => setState(
                                                () => _categoryId = c.id,
                                              ),
                                            ),
                                        ],
                                      ),
                              ),
                            ),
                            if (!showPad) ...[
                              const SizedBox(height: 6),
                              _noteField(),
                              if (_noteFocus.hasFocus && _history.isNotEmpty)
                                TextFieldTapRegion(child: _suggestions(cats)),
                              if (_commentOpen) ...[
                                const SizedBox(height: 6),
                                TextField(
                                  key: const Key('comment-field'),
                                  controller: _commentCtl,
                                  focusNode: _commentFocus,
                                  minLines: 1,
                                  maxLines: 3,
                                  keyboardType: TextInputType.multiline,
                                  textCapitalization:
                                      TextCapitalization.sentences,
                                  style: const TextStyle(fontSize: 15),
                                  onTapOutside: (_) => _commentFocus.unfocus(),
                                  decoration: _boxed(
                                    'Add a comment (optional)',
                                    Icons.chat_bubble_outline,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 8),
                              TextFieldTapRegion(
                                child: Row(
                                  children: [
                                    _action(
                                      key: const Key('comment-button'),
                                      tooltip: 'Comment',
                                      icon: Icons.chat_bubble_outline,
                                      on: _commentOpen,
                                      onPressed: _openComment,
                                    ),
                                    _action(
                                      tooltip: _hasReceipt
                                          ? 'Receipt attached'
                                          : 'Attach receipt',
                                      icon: _hasReceipt
                                          ? Icons.receipt_long
                                          : Icons.add_a_photo_outlined,
                                      on: _hasReceipt,
                                      onPressed: _receiptSheet,
                                    ),
                                    if (canRepeat)
                                      _action(
                                        key: const Key('repeat-button'),
                                        tooltip: _repeat == null
                                            ? 'Repeat'
                                            : 'Repeats ${_repeat!.name}',
                                        icon: Icons.repeat,
                                        on: _repeat != null,
                                        onPressed: _repeatSheet,
                                      ),
                                    Expanded(child: _saveButton()),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (showPad)
                      AmountPad(
                        calculator: _calc,
                        rowHeight: rowH,
                        onKey: _press,
                        onDone: _amountDone,
                        onEquals: _equals,
                        gstPercent: _gst,
                        onGst: _addGst,
                        onGstRate: () =>
                            setState(() => _gst = _gst == 5 ? 18 : 5),
                        onClose: _closePad,
                        onToggleCalculator: () =>
                            setState(() => _calc = !_calc),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A hard-edged bar painted as the pill's background, so it takes no space.
@visibleForTesting
LinearGradient budgetFill(double fill, Color color, Color base) {
  final tint = Color.alphaBlend(color.withValues(alpha: 0.16), base);
  return LinearGradient(
    colors: [tint, tint, base, base],
    stops: [0, fill, fill, 1],
  );
}
