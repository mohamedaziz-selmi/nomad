import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'budget.dart';
import 'models.dart';

String _money(double v, String currency) => '$currency ${v.toStringAsFixed(2)}';
String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

void _say(BuildContext context, Object message) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
  SnackBar(
    content: Text(
      message is BudgetException
          ? message.message
          : message is String
          ? message
          : 'Something went wrong. Try again.',
    ),
  ),
);

/// The Budget tab: every budget of this account with its headline numbers.
class BudgetsTab extends StatefulWidget {
  const BudgetsTab({super.key, required this.repository, required this.userId, required this.events});
  final BudgetRepository repository;
  final String userId;

  /// This account's planned activities, to attach expenses to.
  final List<NomadEvent> events;
  @override
  State<BudgetsTab> createState() => _BudgetsTabState();
}

class _BudgetsTabState extends State<BudgetsTab> {
  List<(ActivityBudget, BudgetSummary)>? rows;
  Object? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(BudgetsTab old) {
    super.didUpdateWidget(old);
    if (old.userId != widget.userId) load();
  }

  Future<void> load() async {
    try {
      await widget.repository.init();
      final budgets = await widget.repository.budgets(widget.userId);
      final all = await widget.repository.expenses(widget.userId);
      if (!mounted) return;
      setState(() {
        rows = [for (final b in budgets) (b, BudgetSummary.of(b, all))];
        error = null;
      });
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  Future<void> _create() async {
    final made = await showModalBottomSheet<ActivityBudget>(
      context: context,
      isScrollControlled: true,
      builder: (_) => BudgetForm(userId: widget.userId, newId: widget.repository.newId('budget')),
    );
    if (made == null) return;
    try {
      await widget.repository.saveBudget(made);
      await load();
      if (mounted) _open(made);
    } catch (e) {
      if (mounted) _say(context, e);
    }
  }

  Future<void> _open(ActivityBudget b) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BudgetDetailPage(repository: widget.repository, budget: b, events: widget.events),
      ),
    );
    await load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final list = rows;
    return RefreshIndicator(
      onRefresh: load,
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
        children: [
          Row(
            children: [
              const Expanded(child: NomadText('Budgets', spec: NomadTypeTokens.titleM)),
              NomadButton.secondary(label: 'New budget', compact: true, onPressed: _create),
            ],
          ),
          const SizedBox(height: 6),
          NomadText(
            'Plan and track what you spend. Planning only: nothing is paid or charged here. Works offline.',
            spec: NomadTypeTokens.bodyS,
            color: c.inkSecondary,
          ),
          const SizedBox(height: 12),
          if (error != null)
            NomadErrorCard(message: 'Budgets could not be loaded.', actionLabel: 'Retry', onAction: load)
          else if (list == null)
            const NomadSkeleton(lines: 3)
          else if (list.isEmpty)
            NomadEmptyState(
              title: 'No budget yet',
              message: 'Create a budget for a trip or an activity, then add estimated and actual expenses.',
              actions: [NomadButton(label: 'Create a budget', onPressed: _create)],
            )
          else
            for (final (b, s) in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: () => _open(b),
                    borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
                    child: NomadCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(child: NomadText(b.name, spec: NomadTypeTokens.titleM, maxLines: 1)),
                              if (s.exceeded) const NomadPill('Over budget', strong: true),
                            ],
                          ),
                          const SizedBox(height: 8),
                          _UsageBar(summary: s),
                          const SizedBox(height: 6),
                          NomadText(
                            '${_money(s.actual, b.currency)} spent of ${_money(b.total, b.currency)} · ${_money(s.remaining, b.currency)} left',
                            spec: NomadTypeTokens.bodyS,
                            color: c.inkSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class _UsageBar extends StatelessWidget {
  const _UsageBar({required this.summary});
  final BudgetSummary summary;
  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final u = summary.utilization;
    return Semantics(
      label: 'Budget used: ${(u * 100).round()} percent',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: LinearProgressIndicator(
          value: u.clamp(0, 1).toDouble(),
          minHeight: 10,
          backgroundColor: c.surfaceGround,
          color: summary.exceeded ? c.signalSos : (u >= 0.8 ? c.accentArrow : c.accentMeadow),
        ),
      ),
    );
  }
}

/// One budget: the dashboard and its expense history.
class BudgetDetailPage extends StatefulWidget {
  const BudgetDetailPage({super.key, required this.repository, required this.budget, required this.events});
  final BudgetRepository repository;
  final ActivityBudget budget;
  final List<NomadEvent> events;
  @override
  State<BudgetDetailPage> createState() => _BudgetDetailPageState();
}

enum _Filter { all, estimated, actual }

class _BudgetDetailPageState extends State<BudgetDetailPage> {
  late ActivityBudget budget = widget.budget;
  List<Expense>? expenses;
  Object? error;
  _Filter filter = _Filter.all;
  ExpenseCategory? category;

