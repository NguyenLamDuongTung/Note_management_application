import 'package:flutter_test/flutter_test.dart';
import 'package:papertrail_notes/src/note.dart';
import 'package:papertrail_notes/src/note_ai.dart';

Note _note(String id, String content, {bool locked = false}) => Note(
  id: id,
  title: 'Project note',
  content: content,
  updatedAt: DateTime.utc(2026, 12),
  locked: locked,
);

void main() {
  test(
    'AI context finds deep Vietnamese matches and excludes protected notes',
    () {
      final notes = [
        _note('other', 'Unrelated content'),
        _note('protected', 'Hạn nộp ngày 22.', locked: true),
        _note(
          'deadline',
          "${List.filled(600, 'Nội dung.').join(' ')} Hạn nộp ngày 20.",
        ),
      ];
      final selected = selectAiContext(notes, 'han nop ngay nao?');
      expect(selected.map((note) => note.id), ['deadline', 'other']);
      expect(selected.first.content, contains('Hạn nộp ngày 20'));
      expect(selected.first.content.length, lessThanOrEqualTo(1800));
    },
  );

  test('AI responses resolve citations only against the supplied notes', () {
    final notes = [_note('deadline', 'Submit on December 20.')];
    final result = parseAiResult(
      '{"answer":"December 20","sources":["missing","deadline","deadline"]}',
      notes,
      requireSources: true,
    );
    expect(result.answer, 'December 20');
    expect(result.sources.map((note) => note.id), ['deadline']);
    final unsupported = parseAiResult(
      '{"answer":"Unknown fact","sources":["missing"]}',
      notes,
      requireSources: true,
    );
    expect(unsupported.answer, contains('not enough information'));
    expect(unsupported.sources, isEmpty);
    expect(
      () => parseAiResult(
        '{"answer":"Missing citations"}',
        notes,
        requireSources: true,
      ),
      throwsFormatException,
    );
  });
}
