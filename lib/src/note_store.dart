import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import 'note.dart';

abstract interface class NoteStore {
  Future<List<Note>> readNotes();
  Future<void> save(Note note);
  Future<void> delete(String id);
  Future<bool> readGridView();
  Future<void> saveGridView(bool enabled);
}

class FirebaseNoteStore implements NoteStore {
  FirebaseNoteStore(this.uid);
  final String uid;
  final db = FirebaseFirestore.instance;
  final functions = FirebaseFunctions.instance;
  final sync = ValueNotifierStatus();
  int _pending = 0;

  CollectionReference<Map<String, dynamic>> get notes => db.collection('notes');
  DocumentReference<Map<String, dynamic>> get preferences =>
      db.collection('users').doc(uid);
  CollectionReference<Map<String, dynamic>> get labels =>
      preferences.collection('labels');

  Query<Map<String, dynamic>> get owned => notes.where('owner', isEqualTo: uid);

  Stream<List<Note>> watchOwned() =>
      owned.snapshots(includeMetadataChanges: true).map((snapshot) {
        sync.fromCache = snapshot.metadata.isFromCache;
        sync.pending = snapshot.metadata.hasPendingWrites || _pending > 0;
        sync.update();
        return snapshot.docs
            .map((doc) => Note.fromMap(doc.id, doc.data()))
            .toList();
      });

  Stream<List<Note>?> watchShared() => notes
      .where('sharedUids', arrayContains: uid)
      .snapshots(includeMetadataChanges: true)
      .map(
        (snapshot) => snapshot.metadata.isFromCache
            ? null
            : snapshot.docs
                  .map((doc) => Note.fromMap(doc.id, doc.data()))
                  .toList(),
      );

  Stream<Note?> watchNote(String id) => notes
      .doc(id)
      .snapshots(includeMetadataChanges: true)
      .where(
        (snapshot) =>
            !snapshot.metadata.isFromCache || snapshot.data()?['owner'] == uid,
      )
      .map(
        (snapshot) =>
            snapshot.exists ? Note.fromMap(id, snapshot.data()!) : null,
      );

  bool owns(Note note) => note.owner.isEmpty || note.owner == uid;

  bool canEdit(Note note) =>
      owns(note) || (note.members[uid] as Map?)?['role'] == 'edit';

  @override
  Future<List<Note>> readNotes() async => (await owned.get()).docs
      .map((doc) => Note.fromMap(doc.id, doc.data()))
      .toList();

  Future<void> _queue(Future<void> operation) async {
    _pending += 1;
    sync.error = null;
    sync.pending = true;
    sync.update();
    final completed = operation
        .then(
          (_) {},
          onError: (Object error, StackTrace stack) {
            sync.error = 'A change could not sync. Reopen the note and retry.';
            Error.throwWithStackTrace(error, stack);
          },
        )
        .whenComplete(() {
          _pending -= 1;
          sync.pending = _pending > 0;
          sync.update();
        });
    await completed.timeout(
      const Duration(milliseconds: 300),
      onTimeout: () {},
    );
  }

  @override
  Future<void> save(Note note) {
    final fields = note.toMap()..remove('pinnedAt');
    if (note.owner.isEmpty) {
      fields.addAll({
        'owner': uid,
        'locked': false,
        'pinnedAt': null,
        'labelIds': <String>[],
        'sharedUids': <String>[],
        'members': <String, dynamic>{},
      });
    }
    return _queue(notes.doc(note.id).set(fields, SetOptions(merge: true)));
  }

  Future<void> togglePin(Note note) => _queue(
    notes.doc(note.id).update({
      'pinnedAt': note.pinnedAt == null
          ? DateTime.now().toUtc().toIso8601String()
          : null,
    }),
  );

  Future<void> setLabels(Note note, List<String> ids) =>
      _queue(notes.doc(note.id).update({'labelIds': ids}));

  @override
  Future<void> delete(String id) async {
    await call('deleteNote', {'id': id});
  }

  @override
  Future<bool> readGridView() async =>
      (await preferences.get()).data()?['grid'] as bool? ?? true;

  @override
  Future<void> saveGridView(bool enabled) => savePreferences({'grid': enabled});

  Future<void> savePreferences(Map<String, dynamic> values) =>
      _queue(preferences.set(values, SetOptions(merge: true)));

  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> data,
  ) async {
    final response = await functions
        .httpsCallable(name)
        .call<Map<String, dynamic>>(data);
    return response.data;
  }
}

class ValueNotifierStatus {
  final changes = StreamController<String>.broadcast();
  bool fromCache = false;
  bool pending = false;
  String? error;
  String get message =>
      error ??
      (pending
          ? 'Changes pending sync'
          : fromCache
          ? 'Showing cached notes · waiting for connection'
          : 'All changes synced');
  void update() => changes.add(message);
}
