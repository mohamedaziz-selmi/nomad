import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

/// One filter pill: a label, its choices and which one is picked. Choice 0 is
/// "all" (no filter) unless [isSort] is set.
class FeedbackFilter {
  const FeedbackFilter({
    required this.label,
    required this.choices,
    required this.selected,
    required this.onSelected,
    this.isSort = false,
    this.isChoice = false,
  });

  /// A filter over [values]; null means "All".
  static FeedbackFilter of<T>({
    required String label,
    required List<T> values,
    required T? value,
    required String Function(T value) describe,
    required ValueChanged<T?> onChanged,
    String? allLabel,
  }) => FeedbackFilter(
    label: label,
    choices: [allLabel ?? 'All', for (final v in values) describe(v)],
    selected: value == null ? 0 : values.indexOf(value) + 1,
    onSelected: (index) => onChanged(index == 0 ? null : values[index - 1]),
  );

  /// A sort order: always one of [values], never "All".
  static FeedbackFilter sort<T>({
    required List<T> values,
    required T value,
    required String Function(T value) describe,
    required ValueChanged<T> onChanged,
  }) => FeedbackFilter(
    label: 'Sort',
    choices: [for (final v in values) describe(v)],
    selected: values.indexOf(value),
    onSelected: (index) => onChanged(values[index]),
    isSort: true,
  );

  /// A setting that always has a value (e.g. the language): shown as "Label: value".
  static FeedbackFilter choice<T>({
    required String label,
    required List<T> values,
    required T value,
    required String Function(T value) describe,
    required ValueChanged<T> onChanged,
  }) => FeedbackFilter(
    label: label,
    choices: [for (final v in values) describe(v)],
    selected: values.indexOf(value),
    onSelected: (index) => onChanged(values[index]),
    isChoice: true,
  );

  final String label;
  final List<String> choices;
  final int selected;
  final ValueChanged<int> onSelected;
  final bool isSort;
  final bool isChoice;

  bool get active => !isSort && !isChoice && selected != 0;
}

/// Search field, filter pills, "Clear" and how many results are shown.
class FeedbackFilterBar extends StatefulWidget {
  const FeedbackFilterBar({
    super.key,
    required this.query,
    required this.onQueryChanged,
    required this.filters,
    required this.hint,
    this.shown,
    this.total,
    this.noun = 'results',
    this.onClear,
  });

  final String query;
  final ValueChanged<String> onQueryChanged;
  final List<FeedbackFilter> filters;
  final String hint;

  /// How many items pass the filters, of [total].
  final int? shown;
  final int? total;
  final String noun;

  /// Clears the search and the filters; shown when either is set.
  final VoidCallback? onClear;

  @override
  State<FeedbackFilterBar> createState() => _FeedbackFilterBarState();
}

class _FeedbackFilterBarState extends State<FeedbackFilterBar> {
  late final _search = TextEditingController(text: widget.query);

  @override
  void didUpdateWidget(FeedbackFilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Cleared from outside ("Clear"): follow.
    if (widget.query != _search.text) _search.text = widget.query;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _anything => widget.query.trim().isNotEmpty || widget.filters.any((f) => f.active);

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final shown = widget.shown;
    final total = widget.total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('feedback-search'),
          controller: _search,
          onChanged: widget.onQueryChanged,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: widget.hint,
            prefixIcon: Icon(Icons.search_rounded, color: c.inkTertiary),
            suffixIcon: widget.query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: Icon(Icons.close_rounded, color: c.inkTertiary),
                    onPressed: () {
                      _search.clear();
                      widget.onQueryChanged('');
                    },
                  ),
            isDense: true,
            filled: true,
            fillColor: c.surfaceSunken,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          ),
        ),
        if (widget.filters.isNotEmpty) ...[
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final filter in widget.filters) ...[_FilterPill(filter: filter), const SizedBox(width: 8)],
              ],
            ),
          ),
        ],
        if (shown != null && total != null && total > 0 || _anything && widget.onClear != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              if (shown != null && total != null)
                Expanded(
                  child: NomadText(
                    _anything ? '$shown of $total ${widget.noun}' : '$total ${widget.noun}',
                    spec: NomadTypeTokens.labelMicro,
                    color: c.inkTertiary,
                  ),
                )
              else
                const Spacer(),
              if (_anything && widget.onClear != null)
                TextButton(
                  onPressed: widget.onClear,
                  style: TextButton.styleFrom(
                    foregroundColor: c.accentMeadow,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('Clear filters'),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// A row of pills, without the search field.
class FeedbackPills extends StatelessWidget {
  const FeedbackPills({super.key, required this.filters});

  final List<FeedbackFilter> filters;

  @override
  Widget build(BuildContext context) =>
      Wrap(spacing: 8, runSpacing: 8, children: [for (final filter in filters) _FilterPill(filter: filter)]);
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({required this.filter});

  final FeedbackFilter filter;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final active = filter.active;
    final value = filter.choices[filter.selected];
    final text = filter.isSort ? value : (active || filter.isChoice ? '${filter.label}: $value' : filter.label);
    return PopupMenuButton<int>(
      tooltip: filter.label,
      initialValue: filter.selected,
      onSelected: filter.onSelected,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (var i = 0; i < filter.choices.length; i++)
          CheckedPopupMenuItem<int>(value: i, checked: i == filter.selected, child: Text(filter.choices[i])),
      ],
      child: Semantics(
        button: true,
        label: '${filter.label}: $value',
        excludeSemantics: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: active ? c.stateSelectedBg : c.surfaceCard,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: active ? c.stateSelectedBg : c.lineHairline),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (filter.isSort) ...[
                  Icon(Icons.swap_vert_rounded, size: 16, color: c.inkSecondary),
                  const SizedBox(width: 4),
                ],
                NomadText(
                  text,
                  spec: NomadTypeTokens.bodyS,
                  color: active ? c.stateSelectedFg : c.inkPrimary,
                  maxLines: 1,
                ),
                Icon(Icons.arrow_drop_down_rounded, size: 20, color: active ? c.stateSelectedFg : c.inkTertiary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
