import 'package:flutter_test/flutter_test.dart';
import 'package:papertrail_notes/src/note.dart';

Note sample(String id, int day, {String? content, int? pin}) => Note(
  id: id,
  title: 'Note $id',
  content: content ?? 'Example',
  updatedAt: DateTime.utc(2026, 1, day),
  pinnedAt: pin == null ? null : DateTime.utc(2026, 1, pin),
);

void main() {
  test('a saved note round-trips its text and timestamps', () {
    final original = sample('a', 2, content: 'First\nSecond', pin: 3);
    final restored = Note.decode(original.encode());

    expect(restored.encode(), original.encode());
  });

  test('search matches title and content regardless of case', () {
    final notes = [
      sample('agenda', 1),
      sample('b', 2, content: 'Read the AGENDA'),
      sample('c', 3),
    ];

    expect(visibleNotes(notes, ' agenda ').map((note) => note.id), [
      'b',
      'agenda',
    ]);
  });

  test('pinned notes precede other notes and sort by pin time', () {
    final notes = [
      sample('newest', 9),
      sample('old-pin', 6, pin: 6),
      sample('new-pin', 1, pin: 7),
      sample('older', 2),
    ];

    expect(visibleNotes(notes, '').map((note) => note.id), [
      'new-pin',
      'old-pin',
      'newest',
      'older',
    ]);
  });
}
