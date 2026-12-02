import 'package:campuslink/data/local_repository.dart';
import 'package:campuslink/data/providers.dart';
import 'package:campuslink/features/community/team_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> settle(WidgetTester t, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

Future<void> open(WidgetTester tester, String email) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await tester.runAsync(SharedPreferences.getInstance);
  final repo = LocalRepository(prefs!);
  await tester.runAsync(() => repo.signIn(email: email, password: 'password1'));
  await tester.pumpWidget(ProviderScope(
    overrides: [repositoryProvider.overrideWithValue(repo), isDemoModeProvider.overrideWithValue(true)],
    child: const MaterialApp(home: TeamScreen()),
  ));
  await settle(tester);
}

Future<void> pickRuth(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField).first, 'ruth');
  await settle(tester);
  await tester.tap(find.text('Ruth Namuli').first);
  await settle(tester);
  await tester.tap(find.text('Yes, choose this person'));
  await settle(tester);
}

void main() {
  testWidgets('super admin: tap a role, pick a person, give it, see them in the team', (tester) async {
    await open(tester, 'super@x.ug');
    await tester.tap(find.text('Guild minister'));
    await settle(tester);
    await pickRuth(tester);
    expect(find.text('Give role: Guild minister'), findsOneWidget);
    expect(find.text('News and clarifications'), findsOneWidget, reason: 'the sheet lists exactly what they can do');
    expect(find.text('Appoint office members'), findsNothing);
    await tester.ensureVisible(find.text('Give role'));
    await tester.tap(find.text('Give role'));
    await settle(tester);
    expect(find.textContaining('Ruth Namuli is now Guild Minister'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('Guild Minister · until'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Guild Minister · until'), findsOneWidget);
  });

  testWidgets('a staff power needs an "I trust" tick before it can be given', (tester) async {
    await open(tester, 'super@x.ug');
    await tester.ensureVisible(find.text('Moderator'));
    await tester.pump();
    await tester.tap(find.text('Moderator'), warnIfMissed: true);
    await settle(tester);
    await pickRuth(tester);
    final give = find.widgetWithText(FilledButton, 'Give role');
    await tester.ensureVisible(give);
    expect(tester.widget<FilledButton>(give).onPressed, isNull);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    expect(tester.widget<FilledButton>(give).onPressed, isNotNull);
  });

  testWidgets('a guild president sees only the guild roles they may give', (tester) async {
    await open(tester, 'president@x.ug');
    expect(find.text('Guild minister'), findsOneWidget);
    expect(find.text('Guild leader'), findsNothing);
    expect(find.text('Newsroom reporter'), findsNothing);
    expect(find.text('Moderator'), findsNothing);
    expect(find.text('Lecturer'), findsNothing);
  });

  testWidgets('lecturer: type unit codes, see them as chips, give the role', (tester) async {
    await open(tester, 'super@x.ug');
    await tester.ensureVisible(find.text('Lecturer'));
    await tester.pump();
    await tester.tap(find.text('Lecturer'));
    await settle(tester);
    await pickRuth(tester);
    final give = find.widgetWithText(FilledButton, 'Give role');
    await tester.ensureVisible(give);
    expect(tester.widget<FilledButton>(give).onPressed, isNull, reason: 'no units yet');
    await tester.enterText(find.widgetWithText(TextField, 'Units they teach'), 'bit 1101, BSE1203');
    await tester.pump();
    expect(find.widgetWithText(Chip, 'BIT1101'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'BSE1203'), findsOneWidget);
    await tester.ensureVisible(give);
    await tester.tap(give);
    await settle(tester);
    expect(find.textContaining('now teaches BIT1101, BSE1203'), findsOneWidget);
  });

  testWidgets('a plain student is told it is not allowed', (tester) async {
    await open(tester, 'student@x.ug');
    expect(find.text('Not allowed'), findsOneWidget);
  });
}
