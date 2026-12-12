import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papertrail_notes/main.dart';
import 'package:papertrail_notes/src/account.dart';
import 'package:papertrail_notes/src/app_theme.dart';
import 'package:papertrail_notes/src/note.dart';
import 'package:papertrail_notes/src/note_store.dart';

class MemoryNoteStore implements NoteStore {
  final notes = <String, Note>{};
  bool grid = true;

  @override
  Future<List<Note>> readNotes() async => notes.values.toList();

  @override
  Future<void> save(Note note) async {
    notes[note.id] = note;
  }

  @override
  Future<void> delete(String id) async {
    notes.remove(id);
  }

  @override
  Future<bool> readGridView() async => grid;

  @override
  Future<void> saveGridView(bool enabled) async {
    grid = enabled;
  }
}

void main() {
  late MemoryNoteStore store;

  setUp(() => store = MemoryNoteStore());

  Future<void> startApp(WidgetTester tester) async {
    await tester.pumpWidget(PaperNotesApp(openStore: () async => store));
    await tester.pumpAndSettle();
  }

  testWidgets('an incomplete note waits and a complete note autosaves', (
    tester,
  ) async {
    await startApp(tester);
    await tester.tap(find.text('New note'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'Plan');
    await tester.pump(const Duration(milliseconds: 500));
    expect(store.notes, isEmpty);

    await tester.enterText(
      find.widgetWithText(TextField, 'Content'),
      'Review the project brief',
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(store.notes.values.single.title, 'Plan');
    expect(find.text('Saved on this device'), findsOneWidget);
  });

  testWidgets('the workspace adapts between desktop and a narrow viewport', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    await startApp(tester);

    expect(find.text('Paper Notes'), findsOneWidget);
    expect(find.text('My notes'), findsOneWidget);
    expect(find.text('New note'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.binding.setSurfaceSize(const Size(360, 740));
    await tester.pumpAndSettle();

    expect(find.text('Paper Notes'), findsOneWidget);
    expect(find.text('My notes'), findsNothing);
    expect(find.text('New note'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Search notes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the sign-in and registration forms fit a narrow viewport', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(360, 740));
    await tester.pumpWidget(
      MaterialApp(theme: paperTheme(dark: false), home: const AuthPage()),
    );

    expect(find.text('Sign in'), findsOneWidget);
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();

    expect(find.text('Create your account'), findsOneWidget);
    expect(
      find.widgetWithText(TextFormField, 'Confirm password'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the grid-to-list switch persists its preference', (
    tester,
  ) async {
    await startApp(tester);
    await tester.tap(find.byTooltip('Switch to list view'));
    await tester.pumpAndSettle();

    expect(store.grid, isFalse);
    expect(find.byTooltip('Switch to grid view'), findsOneWidget);
  });

  testWidgets(
    'deletion asks for confirmation and cancellation keeps the note',
    (tester) async {
      await store.save(
        Note(
          id: 'keep',
          title: 'Keep me',
          content: 'A test note',
          updatedAt: DateTime.utc(2026),
        ),
      );
      await startApp(tester);
      await tester.tap(find.byTooltip('Note actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Delete note?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(store.notes, contains('keep'));
      expect(find.text('Keep me'), findsOneWidget);
    },
  );
}
