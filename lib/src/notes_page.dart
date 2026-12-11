import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';

import 'account.dart';
import 'app_theme.dart';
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

  void _askAi() => _actions.ai(
    context,
    unlocked: Map.of(_unlocked),
    openNote: _openReference,
  );

  void _openAccount() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => AccountPage(store: widget.firebase!, user: widget.user!),
    ),
  );

  void _selectNotes({required bool shared, String? label}) {
    setState(() {
      _showShared = shared;
      _labelId = label;
    });
  }

  Widget _newNoteButton() => FilledButton.icon(
    onPressed: _busy || _store == null ? null : () => _edit(),
    icon: const Icon(Icons.add, size: 20),
    label: const Text('New note'),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final desktop = constraints.maxWidth >= 990;
        return Scaffold(
          appBar: desktop
              ? null
              : AppBar(
                  titleSpacing: 16,
                  title: const PaperBrand(),
                  actions: [
                    if (widget.firebase != null) ...[
                      IconButton(
                        onPressed: _askAi,
                        tooltip: 'Ask your notes',
                        icon: const Icon(Icons.auto_awesome_outlined),
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'Account menu',
                        onSelected: (action) {
                          if (action == 'profile') {
                            _openAccount();
                          } else {
                            FirebaseAuth.instance.signOut();
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'profile',
                            child: Text('Profile and preferences'),
                          ),
                          PopupMenuItem(
                            value: 'sign-out',
                            child: Text('Sign out'),
                          ),
                        ],
                        icon: const Icon(Icons.account_circle_outlined),
                      ),
                    ],
                    const SizedBox(width: 8),
                  ],
                  bottom: PreferredSize(
                    preferredSize: const Size.fromHeight(1),
                    child: Divider(height: 1, color: colors.outlineVariant),
                  ),
                ),
          body: SafeArea(
            child: Row(
              children: [
                if (desktop) _sidebar(),
                Expanded(child: _buildBody(desktop: desktop)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sidebar() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      width: 242,
      decoration: BoxDecoration(
        border: Border(right: BorderSide(color: colors.outlineVariant)),
      ),
      child: Material(
        color: colors.surface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(22, 24, 18, 22),
              child: PaperBrand(),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _newNoteButton(),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  _navigationTile(
                    icon: Icons.folder_open_outlined,
                    label: 'My notes',
                    selected: !_showShared && _labelId == null,
                    onTap: () => _selectNotes(shared: false),
                  ),
                  if (widget.firebase != null) ...[
                    _navigationTile(
                      icon: Icons.people_outline,
                      label: 'Shared with me',
                      selected: _showShared,
                      onTap: () => _selectNotes(shared: true),
                    ),
                    _navigationTile(
                      icon: Icons.auto_awesome_outlined,
                      label: 'Ask your notes',
                      onTap: _askAi,
                    ),
                    const Divider(height: 26),
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Labels',
                              style: theme.textTheme.labelLarge,
                            ),
                          ),
                          IconButton(
                            tooltip: 'New label',
                            onPressed: _renameLabel,
                            icon: const Icon(Icons.add, size: 19),
                          ),
                        ],
                      ),
                    ),
                    for (final entry in _labels.entries)
                      _navigationTile(
                        icon: Icons.label_outline,
                        label: entry.value,
                        selected: !_showShared && _labelId == entry.key,
                        onTap: () => _selectNotes(
                          shared: false,
                          label: _labelId == entry.key ? null : entry.key,
                        ),
                        trailing: IconButton(
                          tooltip: 'Manage label',
                          icon: const Icon(Icons.more_horiz, size: 19),
                          onPressed: () => _manageLabel(entry.key),
                        ),
                      ),
                  ],
                ],
              ),
            ),
            if (widget.firebase != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                child: Column(
                  children: [
                    const Divider(),
                    _navigationTile(
                      icon: Icons.account_circle_outlined,
                      label: 'Profile and preferences',
                      onTap: _openAccount,
                    ),
                    _navigationTile(
                      icon: Icons.logout,
                      label: 'Sign out',
                      onTap: () => FirebaseAuth.instance.signOut(),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _navigationTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool selected = false,
    Widget? trailing,
  }) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      dense: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      minLeadingWidth: 20,
      horizontalTitleGap: 10,
      selected: selected,
      selectedTileColor: colors.primaryContainer,
      selectedColor: colors.onPrimaryContainer,
      leading: Icon(icon, size: 19),
      title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: trailing,
      onTap: onTap,
    );
  }

  Widget _buildBody({required bool desktop}) {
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
    final inset = desktop ? 36.0 : 18.0;
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1280),
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, desktop ? 30 : 20, inset, 18),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.firebase != null && !_verified) ...[
                      _verificationBanner(),
                      const SizedBox(height: 18),
                    ],
                    if (!desktop && widget.firebase != null) ...[
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('My notes'),
                            selected: !_showShared,
                            onSelected: (_) => _selectNotes(shared: false),
                          ),
                          ChoiceChip(
                            label: const Text('Shared with me'),
                            selected: _showShared,
                            onSelected: (_) => _selectNotes(shared: true),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _showShared
                                ? 'Shared with me'
                                : _labels[_labelId] ?? 'All notes',
                            style: desktop
                                ? theme.textTheme.headlineLarge
                                : theme.textTheme.headlineMedium,
                          ),
                        ),
                        if (!desktop) ...[
                          const SizedBox(width: 8),
                          _newNoteButton(),
                        ],
                      ],
                    ),
                    const SizedBox(height: 7),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 14,
                      runSpacing: 5,
                      children: [
                        Text(
                          '${notes.length} ${notes.length == 1 ? 'note' : 'notes'}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (_syncStatus case final status?)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              status,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    _searchBar(),
                    if (!desktop && !_showShared && widget.firebase != null)
                      _mobileLabels(),
                  ],
                ),
              ),
            ),
            if (notes.isEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 8, inset, 28),
                sliver: SliverToBoxAdapter(child: _emptyNotes()),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 0, inset, 28),
                sliver: _notesSliver(notes),
              ),
          ],
        ),
      ),
    );
  }

  Widget _verificationBanner() {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: colors.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 10, 6),
        child: Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(
              Icons.mark_email_unread_outlined,
              size: 19,
              color: colors.onTertiaryContainer,
            ),
            Text(
              'Verify your email to activate your account.',
              style: TextStyle(color: colors.onTertiaryContainer),
            ),
            TextButton(
              onPressed: _checking ? null : () => _verification(resend: true),
              child: const Text('Resend email'),
            ),
            TextButton(
              onPressed: _checking ? null : () => _verification(resend: false),
              child: const Text('Check status'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mobileLabels() => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final entry in _labels.entries)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: InputChip(
                label: Text(entry.value),
                selected: _labelId == entry.key,
                onSelected: (selected) => _selectNotes(
                  shared: false,
                  label: selected ? entry.key : null,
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
  );

  Widget _searchBar() {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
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
              prefixIcon: Icon(Icons.search, size: 21),
            ),
          ),
        ),
        const SizedBox(width: 10),
        IconButton(
          style: IconButton.styleFrom(
            minimumSize: const Size(48, 48),
            backgroundColor: colors.surface,
            foregroundColor: colors.onSurface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: colors.outlineVariant),
            ),
          ),
          onPressed: _busy
              ? null
              : () {
                  final next = !_grid;
                  setState(() => _grid = next);
                  _perform((store) => store.saveGridView(next));
                },
          tooltip: _grid ? 'Switch to list view' : 'Switch to grid view',
          icon: Icon(
            _grid ? Icons.view_list_outlined : Icons.grid_view_outlined,
          ),
        ),
      ],
    );
  }

  Widget _emptyNotes() {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 52),
        child: Column(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: theme.colorScheme.primaryContainer,
              foregroundColor: theme.colorScheme.onPrimaryContainer,
              child: Icon(
                _query.trim().isEmpty ? Icons.article_outlined : Icons.search,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              _query.trim().isNotEmpty
                  ? 'No matching notes.'
                  : _showShared
                  ? 'No notes have been shared with you.'
                  : _labelId != null
                  ? 'No notes with this label.'
                  : 'Create your first note.',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _notesSliver(List<Note> notes) {
    if (_grid) {
      return SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 400,
          mainAxisSpacing: 14,
          crossAxisSpacing: 14,
          mainAxisExtent: 206,
        ),
        delegate: SliverChildBuilderDelegate(
          (_, index) => _buildCard(notes[index]),
          childCount: notes.length,
        ),
      );
    }
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (_, index) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _buildCard(notes[index]),
        ),
        childCount: notes.length,
      ),
    );
  }

  Widget _buildCard(Note note) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final firebase = widget.firebase;
    final recipient = firebase == null
        ? null
        : note.members[firebase.uid] as Map?;
    final sharedAt = DateTime.tryParse(recipient?['at'] as String? ?? '');
    final formatter = MaterialLocalizations.of(context);
    final date = sharedAt ?? note.updatedAt;
    final subtitle = recipient == null
        ? formatter.formatShortDate(date.toLocal())
        : '${recipient['role'] == 'edit' ? 'Can edit' : 'Can view'} · ${recipient['by']} · ${formatter.formatShortDate(date.toLocal())}';
    final preview = Text(
      note.locked ? 'Enter the note password to open' : note.content,
      maxLines: _grid ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: colors.onSurfaceVariant,
      ),
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _busy ? null : () => _edit(note),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: _grid ? MainAxisSize.max : MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      note.locked ? Icons.lock_outline : Icons.article_outlined,
                      size: 18,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                  const Spacer(),
                  if (note.pinnedAt != null)
                    const _NoteIndicator(
                      icon: Icons.push_pin_outlined,
                      label: 'Pinned',
                    ),
                  if (note.locked)
                    const _NoteIndicator(
                      icon: Icons.lock_outline,
                      label: 'Password protected',
                    ),
                  if (note.members.isNotEmpty)
                    const _NoteIndicator(
                      icon: Icons.people_outline,
                      label: 'Shared',
                    ),
                  if (firebase == null || firebase.owns(note)) _noteMenu(note),
                ],
              ),
              const SizedBox(height: 7),
              Text(
                note.locked ? 'Protected note' : note.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              if (_grid) Expanded(child: preview) else preview,
              const SizedBox(height: 8),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _noteMenu(Note note) {
    final firebase = widget.firebase;
    return PopupMenuButton<String>(
      enabled: !_busy,
      tooltip: 'Note actions',
      icon: const Icon(Icons.more_horiz),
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
    );
  }
}

class _NoteIndicator extends StatelessWidget {
  const _NoteIndicator({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 6),
    child: Tooltip(message: label, child: Icon(icon, size: 17)),
  );
}
