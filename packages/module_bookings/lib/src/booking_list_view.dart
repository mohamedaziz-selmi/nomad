import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'list_query.dart';

/// A booking list with search, filters, sorting, a result count and every
/// loading / empty / no-match / error state. Filtering runs in memory over
/// [items], so typing never touches the database. Build it inside a
/// [ListenableBuilder] on the store so [items] stay current.
class BookingListView<T> extends StatefulWidget {
  const BookingListView({
    super.key,
    required this.kicker,
    required this.title,
    required this.description,
    required this.items,
    required this.config,
    required this.itemBuilder,
    required this.scopeLabel,
    required this.noun,
    required this.emptyTitle,
    required this.emptyMessage,
    this.searchHint,
    this.addLabel,
    this.onAdd,
    this.headerAction,
  });

  final String kicker;
  final String title;
  final String description;
  final List<T> items;
  final ListConfig<T> config;
  final Widget Function(BuildContext context, T item) itemBuilder;

  /// What the search covers, e.g. "transport"; shown in the search label.
  final String scopeLabel;

  /// Plural noun for the result count, e.g. "reservations".
  final String noun;
  final String emptyTitle;
  final String emptyMessage;
  final String? searchHint;
  final String? addLabel;
  final VoidCallback? onAdd;

  /// The page's main action, shown under the description (e.g. Book & pay online).
  final Widget? headerAction;

  @override
  State<BookingListView<T>> createState() => _BookingListViewState<T>();
}

class _BookingListViewState<T> extends State<BookingListView<T>> {
  final _query = ListQueryController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _openFilters() async {
    final result = await showNomadSheet<Map<String, Object>>(
      context: context,
      expand: true,
      builder: (_) => _FilterSheet<T>(config: widget.config, items: widget.items, initial: _query.query.filters),
    );
    if (result != null) _query.setFilters(result);
  }

  Future<void> _openSort() async {
    final result = await showNomadSheet<String>(
      context: context,
      builder: (_) => _SortSheet<T>(config: widget.config, selected: widget.config.sortFor(_query.query.sortId).id),
    );
    if (result != null) _query.setSort(result == widget.config.sorts.first.id ? null : result);
  }

