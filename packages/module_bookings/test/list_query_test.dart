import 'package:flutter_test/flutter_test.dart';
import 'package:module_bookings/src/list_query.dart';

class _Row {
  const _Row(this.name, this.city, this.price, this.date, {this.tags = const [], this.end});

  final String name;
  final String city;
  final double price;
  final DateTime? date;
  final DateTime? end;
  final List<String> tags;
}

final _config = ListConfig<_Row>(
  searchFields: (row) => [row.name, row.city],
  filters: [
    ChoiceFilter(id: 'city', label: 'City', values: (row) => [row.city]),
    ChoiceFilter(id: 'tags', label: 'Tags', values: (row) => row.tags, matchAll: true),
    RangeFilter(id: 'price', label: 'Price', value: (row) => row.price),
    DateRangeFilter(id: 'date', label: 'Date', start: (row) => row.date),
    DateRangeFilter(id: 'period', label: 'Period', start: (row) => row.date, end: (row) => row.end),
  ],
  sorts: [
    sortBy(id: 'name', label: 'Name', key: (row) => row.name.toLowerCase()),
    sortBy(id: 'price-high', label: 'Price', key: (row) => row.price, descending: true),
    sortBy(id: 'date', label: 'Date', key: (row) => row.date),
  ],
);

final _rows = [
  _Row('Lisbon flat', 'Lisbon', 120, DateTime(2026, 5, 1), tags: ['wifi', 'pool'], end: DateTime(2026, 5, 10)),
  _Row('Porto loft', 'Porto', 80, DateTime(2026, 6, 1), tags: ['wifi']),
  const _Row('Alfama room', 'lisbon', 80, null),
  _Row('Rome studio', 'Rome', 200, DateTime(2026, 5, 20)),
];

List<String> _names(ListQuery query) => [for (final row in _config.apply(_rows, query)) row.name];

void main() {
  test('search is partial, case-insensitive and needs every term', () {
    expect(_names(const ListQuery(text: 'LIS')), ['Alfama room', 'Lisbon flat']);
    expect(_names(const ListQuery(text: 'lisbon fla')), ['Lisbon flat']);
    expect(_names(const ListQuery(text: 'nowhere')), isEmpty);
    expect(_names(const ListQuery(text: '   ')), hasLength(4));
  });

  test('filters combine with search and with each other', () {
    expect(
      _names(
        const ListQuery(
          text: 'o',
          filters: {
            'city': {'Lisbon', 'Porto'},
            'price': (min: 0, max: 100),
          },
        ),
      ),
      ['Alfama room', 'Porto loft'],
    );
    expect(
      _names(
        const ListQuery(
          filters: {
            'tags': {'wifi', 'pool'},
          },
        ),
      ),
      ['Lisbon flat'],
    );
  });

  test('derived choice options are distinct regardless of case', () {
    final city = _config.filterFor('city')! as ChoiceFilter<_Row>;
    expect(city.optionsFor(_rows), ['Lisbon', 'Porto', 'Rome']);
  });

  test('date filters match single days and overlapping periods', () {
    final may = (start: DateTime(2026, 5, 1), end: DateTime(2026, 5, 31));
    expect(_names(ListQuery(filters: {'date': may})), ['Lisbon flat', 'Rome studio']);
    final midMay = (start: DateTime(2026, 5, 5), end: DateTime(2026, 5, 6));
    // A period with no dates at all is open-ended, so it overlaps everything.
    expect(_names(ListQuery(filters: {'period': midMay})), ['Alfama room', 'Lisbon flat']);
  });

  test('sorts are stable and put missing keys last', () {
    expect(_names(const ListQuery(sortId: 'price-high')), ['Rome studio', 'Lisbon flat', 'Porto loft', 'Alfama room']);
    expect(_names(const ListQuery(sortId: 'date')).last, 'Alfama room');
    expect(_names(const ListQuery(sortId: 'unknown')).first, 'Alfama room');
  });

  testWidgets('typing is debounced and clearing is immediate', (tester) async {
    final controller = ListQueryController();
    addTearDown(controller.dispose);
    controller.searchField.text = 'lis';
    expect(controller.query.text, isEmpty);
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.query.text, 'lis');

    controller
      ..setFilters({
        'city': {'Lisbon'},
      })
      ..setSort('date');
    controller.searchField.clear();
    expect(controller.query.text, isEmpty);
    expect(controller.query.filters, isNotEmpty);

    controller.clearAll();
    expect(controller.query.hasFilters, isFalse);
    expect(controller.query.sortId, isNull);
  });
}
