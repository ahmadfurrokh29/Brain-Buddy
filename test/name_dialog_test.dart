import 'package:brain_buddy/features/parent/name_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('naming a phone closes cleanly and returns the name', (tester) async {
    String? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showNameDialog(context, title: 'Name this phone', initial: "Ali's phone", canCancel: false),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '  Ali tablet ');
    await tester.tap(find.text('Save'));
    // The closing animation runs to the end: this is where the old dialog crashed.
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(result, 'Ali tablet');
    expect(find.byType(AlertDialog), findsNothing);
  });
}