  @override
  Widget build(BuildContext context) {
    final store = TravelDataScope.of(context);
    final c = context.nomadColors;
    final margin = NomadLayout.of(context).screenMargin;
    // The page rebuilds this widget when the store changes; here only the query is watched.
    return ListenableBuilder(
      listenable: _query,
      builder: (context, _) {
        final query = _query.query;
        final results = widget.config.apply(widget.items, query);
        final loading = store.loadState == TravelDataLoadState.loading;
        final failed = store.loadState == TravelDataLoadState.error;
        final hasRecords = widget.items.isNotEmpty;
        final changed = query.hasText || query.hasFilters || query.sortId != null;
        return RefreshIndicator(
          onRefresh: store.refresh,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              NomadSliverAppBar(
                kicker: '${widget.kicker} · ${widget.items.length}',
                title: widget.title,
                onBack: () => Navigator.of(context).maybePop(),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(margin, 12, margin, 32 + MediaQuery.paddingOf(context).bottom),
                sliver: SliverList.list(
                  children: [
                    NomadText(widget.description, spec: NomadTypeTokens.bodyM, color: c.inkSecondary),
                    const SizedBox(height: 16),
                    if (widget.headerAction case final action?) ...[action, const SizedBox(height: 16)],
                    if (failed) ...[
                      NomadErrorCard(
                        message: 'We couldn’t load your latest bookings. What you see may be out of date.',
                        actionLabel: 'Try again',
                        onAction: store.refresh,
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (hasRecords) ...[
                      _SearchField(controller: _query, scopeLabel: widget.scopeLabel, hint: widget.searchHint),
                      const SizedBox(height: 10),
                      _Toolbar(
                        filterCount: query.filters.length,
                        sortLabel: widget.config.sortFor(query.sortId).label,
                        onFilters: _openFilters,
                        onSort: _openSort,
                      ),
                      const SizedBox(height: 10),
                      _ActiveFilters<T>(controller: _query, config: widget.config, showClearAll: changed),
                      NomadText(
                        results.length == widget.items.length
                            ? '${results.length} ${widget.noun}'
                            : '${results.length} of ${widget.items.length} ${widget.noun}',
                        spec: NomadTypeTokens.bodyS,
                        color: c.inkTertiary,
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (loading)
                      const NomadSkeleton(lines: 6)
                    else if (!hasRecords)
                      NomadEmptyState(
                        title: widget.emptyTitle,
                        message: widget.emptyMessage,
                        actions: [
                          if (widget.onAdd != null) NomadButton(label: widget.addLabel!, onPressed: widget.onAdd),
                        ],
                      )
                    else if (results.isEmpty && query.hasFilters)
                      NomadEmptyState(
                        title: 'No matches for these filters.',
                        message: query.hasText
                            ? 'Nothing matches “${query.text.trim()}” with the filters you chose.'
                            : 'Try removing a filter or widening a range.',
                        actions: [NomadButton.secondary(label: 'Clear filters', onPressed: _query.clearFilters)],
                      )
                    else if (results.isEmpty)
                      NomadEmptyState(
                        title: 'No results for “${query.text.trim()}”.',
                        message: 'Check the spelling or search by another field, such as a reference or city.',
                        actions: [NomadButton.secondary(label: 'Clear search', onPressed: _query.clearSearch)],
                      )
                    else
                      for (final item in results) widget.itemBuilder(context, item),
                    if (hasRecords && widget.onAdd != null) ...[
                      const SizedBox(height: 16),
                      NomadButton(label: widget.addLabel!, onPressed: widget.onAdd),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.scopeLabel, this.hint});

  final ListQueryController controller;
  final String scopeLabel;
  final String? hint;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.searchField,
    builder: (context, value, _) => NomadTextField(
      label: 'Search $scopeLabel',
      hint: hint,
      controller: controller.searchField,
      textInputAction: TextInputAction.search,
      suffix: value.text.isEmpty
          ? Icon(Icons.search, color: context.nomadColors.inkTertiary)
          : IconButton(
              tooltip: 'Clear search',
              icon: Icon(Icons.close, color: context.nomadColors.inkSecondary),
              onPressed: controller.clearSearch,
            ),
    ),
  );
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.filterCount, required this.sortLabel, required this.onFilters, required this.onSort});

  final int filterCount;
  final String sortLabel;
  final VoidCallback onFilters;
  final VoidCallback onSort;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      if (filterCount == 0)
        NomadButton.secondary(label: 'Filters', compact: true, onPressed: onFilters)
      else
        NomadButton(label: 'Filters · $filterCount', compact: true, onPressed: onFilters),
      NomadButton.secondary(
        label: 'Sort: $sortLabel',
        compact: true,
        onPressed: onSort,
        semanticLabel: 'Sort, currently $sortLabel',
      ),
    ],
  );
}

class _ActiveFilters<T> extends StatelessWidget {
  const _ActiveFilters({required this.controller, required this.config, required this.showClearAll});

  final ListQueryController controller;
  final ListConfig<T> config;
  final bool showClearAll;

  @override
  Widget build(BuildContext context) {
    final query = controller.query;
    final chips = [
      if (query.hasText) _Chip(label: 'Search: “${query.text.trim()}”', onRemove: controller.clearSearch),
      for (final MapEntry(key: id, value: value) in query.filters.entries)
        if (config.filterFor(id) case final filter?)
          _Chip(label: filter.describe(value), onRemove: () => controller.removeFilter(id)),
    ];
    if (chips.isEmpty && !showClearAll) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ...chips,
          if (showClearAll) NomadButton.ghost(label: 'Clear all', compact: true, onPressed: controller.clearAll),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.onRemove});

  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Container(
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(color: c.surfaceSunken, borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: NomadText(label, spec: NomadTypeTokens.bodyS)),
          IconButton(
            tooltip: 'Remove $label',
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.close, size: 16, color: c.inkSecondary),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

class _SortSheet<T> extends StatelessWidget {
  const _SortSheet({required this.config, required this.selected});

  final ListConfig<T> config;
  final String selected;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const NomadText('Sort by', spec: NomadTypeTokens.titleM),
        const SizedBox(height: 12),
        for (final sort in config.sorts) ...[
          if (sort.id == selected)
            NomadButton(
              label: sort.label,
              icon: NomadGlyphs.check,
              expand: true,
              onPressed: () => Navigator.of(context).pop(sort.id),
            )
          else
            NomadButton.secondary(label: sort.label, expand: true, onPressed: () => Navigator.of(context).pop(sort.id)),
          const SizedBox(height: 8),
        ],
      ],
    ),
  );
}

/// Edits a draft of the filters; nothing changes until "Show results".
class _FilterSheet<T> extends StatefulWidget {
  const _FilterSheet({required this.config, required this.items, required this.initial});

  final ListConfig<T> config;
  final List<T> items;
  final Map<String, Object> initial;

  @override
  State<_FilterSheet<T>> createState() => _FilterSheetState<T>();
}

class _FilterSheetState<T> extends State<_FilterSheet<T>> {
  late final Map<String, Object> _draft = {...widget.initial};
  final Map<String, (TextEditingController, TextEditingController)> _ranges = {};
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final filter in widget.config.filters.whereType<RangeFilter<T>>()) {
      final current = widget.initial[filter.id] as NumRange?;
      _ranges[filter.id] = (
        TextEditingController(text: current?.min?.toString() ?? ''),
        TextEditingController(text: current?.max?.toString() ?? ''),
      );
    }
  }

  @override
  void dispose() {
    for (final (min, max) in _ranges.values) {
      min.dispose();
      max.dispose();
    }
    super.dispose();
  }

  void _toggle(ChoiceFilter<T> filter, String option) => setState(() {
    final selected = {...?_draft[filter.id] as Set<String>?};
    if (!selected.remove(option)) selected.add(option);
    if (selected.isEmpty) {
      _draft.remove(filter.id);
    } else {
      _draft[filter.id] = selected;
    }
  });

  Future<void> _pickDays(DateRangeFilter<T> filter) async {
    final current = _draft[filter.id] as DayRange?;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDateRange: current == null ? null : DateTimeRange(start: current.start, end: current.end),
    );
    if (picked == null || !mounted) return;
    setState(() => _draft[filter.id] = (start: picked.start, end: picked.end));
  }

