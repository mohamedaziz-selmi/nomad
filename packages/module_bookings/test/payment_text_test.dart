import 'package:flutter_test/flutter_test.dart';
import 'package:module_bookings/src/payments/payment_panel.dart';

String _local(DateTime utc) {
  final at = utc.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(at.day)}/${two(at.month)}/${at.year} · ${two(at.hour)}:${two(at.minute)}';
}

void main() {
  test('a departure in the server description is shown as local day and time', () {
    expect(
      readableInstants('Lisbon → Porto · 2027-05-10T09:00:00Z'),
      'Lisbon → Porto · ${_local(DateTime.utc(2027, 5, 10, 9))}',
    );
    expect(
      readableInstants('Tunis → Paris · 2027-04-02T15:00:00.000+01:00'),
      'Tunis → Paris · ${_local(DateTime.utc(2027, 4, 2, 14))}',
    );
  });

  test('text without a zoned instant stays as written', () {
    expect(readableInstants('Seaside flat · 3 nights'), 'Seaside flat · 3 nights');
    expect(readableInstants('Check-in 2027-05-10'), 'Check-in 2027-05-10');
    expect(readableInstants('Lisbon city break · 1 traveller'), 'Lisbon city break · 1 traveller');
  });
}
