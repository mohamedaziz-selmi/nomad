import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_ui/nomad_ui.dart';

void main() {
  testWidgets('expanded button toggling loading quickly holds its width without asserting', (tester) async {
    Widget button({required bool loading}) => MaterialApp(
      theme: NomadTheme.dark(),
      home: Center(
        child: SizedBox(
          width: 300,
          child: NomadButton(label: 'Save', expand: true, loading: loading, onPressed: () {}),
        ),
      ),
    );
    await tester.pumpWidget(button(loading: false));
    final width = tester.getSize(find.byType(NomadButton)).width;
    await tester.pumpWidget(button(loading: true));
    await tester.pump(const Duration(milliseconds: 30));
    expect(tester.getSize(find.byType(NomadButton)).width, width);
    // Back before the 120 ms press animation ends (fast saves do this).
    await tester.pumpWidget(button(loading: false));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