  String get userId => budget.userId;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final fresh = await widget.repository.budget(userId, budget.id);
      final rows = await widget.repository.expenses(userId, budgetId: budget.id);
      if (!mounted) return;
      if (fresh == null) {
        Navigator.of(context).maybePop();
        return;
      }
      setState(() {
        budget = fresh;
        expenses = rows;
        error = null;
      });
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  Future<void> _editBudget() async {
    final edited = await showModalBottomSheet<ActivityBudget>(
      context: context,
      isScrollControlled: true,
      builder: (_) => BudgetForm(userId: userId, newId: budget.id, initial: budget),
    );
    if (edited == null) return;
    try {
      await widget.repository.saveBudget(edited);
      await load();
    } catch (e) {
      if (mounted) _say(context, e);
    }
  }

  Future<void> _deleteBudget() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Delete ${budget.name}?'),
        content: const Text('The budget, all its expenses and receipt photos are removed from this phone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await widget.repository.deleteBudget(userId, budget.id);
      if (mounted) Navigator.of(context).maybePop();
    } catch (e) {
      if (mounted) _say(context, e);
    }
  }

  Future<void> _expense([Expense? old]) async {
    final saved = await showModalBottomSheet<Expense>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ExpenseForm(repository: widget.repository, budget: budget, events: widget.events, initial: old),
    );
    if (saved == null) return;
    try {
      await widget.repository.saveExpense(saved);
      await load();
      if (mounted) _say(context, old == null ? 'Expense added.' : 'Expense updated.');
    } catch (e) {
      final picked = saved.receiptPath;
      if (picked != null && picked != old?.receiptPath) await widget.repository.discardReceipt(picked);
      if (mounted) _say(context, e);
    }
  }

  Future<void> _details(Expense e) async {
    final c = context.nomadColors;
    final activity = widget.events.where((x) => x.id == e.eventId).firstOrNull;
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NomadText(
                '${e.kind.label} · ${e.category.label}',
                spec: NomadTypeTokens.labelMicro,
                color: c.inkTertiary,
              ),
              const SizedBox(height: 4),
              NomadText(_money(e.amount, e.currency), spec: NomadTypeTokens.displayS),
              if (e.currency != budget.currency)
                NomadText(
                  'Kept in ${e.currency}. Not converted or counted in the ${budget.currency} total: no exchange rate is available offline.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkSecondary,
                ),
              const SizedBox(height: 8),
              NomadText(_day(e.date), spec: NomadTypeTokens.bodyM),
              if (e.description.isNotEmpty) NomadText(e.description, spec: NomadTypeTokens.bodyM),
              if (activity != null) NomadText('Activity: ${activity.title}', spec: NomadTypeTokens.bodyS),
              if (e.receiptPath != null) ...[
                const SizedBox(height: 12),
                // Decrypted into memory only; never written back in clear.
                FutureBuilder<Uint8List>(
                  future: widget.repository.readReceipt(userId, e.receiptPath!),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      return NomadNotice(
                        snap.error is BudgetException
                            ? (snap.error! as BudgetException).message
                            : 'The receipt could not be opened.',
                        problem: true,
                      );
                    }
                    final bytes = snap.data;
                    if (bytes == null) {
                      return const SizedBox(height: 240, child: Center(child: CircularProgressIndicator()));
                    }
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(bytes, height: 240, fit: BoxFit.contain, semanticLabel: 'Receipt photo'),
                    );
                  },
                ),
              ],
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                children: [
                  NomadButton.secondary(label: 'Edit', compact: true, onPressed: () => Navigator.pop(sheet, 'edit')),
                  NomadButton(
                    label: 'Delete',
                    variant: NomadButtonVariant.destructive,
                    compact: true,
                    onPressed: () => Navigator.pop(sheet, 'delete'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'edit') await _expense(e);
    if (action == 'delete') {
      final yes = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Delete this expense?'),
          content: Text('${_money(e.amount, e.currency)} on ${_day(e.date)} is removed, with its receipt photo.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
          ],
        ),
      );
      if (yes == true) {
        await widget.repository.deleteExpense(userId, e.id);
        await load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final all = expenses;
    final s = BudgetSummary.of(budget, all ?? const []);
    final shown = [
      for (final e in all ?? const <Expense>[])
        if ((filter == _Filter.all || e.kind.name == filter.name) && (category == null || e.category == category)) e,
    ];
    final maxCategory = [
      ...s.actualByCategory.values,
      ...s.estimatedByCategory.values,
    ].fold<double>(0, (a, b) => a > b ? a : b);
    return Scaffold(
      backgroundColor: c.surfaceGround,
      appBar: AppBar(
        backgroundColor: c.surfaceGround,
        title: Text(budget.name),
        actions: [
          IconButton(tooltip: 'Edit budget', onPressed: _editBudget, icon: const Icon(Icons.edit_outlined)),
          IconButton(tooltip: 'Delete budget', onPressed: _deleteBudget, icon: const Icon(Icons.delete_outline)),
          // The SOS key owns the top-right corner on every screen.
          SizedBox(width: NomadLayout.of(context).sosReserveWidth),
        ],
      ),
      // Bottom corners belong to the shell (Kit tag left, Uncle Iroh right).
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _expense(),
        icon: const Icon(Icons.add),
        label: const Text('Add expense'),
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
          children: [
            if (error != null)
              NomadErrorCard(message: 'This budget could not be loaded.', actionLabel: 'Retry', onAction: load),
            if (s.exceeded)
              NomadNotice('Over budget by ${_money(s.actual - budget.total, budget.currency)}.', problem: true)
            else if (s.utilization >= 0.8)
              NomadNotice('${(s.utilization * 100).round()}% of the budget is spent.')
            else if (s.estimateExceedsBudget)
              NomadNotice('Your estimates (${_money(s.estimated, budget.currency)}) are above the budget.'),
            const SizedBox(height: 12),
            NomadCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Figure('Total budget', _money(budget.total, budget.currency)),
                  _Figure('Estimated spending', _money(s.estimated, budget.currency)),
                  _Figure('Actual spending', _money(s.actual, budget.currency)),
                  _Figure(
                    s.remaining < 0 ? 'Over budget' : 'Remaining',
                    _money(s.remaining.abs(), budget.currency),
                    alert: s.remaining < 0,
                  ),
                  const SizedBox(height: 8),
                  _UsageBar(summary: s),
                  const SizedBox(height: 4),
                  NomadText(
                    '${(s.utilization * 100).toStringAsFixed(0)}% used',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkSecondary,
                  ),
                ],
              ),
            ),
            NomadSection(
              title: 'Estimated vs actual',
              children: [
                _Bar(
                  label: 'Estimated',
                  value: s.estimated,
                  max: [s.estimated, s.actual, budget.total].reduce((a, b) => a > b ? a : b),
                  currency: budget.currency,
                  color: c.accentNow,
                ),
                _Bar(
                  label: 'Actual',
                  value: s.actual,
                  max: [s.estimated, s.actual, budget.total].reduce((a, b) => a > b ? a : b),
                  currency: budget.currency,
                  color: s.exceeded ? c.signalSos : c.accentMeadow,
                ),
                NomadText(
                  s.varianceFromEstimate == 0
                      ? 'Spending matches your estimate.'
                      : s.varianceFromEstimate > 0
                      ? '${_money(s.varianceFromEstimate, budget.currency)} more than estimated.'
                      : '${_money(-s.varianceFromEstimate, budget.currency)} less than estimated.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkSecondary,
                ),
              ],
            ),
            NomadSection(
              title: 'By category (${budget.currency})',
              children: [
                if (s.actualByCategory.isEmpty && s.estimatedByCategory.isEmpty)
                  NomadText('No expenses yet.', spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
                for (final cat in ExpenseCategory.values)
                  if (s.actualByCategory.containsKey(cat) || s.estimatedByCategory.containsKey(cat))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          NomadText(cat.label, spec: NomadTypeTokens.bodyM),
                          _Bar(
                            label: 'Est.',
                            value: s.estimatedByCategory[cat] ?? 0,
                            max: maxCategory,
                            currency: budget.currency,
                            color: c.accentNow,
                          ),
                          _Bar(
                            label: 'Actual',
                            value: s.actualByCategory[cat] ?? 0,
                            max: maxCategory,
                            currency: budget.currency,
                            color: c.accentMeadow,
                          ),
                        ],
                      ),
                    ),
              ],
            ),
            if (s.otherCurrencies.isNotEmpty)
              NomadSection(
                title: 'Other currencies (not converted)',
                children: [
                  NomadText(
                    'These are kept in their original currency and not added to the ${budget.currency} totals, because no exchange rate is available here.',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkSecondary,
                  ),
                  for (final entry in s.otherCurrencies.entries)
                    NomadLinkRow(
                      title: entry.key,
                      value:
                          'estimated ${entry.value.estimated.toStringAsFixed(2)} · actual ${entry.value.actual.toStringAsFixed(2)}',
                    ),
                ],
              ),
            if (s.actualByWeek.isNotEmpty)
              NomadSection(
                title: 'Actual spending by week',
                children: [
                  for (final entry in s.actualByWeek.entries)
                    NomadLinkRow(title: 'Week of ${_day(entry.key)}', value: _money(entry.value, budget.currency)),
                ],
              ),
            NomadSection(
              title: 'Expense history',
              children: [
                NomadChoiceRow<_Filter>(
                  value: filter,
                  options: const [(_Filter.all, 'All'), (_Filter.estimated, 'Estimated'), (_Filter.actual, 'Actual')],
                  onChanged: (f) => setState(() => filter = f),
                ),
                const SizedBox(height: 8),
                DropdownButton<ExpenseCategory?>(
                  value: category,
                  isExpanded: true,
                  hint: const Text('All categories'),
                  items: [
                    const DropdownMenuItem<ExpenseCategory?>(value: null, child: Text('All categories')),
                    for (final cat in ExpenseCategory.values)
                      DropdownMenuItem<ExpenseCategory?>(value: cat, child: Text(cat.label)),
                  ],
                  onChanged: (v) => setState(() => category = v),
                ),
                if (all == null && error == null) const NomadSkeleton(lines: 3),
                if (all != null && shown.isEmpty)
                  NomadText(
                    all.isEmpty
                        ? 'No expenses yet. Add an estimate or what you spent.'
                        : 'No expense matches this filter.',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkTertiary,
                  ),
                for (final e in shown)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    onTap: () => _details(e),
                    leading: Icon(e.kind == ExpenseKind.actual ? Icons.receipt_long_outlined : Icons.edit_note),
                    title: Text(e.description.isEmpty ? e.category.label : e.description),
                    subtitle: Text(
                      '${_day(e.date)} · ${e.category.label} · ${e.kind.label}${e.receiptPath == null ? '' : ' · receipt'}',
                    ),
                    trailing: Text(_money(e.amount, e.currency)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value, {this.alert = false});
  final String label;
  final String value;
  final bool alert;
  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: NomadText(label, spec: NomadTypeTokens.bodyM, color: c.inkSecondary),
          ),
          NomadText(value, spec: NomadTypeTokens.titleM, color: alert ? c.signalSos : c.inkPrimary),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.label,
    required this.value,
    required this.max,
    required this.currency,
    required this.color,
  });
  final String label;
  final double value;
  final double max;
  final String currency;
  final Color color;
  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Semantics(
      label: '$label ${_money(value, currency)}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            SizedBox(
              width: 70,
              child: NomadText(label, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: max <= 0 ? 0 : (value / max).clamp(0, 1).toDouble(),
                  minHeight: 8,
                  backgroundColor: c.surfaceGround,
                  color: color,
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 96,
              child: NomadText(value.toStringAsFixed(2), spec: NomadTypeTokens.bodyS, textAlign: TextAlign.end),
            ),
          ],
        ),
      ),
    );
  }
}

