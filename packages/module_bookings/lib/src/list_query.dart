import 'dart:async';

import 'package:flutter/widgets.dart';

/// Inclusive numeric bounds; a null side is open.
typedef NumRange = ({num? min, num? max});

/// Inclusive calendar days; times of day are ignored.
typedef DayRange = ({DateTime start, DateTime end});

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);

/// One filter a list offers. Active values live in [ListQuery.filters] under [id]:
/// a `Set<String>` for [ChoiceFilter], a [NumRange] for [RangeFilter] and a
/// [DayRange] for [DateRangeFilter].
sealed class ListFilter<T> {
  const ListFilter({required this.id, required this.label});

  final String id;
  final String label;

  bool matches(T item, Object value);

  /// Chip text for an active value.
  String describe(Object value);
}

/// Pick one or more values. Selected values are alternatives (any may match)
/// unless [matchAll], where the record must have every selected value.
class ChoiceFilter<T> extends ListFilter<T> {
  const ChoiceFilter({
    required super.id,
    required super.label,
    required this.values,
    this.options,
    this.optionLabel,
    this.matchAll = false,
  });

  /// The values a record has for this filter.
  final Iterable<String> Function(T item) values;

  /// Fixed options, in display order. When null they come from the records.
  final List<String>? options;
  final String Function(String option)? optionLabel;
  final bool matchAll;

  String labelFor(String option) => optionLabel?.call(option) ?? option;

  /// Fixed options, or the distinct values present in [items] (case-insensitive).
  List<String> optionsFor(Iterable<T> items) {
    if (options != null) return options!;
    final seen = <String, String>{};
    for (final item in items) {
      for (final value in values(item)) {
        final trimmed = value.trim();
        if (trimmed.isNotEmpty) seen.putIfAbsent(trimmed.toLowerCase(), () => trimmed);
      }
    }
    return seen.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  @override
  bool matches(T item, Object value) {
    final selected = {for (final option in value as Set<String>) option.toLowerCase()};
    if (selected.isEmpty) return true;
    final has = {for (final option in values(item)) option.trim().toLowerCase()};
    return matchAll ? has.containsAll(selected) : selected.any(has.contains);
  }

  @override
  String describe(Object value) => '$label: ${(value as Set<String>).map(labelFor).join(', ')}';
}

/// Numeric bounds such as price, budget or guests.
class RangeFilter<T> extends ListFilter<T> {
  const RangeFilter({required super.id, required super.label, required this.value, this.integer = false});

  final num? Function(T item) value;

  /// Whole numbers only (counts).
  final bool integer;

  @override
  bool matches(T item, Object range) {
    final bounds = range as NumRange;
    final number = value(item);
    if (number == null) return false;
    return (bounds.min == null || number >= bounds.min!) && (bounds.max == null || number <= bounds.max!);
  }

  String _format(num number) =>
      integer || number == number.roundToDouble() ? number.round().toString() : number.toStringAsFixed(2);

  @override
  String describe(Object range) {
    final bounds = range as NumRange;
    if (bounds.min != null && bounds.max != null) return '$label: ${_format(bounds.min!)}–${_format(bounds.max!)}';
    if (bounds.min != null) return '$label: ≥ ${_format(bounds.min!)}';
    return '$label: ≤ ${_format(bounds.max!)}';
  }
}

/// A date, or a period when [end] is given, that must fall in (or overlap) the
/// selected days. A null side of a period is open-ended.
class DateRangeFilter<T> extends ListFilter<T> {
  const DateRangeFilter({required super.id, required super.label, required this.start, this.end});

  final DateTime? Function(T item) start;
  final DateTime? Function(T item)? end;

  @override
  bool matches(T item, Object range) {
    final days = range as DayRange;
    final from = _day(days.start);
    final to = _day(days.end);
    final begins = start(item);
    if (end == null) {
      if (begins == null) return false;
      final day = _day(begins);
      return !day.isBefore(from) && !day.isAfter(to);
    }
    final ends = end!(item);
    return (begins == null || !_day(begins).isAfter(to)) && (ends == null || !_day(ends).isBefore(from));
  }

  @override
  String describe(Object range) {
    final days = range as DayRange;
    return '$label: ${formatDay(days.start)} – ${formatDay(days.end)}';
  }
}

class SortOption<T> {
  const SortOption({required this.id, required this.label, required this.compare});

  final String id;
  final String label;
  final Comparator<T> compare;
}

/// Orders by [key]; records without a key always come last.
SortOption<T> sortBy<T>({
  required String id,
  required String label,
  required Comparable<dynamic>? Function(T item) key,
  bool descending = false,
}) => SortOption(
  id: id,
  label: label,
  compare: (a, b) {
    final ka = key(a);
    final kb = key(b);
    if (ka == null || kb == null) return ka == null ? (kb == null ? 0 : 1) : -1;
    return descending ? kb.compareTo(ka) : ka.compareTo(kb);
  },
);

/// What the user asked for: search text, active filters and the sort.
@immutable
class ListQuery {
  const ListQuery({this.text = '', this.filters = const {}, this.sortId});

