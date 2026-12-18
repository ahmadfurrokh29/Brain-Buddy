import 'package:brain_buddy/core/models.dart';
import 'package:brain_buddy/core/parent_control.dart';
import 'package:brain_buddy/features/limits/limits_editor.dart';
import 'package:brain_buddy/features/limits/limits_screen.dart';
import 'package:brain_buddy/features/parent/parent_control_screen.dart' show lastSeenText;
import 'package:brain_buddy/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

/// Records what a parent's phone would send to the child's.
class _FakeChildEditor extends LimitsEditor {
  final sent = <Map<String, Object?>>[];

  @override
  bool get remote => true;

  @override
  Future<void> set(Map<String, Object?> values) async => sent.add(values);
}

AppConfig _config({String? managedBy, String lockMode = 'hard'}) => AppConfig.fromMap({
      'budget': 100,
      'lockMode': lockMode,
      'hardDuration': 'tomorrow',
      'emergencyPerWeek': 1,
      'managedBy': managedBy ?? '',
    });

Future<void> _show(WidgetTester tester, Widget body, {LimitsEditor? editor}) async {
  await tester.binding.setSurfaceSize(const Size(800, 2400));
  await tester.pumpWidget(ProviderScope(
    overrides: [if (editor != null) limitsEditorProvider.overrideWithValue(editor)],
    child: MaterialApp(theme: AppTheme.light(), home: Scaffold(body: body)),
  ));
  await tester.pump();
}

void main() {
  setUp(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets("a parent editing a child's limits: no Firm lock, no emergency unlocks, changes go to the child", (tester) async {
    final editor = _FakeChildEditor();
    await _show(tester, LimitsBody(c: _config()), editor: editor);
    expect(tester.takeException(), isNull);
    expect(find.text('Gentle'), findsOneWidget);
    expect(find.text('Firm'), findsNothing);
    expect(find.text('Hard'), findsOneWidget);
    expect(find.text('Emergency unlocks'), findsNothing);

    await tester.tap(find.byIcon(Icons.remove_rounded).first);
    expect(editor.sent, [
      {'budget': 95},
    ]);
  });

  testWidgets("a managed child's Limits: banner, everything visible but nothing changes", (tester) async {
    final c = _config(managedBy: 'Mom');
    expect(c.isManaged, isTrue);
    final editor = _FakeChildEditor();
    await _show(tester, LimitsBody(c: c, readOnly: true, header: const ManagedBanner(parent: 'Mom')), editor: editor);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Managed by Mom'), findsOneWidget);
    expect(find.text('Firm'), findsNothing);
    await tester.tap(find.byIcon(Icons.remove_rounded).first, warnIfMissed: false);
    expect(editor.sent, isEmpty);
  });

  testWidgets('your own Limits still offer every lock style and emergency unlocks', (tester) async {
    await _show(tester, LimitsBody(c: _config()));
    expect(tester.takeException(), isNull);
    expect(find.text('Firm'), findsOneWidget);
    expect(find.text('Emergency unlocks'), findsOneWidget);
  });

  test('last update text and day keys', () {
    final now = DateTime.now();
    expect(lastSeenText(now), 'just now');
    expect(lastSeenText(now.subtract(const Duration(minutes: 5))), '5 min ago');
    expect(lastSeenText(now.subtract(const Duration(hours: 3))), '3 h ago');
    expect(lastSeenText(now.subtract(const Duration(days: 1, hours: 1))), '1 day ago');
    expect(dayKeyOf(DateTime(2026, 3, 7)), '2026-03-07');
  });

  test("a managed phone's settings are read from the native map", () {
    expect(_config().isManaged, isFalse);
    expect(_config(managedBy: 'Dad').managedBy, 'Dad');
  });
}