class BudgetForm extends StatefulWidget {
  const BudgetForm({super.key, required this.userId, required this.newId, this.initial});
  final String userId;
  final String newId;
  final ActivityBudget? initial;
  @override
  State<BudgetForm> createState() => _BudgetFormState();
}

class _BudgetFormState extends State<BudgetForm> {
  late final name = TextEditingController(text: widget.initial?.name ?? '');
  late final total = TextEditingController(
    text: widget.initial == null ? '' : widget.initial!.total.toStringAsFixed(2),
  );
  late final currency = TextEditingController(text: widget.initial?.currency ?? 'EUR');
  late final notes = TextEditingController(text: widget.initial?.notes ?? '');
  late DateTime? startsOn = widget.initial?.startsOn;
  late DateTime? endsOn = widget.initial?.endsOn;
  String? problem;

  @override
  void dispose() {
    for (final c in [name, total, currency, notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pick(bool start) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDate: (start ? startsOn : endsOn) ?? now,
    );
    if (picked == null) return;
    setState(() {
      if (start) {
        startsOn = picked;
      } else {
        endsOn = picked;
      }
    });
  }

  @override
  Widget build(BuildContext context) => _Sheet(
    title: widget.initial == null ? 'New budget' : 'Edit budget',
    children: [
      NomadTextField(label: 'Name', hint: 'e.g. Lisbon week', controller: name),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            flex: 2,
            child: NomadTextField(
              label: 'Total',
              controller: total,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: NomadTextField(label: 'Currency', controller: currency),
          ),
        ],
      ),
      const SizedBox(height: 6),
      Wrap(
        spacing: 6,
        children: [
          for (final code in commonCurrencies)
            ActionChip(label: Text(code), onPressed: () => setState(() => currency.text = code)),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: TextButton(
              onPressed: () => _pick(true),
              child: Text(startsOn == null ? 'Start date (optional)' : 'From ${_day(startsOn!)}'),
            ),
          ),
          Expanded(
            child: TextButton(
              onPressed: () => _pick(false),
              child: Text(endsOn == null ? 'End date (optional)' : 'To ${_day(endsOn!)}'),
            ),
          ),
        ],
      ),
      NomadTextField(label: 'Notes (optional)', controller: notes, minLines: 1, maxLines: 3),
      if (problem != null) ...[const SizedBox(height: 8), NomadNotice(problem!, problem: true)],
      const SizedBox(height: 16),
      NomadButton(
        label: 'Save budget',
        expand: true,
        onPressed: () {
          final amount = double.tryParse(total.text.trim().replaceAll(',', '.'));
          final code = currency.text.trim().toUpperCase();
          if (name.text.trim().isEmpty) return setState(() => problem = 'Give the budget a name.');
          if (amount == null || amount < 0) {
            return setState(() => problem = 'Enter the total as a number, zero or more.');
          }
          if (!RegExp(r'^[A-Z]{3}$').hasMatch(code)) {
            return setState(() => problem = 'Use a three-letter currency code, like EUR.');
          }
          if (startsOn != null && endsOn != null && endsOn!.isBefore(startsOn!)) {
            return setState(() => problem = 'The end date must be after the start date.');
          }
          final now = DateTime.now();
          Navigator.pop(
            context,
            ActivityBudget(
              id: widget.initial?.id ?? widget.newId,
              userId: widget.userId,
              name: name.text.trim(),
              currency: code,
              total: amount,
              startsOn: startsOn,
              endsOn: endsOn,
              notes: notes.text.trim(),
              createdAt: widget.initial?.createdAt ?? now,
              updatedAt: now,
            ),
          );
        },
      ),
    ],
  );
}

