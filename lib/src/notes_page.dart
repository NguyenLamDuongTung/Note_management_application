import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';

import 'account.dart';
import 'note.dart';
import 'note_actions.dart';
import 'note_editor.dart';
import 'note_store.dart';

class NotesPage extends StatefulWidget {
  const NotesPage({
    super.key,
    required this.openStore,
    this.firebase,
    this.user,
    this.preferences = const {},
  });

  final Future<NoteStore> Function() openStore;

  final FirebaseNoteStore? firebase;
  final User? user;
  final Map<String, dynamic> preferences;

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  NoteStore? _store;
  List<Note> _notes = [];
  String _query = '';
  bool _grid = true;
  bool _busy = false;
  bool _loadFailed = false;
  List<Note> _shared = [];
  bool _showShared = false;
  bool _verified = false;
  bool _checking = false;
  String? _labelId;
  Map<String, String> _labels = {};
  final _unlocked = <String, String>{};
  final _subscriptions = <StreamSubscription<dynamic>>[];
  String? _syncStatus;
  Timer? _searchTimer;
  NoteActions get _actions => NoteActions(widget.firebase!);

  @override
  void didUpdateWidget(covariant NotesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.firebase != null &&
        oldWidget.preferences != widget.preferences) {
      _grid = widget.preferences['grid'] as bool? ?? true;
    }
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    super.dispose();
  }

  void _listen<T>(Stream<T> source, void Function(T) apply) {
    _subscriptions.add(
      source.listen(
        (value) {
          if (mounted) setState(() => apply(value));
        },
        onError: (Object error) {
          if (mounted) setState(() => _syncStatus = errorMessage(error));
        },
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    final store = widget.firebase;
    if (store == null) {
      _load();
      return;
    }
    _store = store;
    _grid = widget.preferences['grid'] as bool? ?? true;
    _verified = widget.user?.emailVerified ?? false;
    _syncStatus = 'Connecting…';
    _listen(store.watchOwned(), (notes) => _notes = notes);
    _listen(store.watchShared(), (notes) => _shared = notes);
    _listen(store.sync.changes.stream, (status) => _syncStatus = status);
    _listen(store.labels.snapshots(), (snapshot) {
      _labels = {
        for (final doc in snapshot.docs) doc.id: doc.data()['name'] as String,
      };
      if (!_labels.containsKey(_labelId)) _labelId = null;
    });
  }

  Future<void> _load() async {
    try {
      final store = _store ?? await widget.openStore();
      final notes = await store.readNotes();
      final grid = await store.readGridView();
      if (!mounted) return;
      setState(() {
        _store = store;
        _notes = notes;
        _grid = grid;
      });
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  Future<void> _perform(Future<void> Function(NoteStore) action) async {
    final store = _store;
    if (_busy || store == null) return;
    setState(() => _busy = true);
    try {
      await action(store);
      if (!mounted) return;
      if (widget.firebase == null) await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update notes. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([Note? note]) async {
    final store = _store;
    if (store == null || _busy) return;
    String? password;
    if (note?.locked == true) {
      password = await _actions.prompt(
        context,
        'Unlock note',
        'Note password',
        secret: true,
      );
      if (password == null || !mounted) return;
      final unlocked = await _actions.unlock(context, note!, password);
      if (unlocked == null || !mounted) return;
      _unlocked[note.id] = password;
      note = unlocked;
    }
    if (!mounted) return;
    final selected = note;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => NoteEditor(
          store: store,
          note: selected,
          password: password,
          fontSize: (widget.preferences['fontSize'] as int? ?? 16).toDouble(),
        ),
      ),
    );
    if (mounted && widget.firebase == null) await _load();
  }

  Future<void> _verification({required bool resend}) async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      if (resend) await widget.user!.sendEmailVerification();
      await widget.user!.reload();
      if (!mounted) return;
      setState(
        () => _verified =
            FirebaseAuth.instance.currentUser?.emailVerified ?? false,
      );
      if (resend) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Verification email sent.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessage(error))));
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _renameLabel([String? id]) async {
    final name = await _actions.prompt(
      context,
      id == null ? 'New label' : 'Rename label',
      'Label name',
    );
    if (name == null || !mounted) return;
    final labels = widget.firebase!.labels;
    await _actions.run(
      context,
      () => id == null
          ? labels.doc().set({'name': name})
          : labels.doc(id).update({'name': name}),
    );
  }

  Future<void> _manageLabel(String id) async {
    final action = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(_labels[id] ?? 'Label'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'rename'),
            child: const Text('Rename label'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'delete'),
            child: const Text('Delete label'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'rename') {
      await _renameLabel(id);
      return;
    }
    if (action == 'delete') {
      await _actions.run(
        context,
        () => widget.firebase!.labels.doc(id).delete(),
      );
    }
  }

  Future<void> _assignLabels(Note note) async {
    final selected = note.labelIds.toSet();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, redraw) => AlertDialog(
          title: const Text('Note labels'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_labels.isEmpty)
                    const Text('Create a label from the notes page first.'),
                  for (final entry in _labels.entries)
                    CheckboxListTile(
                      value: selected.contains(entry.key),
                      title: Text(entry.value),
                      onChanged: (checked) => redraw(() {
                        if (checked == true) {
                          selected.add(entry.key);
                        } else {
                          selected.remove(entry.key);
                        }
                      }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (result == true && mounted) {
      await _actions.run(
        context,
        () => widget.firebase!.setLabels(
          note,
          selected.where(_labels.containsKey).toList(),
        ),
      );
    }
  }

  void _openReference(String id) {
    for (final note in [..._notes, ..._shared]) {
      if (note.id == id) {
        unawaited(_edit(note));
        return;
      }
    }
  }

  Future<void> _delete(Note note) => _perform((store) async {
    String? password;
    if (note.locked) {
      password = await _actions.prompt(
        context,
        'Unlock note',
        'Note password',
        secret: true,
      );
      if (password == null || !mounted) return;
      if (await _actions.unlock(context, note, password) == null || !mounted) {
        return;
      }
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete note?'),
        content: const Text(
          'This permanently removes the note and its attachments.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (store is FirebaseNoteStore) {
      await store.call('deleteNote', {'id': note.id, 'password': password});
    } else {
      await store.delete(note.id);
    }
  });

  @override
  Widget build(BuildContext context) {
    final ready = _store != null && !_loadFailed;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Papertrail'),
        centerTitle: false,
        actions: [
          if (widget.firebase != null) ...[
            IconButton(
              onPressed: () => _actions.ai(
                context,
                unlocked: Map.of(_unlocked),
                openNote: _openReference,
              ),
              tooltip: 'Ask your notes',
              icon: const Icon(Icons.auto_awesome),
            ),
            IconButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) =>
                      AccountPage(store: widget.firebase!, user: widget.user!),
                ),
              ),
              tooltip: 'Profile and preferences',
              icon: const Icon(Icons.person_outline),
            ),
            IconButton(
              onPressed: () => FirebaseAuth.instance.signOut(),
              tooltip: 'Sign out',
              icon: const Icon(Icons.logout),
            ),
          ],
          if (ready)
            IconButton(
              onPressed: _busy
                  ? null
                  : () {
                      final next = !_grid;
                      setState(() => _grid = next);
                      _perform((store) => store.saveGridView(next));
                    },
              tooltip: _grid ? 'Switch to list view' : 'Switch to grid view',
              icon: Icon(_grid ? Icons.view_list : Icons.grid_view),
            ),
        ],
      ),
      floatingActionButton: ready
          ? FloatingActionButton.extended(
              onPressed: _busy ? null : () => _edit(),
              icon: const Icon(Icons.add),
              label: const Text('New note'),
            )
          : null,
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loadFailed) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Could not open local notes.'),
            TextButton(
              onPressed: () {
                setState(() => _loadFailed = false);
                _load();
              },
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    if (_store == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final active = _showShared
        ? _shared
        : _notes.where(
            (note) => _labelId == null || note.labelIds.contains(_labelId),
          );
    final notes = visibleNotes(active, _query);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.firebase != null) ...[
              if (!_verified)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Card(
                    color: Theme.of(context).colorScheme.tertiaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Wrap(
                        spacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text(
                            'Verify your email to activate your account.',
                          ),
                          TextButton(
                            onPressed: _checking
                                ? null
                                : () => _verification(resend: true),
                            child: const Text('Resend email'),
                          ),
                          TextButton(
                            onPressed: _checking
                                ? null
                                : () => _verification(resend: false),
                            child: const Text('Check status'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    ChoiceChip(
                      label: const Text('My notes'),
                      selected: !_showShared,
                      onSelected: (_) => setState(() => _showShared = false),
                    ),
                    ChoiceChip(
                      label: const Text('Shared with me'),
                      selected: _showShared,
                      onSelected: (_) => setState(() => _showShared = true),
                    ),
                  ],
                ),
              ),
              if (!_showShared)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      for (final entry in _labels.entries)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: InputChip(
                            label: Text(entry.value),
                            selected: _labelId == entry.key,
                            onSelected: (selected) => setState(
                              () => _labelId = selected ? entry.key : null,
                            ),
                            deleteIcon: const Icon(Icons.more_horiz),
                            deleteButtonTooltipMessage: 'Manage label',
                            onDeleted: () => _manageLabel(entry.key),
                          ),
                        ),
                      TextButton.icon(
                        onPressed: _renameLabel,
                        icon: const Icon(Icons.add),
                        label: const Text('Label'),
                      ),
                    ],
                  ),
                ),
              if (_syncStatus case final status?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      status,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: TextField(
                onChanged: (value) {
                  _searchTimer?.cancel();
                  _searchTimer = Timer(
                    Duration(milliseconds: widget.firebase == null ? 0 : 250),
                    () {
                      if (mounted) setState(() => _query = value);
                    },
                  );
                },
                decoration: const InputDecoration(
                  labelText: 'Search notes',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            Expanded(
              child: notes.isEmpty
                  ? Center(
                      child: Text(
                        _query.trim().isEmpty
                            ? (_showShared
                                  ? 'No notes have been shared with you.'
                                  : 'Create your first note.')
                            : 'No matching notes.',
                      ),
                    )
                  : _buildNotes(notes),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotes(List<Note> notes) {
    const padding = EdgeInsets.fromLTRB(16, 0, 16, 88);
    if (_grid) {
      return GridView.builder(
        padding: padding,
        itemCount: notes.length,
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 370,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          mainAxisExtent: 160,
        ),
        itemBuilder: (_, index) => _buildCard(notes[index]),
      );
    }
    return ListView.builder(
      padding: padding,
      itemCount: notes.length,
      itemBuilder: (_, index) => _buildCard(notes[index]),
    );
  }

  Widget _buildCard(Note note) {
    final firebase = widget.firebase;
    final recipient = firebase == null
        ? null
        : note.members[firebase.uid] as Map?;
    final date = DateTime.tryParse(recipient?['at'] as String? ?? '');
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: _busy ? null : () => _edit(note),
        title: Text(
          note.locked ? 'Protected note' : note.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          [
            if (note.locked)
              'Enter the note password to open'
            else
              note.content,
            if (recipient != null)
              '${recipient['role'] == 'edit' ? 'Can edit' : 'Can view'} · ${recipient['by']} · ${date == null ? '' : MaterialLocalizations.of(context).formatShortDate(date.toLocal())}',
          ].join('\n'),
          maxLines: _grid ? 3 : 2,
          overflow: TextOverflow.ellipsis,
        ),
        leading: Wrap(
          spacing: 4,
          children: [
            if (note.pinnedAt != null)
              const Tooltip(
                message: 'Pinned',
                child: Icon(Icons.push_pin, size: 18),
              ),
            if (note.locked)
              const Tooltip(
                message: 'Password protected',
                child: Icon(Icons.lock_outline, size: 18),
              ),
            if (note.members.isNotEmpty)
              const Tooltip(
                message: 'Shared',
                child: Icon(Icons.people_outline, size: 18),
              ),
          ],
        ),
        trailing: firebase != null && !firebase.owns(note)
            ? null
            : PopupMenuButton<String>(
                enabled: !_busy,
                tooltip: 'Note actions',
                onSelected: (action) {
                  switch (action) {
                    case 'pin':
                      _perform(
                        (store) => firebase == null
                            ? store.save(note.togglePin(DateTime.now()))
                            : firebase.togglePin(note),
                      );
                    case 'labels':
                      _assignLabels(note);
                    case 'delete':
                      _delete(note);
                  }
                },
                itemBuilder: (_) => [
                  if (!note.locked)
                    PopupMenuItem(
                      value: 'pin',
                      child: Text(note.pinnedAt == null ? 'Pin' : 'Unpin'),
                    ),
                  if (firebase != null && !note.locked)
                    const PopupMenuItem(value: 'labels', child: Text('Labels')),
                  const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
      ),
    );
  }
}