  final String text;
  final Map<String, Object> filters;

  /// Null means the list's default sort.
  final String? sortId;

  bool get hasText => text.trim().isNotEmpty;
  bool get hasFilters => filters.isNotEmpty;
}

/// A [ChoiceFilter] over an enum, labelled with [enumLabel].
ChoiceFilter<T> enumChoice<T, E extends Enum>({
  required String id,
  required String label,
  required List<E> values,
  required E Function(T item) value,
}) => ChoiceFilter(
  id: id,
  label: label,
  values: (item) => [value(item).name],
  options: [for (final option in values) option.name],
  optionLabel: (name) => enumLabel(values.byName(name)),
);

/// Search, filter and sort definitions for one list. Each module keeps its own
/// fields; only the mechanics are shared.
class ListConfig<T> {
  const ListConfig({required this.searchFields, required this.filters, required this.sorts});

  /// Text a search term may match (partial, case-insensitive).
  final Iterable<String> Function(T item) searchFields;
  final List<ListFilter<T>> filters;

  /// The first option is the default.
  final List<SortOption<T>> sorts;

  SortOption<T> sortFor(String? id) => sorts.firstWhere((sort) => sort.id == id, orElse: () => sorts.first);

  ListFilter<T>? filterFor(String id) => filters.where((filter) => filter.id == id).firstOrNull;

  /// Every search term must appear in some field, and every active filter must match.
  List<T> apply(Iterable<T> items, ListQuery query) {
    final terms = query.text.toLowerCase().split(RegExp(r'\s+')).where((term) => term.isNotEmpty).toList();
    final active = [
      for (final MapEntry(key: id, value: value) in query.filters.entries)
        if (filterFor(id) case final filter?) (filter, value),
    ];
    final matches = <(int, T)>[];
    var index = 0;
    for (final item in items) {
      final position = index++;
      if (terms.isNotEmpty) {
        final haystack = searchFields(item).map((field) => field.toLowerCase()).toList();
        if (!terms.every((term) => haystack.any((field) => field.contains(term)))) continue;
      }
      if (!active.every((entry) => entry.$1.matches(item, entry.$2))) continue;
      matches.add((position, item));
    }
    final compare = sortFor(query.sortId).compare;
    // The original order breaks ties, so the sort is stable.
    matches.sort((a, b) {
      final result = compare(a.$2, b.$2);
      return result != 0 ? result : a.$1.compareTo(b.$1);
    });
    return [for (final (_, item) in matches) item];
  }
}

/// Holds a list's [ListQuery] and debounces typing in [searchField].
class ListQueryController extends ChangeNotifier {
  ListQueryController({this.debounce = const Duration(milliseconds: 250)}) {
    searchField.addListener(_onTyped);
  }

  final Duration debounce;
  final TextEditingController searchField = TextEditingController();
  Timer? _timer;
  ListQuery _query = const ListQuery();

  ListQuery get query => _query;

  void _onTyped() {
    final text = searchField.text;
    if (text == _query.text) return;
    _timer?.cancel();
    // Clearing is applied at once; typing waits for a pause.
    if (text.trim().isEmpty) {
      _set(ListQuery(filters: _query.filters, sortId: _query.sortId));
    } else {
      _timer = Timer(debounce, () => _set(ListQuery(text: text, filters: _query.filters, sortId: _query.sortId)));
    }
  }

  void _set(ListQuery query) {
    _query = query;
    notifyListeners();
  }

  void clearSearch() {
    _timer?.cancel();
    searchField.clear();
    _set(ListQuery(filters: _query.filters, sortId: _query.sortId));
  }

  void setFilters(Map<String, Object> filters) =>
      _set(ListQuery(text: _query.text, filters: Map.unmodifiable(filters), sortId: _query.sortId));

  void removeFilter(String id) => setFilters({..._query.filters}..remove(id));

  void clearFilters() => setFilters(const {});

  void setSort(String? sortId) => _set(ListQuery(text: _query.text, filters: _query.filters, sortId: sortId));

  void clearAll() {
    _timer?.cancel();
    searchField.clear();
    _set(const ListQuery());
  }

  @override
  void dispose() {
    _timer?.cancel();
    searchField
      ..removeListener(_onTyped)
      ..dispose();
    super.dispose();
  }
}

String formatDay(DateTime value) =>
    '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';

/// `inProgress` → `in progress`.
String enumLabel(Enum value) =>
    value.name.replaceAllMapped(RegExp('[A-Z]'), (match) => ' ${match.group(0)!.toLowerCase()}');

const _currencySymbols = {'USD': r'$', 'EUR': '€', 'GBP': '£', 'JPY': '¥'};

/// [decimals] follows the currency: 2 for most, 0 for JPY, 3 for TND.
String formatMoney(double value, String currency, {int decimals = 2}) {
  final symbol = _currencySymbols[currency];
  final amount = value.toStringAsFixed(decimals);
  return symbol == null ? '$currency $amount' : '$symbol$amount';
}