class ExpenseForm extends StatefulWidget {
  const ExpenseForm({super.key, required this.repository, required this.budget, required this.events, this.initial});
  final BudgetRepository repository;
  final ActivityBudget budget;
  final List<NomadEvent> events;
  final Expense? initial;
  @override
  State<ExpenseForm> createState() => _ExpenseFormState();
}

class _ExpenseFormState extends State<ExpenseForm> {
  static const _photos = MethodChannel('nomad/photos');

  late final String id = widget.initial?.id ?? widget.repository.newId('expense');
  late final amount = TextEditingController(text: widget.initial?.amount.toStringAsFixed(2) ?? '');
  late final currency = TextEditingController(text: widget.initial?.currency ?? widget.budget.currency);
  late final description = TextEditingController(text: widget.initial?.description ?? '');
  late ExpenseCategory category = widget.initial?.category ?? ExpenseCategory.activities;
  late ExpenseKind kind = widget.initial?.kind ?? ExpenseKind.actual;
  late DateTime date = widget.initial?.date ?? DateTime.now();
  late String? eventId = widget.initial?.eventId;
  late String? receiptPath = widget.initial?.receiptPath;
  String? problem;
  bool busy = false;
  bool _saved = false;

  @override
  void dispose() {
    // A receipt picked here but never saved on an expense doesn't stay behind.
    final picked = receiptPath;
    if (!_saved && picked != null && picked != widget.initial?.receiptPath) {
      widget.repository.discardReceipt(picked);
    }
    for (final c in [amount, currency, description]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _receipt(String method) async {
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      final bytes = await _photos.invokeMethod<Uint8List>(method);
      if (bytes != null && bytes.isNotEmpty) {
        final path = await widget.repository.keepReceipt(widget.budget.userId, id, bytes);
        if (mounted) setState(() => receiptPath = path);
      }
    } on MissingPluginException {
      if (mounted) setState(() => problem = 'Adding photos isn’t available on this device.');
    } on PlatformException catch (e) {
      if (mounted) setState(() => problem = e.message ?? 'The camera or gallery could not be opened.');
    } catch (_) {
      if (mounted) setState(() => problem = 'The receipt could not be saved.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final events = widget.events;
    return _Sheet(
      title: widget.initial == null ? 'Add expense' : 'Edit expense',
      children: [
        NomadChoiceRow<ExpenseKind>(
          value: kind,
          options: [for (final k in ExpenseKind.values) (k, k.label)],
          onChanged: (k) => setState(() => kind = k),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: NomadTextField(
                label: 'Amount',
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: NomadTextField(label: 'Currency', controller: currency),
            ),
          ],
        ),
        const SizedBox(height: 4),
        NomadText(
          'Only ${widget.budget.currency} amounts count toward this budget. Other currencies are kept as entered and shown apart.',
          spec: NomadTypeTokens.bodyS,
          color: c.inkTertiary,
        ),
        const SizedBox(height: 8),
        DropdownButton<ExpenseCategory>(
          value: category,
          isExpanded: true,
          items: [for (final cat in ExpenseCategory.values) DropdownMenuItem(value: cat, child: Text(cat.label))],
          onChanged: (v) => setState(() => category = v ?? category),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Date'),
          subtitle: Text(_day(date)),
          trailing: const Icon(Icons.calendar_today),
          onTap: () async {
            final picked = await showDatePicker(
              context: context,
              firstDate: DateTime(2020),
              lastDate: DateTime(2100),
              initialDate: date,
            );
            if (picked != null) setState(() => date = picked);
          },
        ),
        NomadTextField(label: 'Description (optional)', controller: description),
        const SizedBox(height: 8),
        DropdownButton<String?>(
          value: events.any((e) => e.id == eventId) ? eventId : null,
          isExpanded: true,
          hint: const Text('Activity (optional)'),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('No activity')),
            for (final e in events)
              DropdownMenuItem<String?>(
                value: e.id,
                child: Text(e.title, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) => setState(() => eventId = v),
        ),
        const SizedBox(height: 8),
        NomadText(
          !widget.repository.canStoreReceipts
              ? 'Receipts can’t be attached on this device: secure storage isn’t available.'
              : receiptPath == null
              ? 'No receipt'
              : 'Receipt attached (encrypted on this phone)',
          spec: NomadTypeTokens.bodyS,
        ),
        Wrap(
          spacing: 8,
          children: [
            NomadButton.secondary(
              label: 'Take photo',
              compact: true,
              onPressed: busy || !widget.repository.canStoreReceipts ? null : () => _receipt('take'),
            ),
            NomadButton.secondary(
              label: 'Choose photo',
              compact: true,
              onPressed: busy || !widget.repository.canStoreReceipts ? null : () => _receipt('choose'),
            ),
            if (receiptPath != null)
              NomadButton.secondary(
                label: 'Remove receipt',
                compact: true,
                onPressed: () => setState(() => receiptPath = null),
              ),
          ],
        ),
        if (problem != null) ...[const SizedBox(height: 8), NomadNotice(problem!, problem: true)],
        const SizedBox(height: 16),
        NomadButton(
          label: 'Save expense',
          expand: true,
          onPressed: busy
              ? null
              : () {
                  final value = double.tryParse(amount.text.trim().replaceAll(',', '.'));
                  final code = currency.text.trim().toUpperCase();
                  if (value == null || value <= 0) {
                    return setState(() => problem = 'Enter an amount greater than zero.');
                  }
                  if (!RegExp(r'^[A-Z]{3}$').hasMatch(code)) {
                    return setState(() => problem = 'Use a three-letter currency code, like EUR.');
                  }
                  final now = DateTime.now();
                  _saved = true;
                  Navigator.pop(
                    context,
                    Expense(
                      id: id,
                      userId: widget.budget.userId,
                      budgetId: widget.budget.id,
                      eventId: eventId,
                      category: category,
                      kind: kind,
                      amount: value,
                      currency: code,
                      date: date,
                      description: description.text.trim(),
                      receiptPath: receiptPath,
                      createdAt: widget.initial?.createdAt ?? now,
                      updatedAt: now,
                    ),
                  );
                },
        ),
      ],
    );
  }
}

class _Sheet extends StatelessWidget {
  const _Sheet({required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.viewInsetsOf(context).bottom + 24),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          NomadText(title, spec: NomadTypeTokens.displayS),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    ),
  );
}
