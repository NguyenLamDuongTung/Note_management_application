import 'dart:convert';

class Note {
  const Note({
    required this.id,
    required this.title,
    required this.content,
    required this.updatedAt,
    this.pinnedAt,
    this.owner = "",
    this.locked = false,
    this.labelIds = const [],
    this.members = const {},
  });

  final String id;
  final String title;
  final String content;
  final DateTime updatedAt;
  final DateTime? pinnedAt;
  final String owner;
  final bool locked;
  final List<String> labelIds;
  final Map<String, dynamic> members;

  Note withContent(String title, String content) => Note(
    id: id,
    title: title,
    content: content,
    updatedAt: updatedAt,
    pinnedAt: pinnedAt,
    owner: owner,
    locked: locked,
    labelIds: labelIds,
    members: members,
  );

  Map<String, dynamic> toMap() => {
    'title': title,
    'content': content,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'pinnedAt': pinnedAt?.toUtc().toIso8601String(),
  };

  factory Note.fromMap(String id, Map<String, dynamic> data) => Note(
    id: id,
    title: data['title'] as String,
    content: data['content'] as String,
    updatedAt: DateTime.parse(data['updatedAt'] as String),
    pinnedAt: DateTime.tryParse(data['pinnedAt'] as String? ?? ''),
    owner: data['owner'] as String? ?? '',
    locked: data['locked'] == true,
    labelIds: List<String>.from(data['labelIds'] as List? ?? []),
    members: Map<String, dynamic>.from(data['members'] as Map? ?? {}),
  );

  Note togglePin(DateTime now) => Note(
    id: id,
    title: title,
    content: content,
    updatedAt: updatedAt,
    pinnedAt: pinnedAt == null ? now : null,
    owner: owner,
    locked: locked,
    labelIds: labelIds,
    members: members,
  );

  String encode() => jsonEncode({
    'id': id,
    'title': title,
    'content': content,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'pinnedAt': pinnedAt?.toUtc().toIso8601String(),
  });

  factory Note.decode(String value) {
    final data = jsonDecode(value) as Map<String, dynamic>;
    final pinnedAt = data['pinnedAt'] as String?;
    return Note(
      id: data['id'] as String,
      title: data['title'] as String,
      content: data['content'] as String,
      updatedAt: DateTime.parse(data['updatedAt'] as String),
      pinnedAt: pinnedAt == null ? null : DateTime.parse(pinnedAt),
    );
  }
}

List<Note> visibleNotes(Iterable<Note> notes, String query) {
  final keyword = query.trim().toLowerCase();
  return notes.where((note) {
    return note.title.toLowerCase().contains(keyword) ||
        note.content.toLowerCase().contains(keyword);
  }).toList()..sort((first, second) {
    final firstPin = first.pinnedAt;
    final secondPin = second.pinnedAt;
    if (firstPin != null && secondPin == null) return -1;
    if (secondPin != null && firstPin == null) return 1;
    final order = (secondPin ?? second.updatedAt).compareTo(
      firstPin ?? first.updatedAt,
    );
    return order == 0 ? first.id.compareTo(second.id) : order;
  });
}
