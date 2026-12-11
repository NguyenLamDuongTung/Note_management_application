import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:papertrail_notes/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('register, autosave, and find a note through Firebase', (
    tester,
  ) async {
    await app.main();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    final suffix = DateTime.now().microsecondsSinceEpoch;
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Display name'),
      'Demo',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'test-$suffix@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'test-password-123',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Confirm password'),
      'test-password-123',
    );
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle(const Duration(seconds: 1));

    await tester.tap(find.text('New note'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'Sprint plan',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Content'),
      'Review the budget',
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle(const Duration(seconds: 1));

    await tester.enterText(
      find.widgetWithText(TextField, 'Search notes'),
      'budget',
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 500));
    expect(find.text('Sprint plan'), findsOneWidget);
    expect(find.text('Review the budget'), findsOneWidget);
  });
}