  void _reset() => setState(() {
    _draft.clear();
    for (final (min, max) in _ranges.values) {
      min.clear();
      max.clear();
    }
    _error = null;
  });

  void _apply() {
    for (final filter in widget.config.filters.whereType<RangeFilter<T>>()) {
      final (minField, maxField) = _ranges[filter.id]!;
      num? parse(String text) => text.trim().isEmpty
          ? null
          : (filter.integer ? int.tryParse(text.trim()) : double.tryParse(text.trim())) ?? double.nan;
      final min = parse(minField.text);
      final max = parse(maxField.text);
      if ((min?.isNaN ?? false) || (max?.isNaN ?? false) || (min ?? 0) < 0 || (max ?? 0) < 0) {
        setState(() => _error = '${filter.label}: enter non-negative ${filter.integer ? 'whole numbers' : 'numbers'}.');
        return;
      }
      if (min != null && max != null && min > max) {
        setState(() => _error = '${filter.label}: the minimum is above the maximum.');
        return;
      }
      if (min == null && max == null) {
        _draft.remove(filter.id);
      } else {
        _draft[filter.id] = (min: min, max: max);
      }
    }
    Navigator.of(context).pop(Map<String, Object>.of(_draft));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
          child: Row(
            children: [
              const Expanded(child: NomadText('Filters', spec: NomadTypeTokens.titleM)),
              NomadButton.ghost(label: 'Reset', compact: true, onPressed: _reset),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            children: [
              for (final filter in widget.config.filters) ...[
                NomadText(filter.label, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                const SizedBox(height: 8),
                switch (filter) {
                  ChoiceFilter<T>() => _choices(filter),
                  RangeFilter<T>() => _range(filter),
                  DateRangeFilter<T>() => _days(filter),
                },
                const SizedBox(height: 18),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_error != null) ...[
                NomadText(_error!, spec: NomadTypeTokens.bodyS, color: c.signalSos),
                const SizedBox(height: 8),
              ],
              NomadButton(label: 'Show results', expand: true, onPressed: _apply),
            ],
          ),
        ),
      ],
    );
  }

  Widget _choices(ChoiceFilter<T> filter) {
    final options = filter.optionsFor(widget.items);
    if (options.isEmpty) {
      return NomadText(
        'Nothing to filter by yet.',
        spec: NomadTypeTokens.bodyS,
        color: context.nomadColors.inkTertiary,
      );
    }
    final selected = {
      for (final option in (_draft[filter.id] as Set<String>?) ?? const <String>{}) option.toLowerCase(),
    };
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final option in options)
          if (selected.contains(option.toLowerCase()))
            NomadButton(
              label: filter.labelFor(option),
              icon: NomadGlyphs.check,
              compact: true,
              onPressed: () => _toggle(filter, option),
            )
          else
            NomadButton.secondary(
              label: filter.labelFor(option),
              compact: true,
              onPressed: () => _toggle(filter, option),
            ),
      ],
    );
  }

  Widget _range(RangeFilter<T> filter) {
    final (min, max) = _ranges[filter.id]!;
    final keyboard = TextInputType.numberWithOptions(decimal: !filter.integer);
    return Row(
      children: [
        Expanded(
          child: NomadTextField(label: 'Min', controller: min, keyboardType: keyboard),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: NomadTextField(label: 'Max', controller: max, keyboardType: keyboard),
        ),
      ],
    );
  }

  Widget _days(DateRangeFilter<T> filter) {
    final current = _draft[filter.id] as DayRange?;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        NomadButton.secondary(
          label: current == null ? 'Any date' : '${formatDay(current.start)} – ${formatDay(current.end)}',
          icon: NomadGlyphs.bookings,
          compact: true,
          onPressed: () => _pickDays(filter),
        ),
        if (current != null)
          NomadButton.ghost(
            label: 'Any date',
            compact: true,
            onPressed: () => setState(() => _draft.remove(filter.id)),
          ),
      ],
    );
  }
}
