import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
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
  bool _sharedReady = false;
  String? _sharedError;
  AppLifecycleListener? _emailLifecycle;
  bool _verified = false;
  bool _checking = false;
  String? _labelId;
  Map<String, String> _labels = {};
  final _unlocked = <String, String>{};
  final _subscriptions = <StreamSubscription<dynamic>>[];
  String? _syncStatus;
  Timer? _searchTimer;
  final _searchFocus = FocusNode();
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
    _emailLifecycle?.dispose();
    _searchTimer?.cancel();
    _searchFocus.dispose();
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
    _subscriptions.add(
      store.watchShared().listen(
        (notes) {
          if (!mounted) return;
          setState(() {
            _shared = notes ?? [];
            _sharedReady = notes != null;
            _sharedError = null;
          });
        },
        onError: (Object error) {
          if (!mounted) return;
          setState(() {
            _shared = [];
            _sharedReady = false;
            _sharedError = 'Could not load shared notes. Reload and try again.';
          });
        },
      ),
    );
    _emailLifecycle = AppLifecycleListener(
      onResume: () {
        if (!_verified && widget.user != null) {
          unawaited(_verification(resend: false, silent: true));
        }
      },
    );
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

  Future<void> _verification({
    required bool resend,
    bool silent = false,
  }) async {
    final user = widget.user;
    if (_checking || user == null) return;
    setState(() => _checking = true);
    try {
      await user.reload();
      final current = FirebaseAuth.instance.currentUser;
      if (!mounted || current == null || current.uid != user.uid) return;
      final verified = current.emailVerified;
      if (verified) await current.getIdToken(true);
      if (resend && !verified) await current.sendEmailVerification();
      if (!mounted) return;
      setState(() => _verified = verified);
      if (!silent) {
        final message = verified
            ? 'Your email is verified.'
            : resend
            ? 'Verification email sent. Check your inbox or spam folder.'
            : 'Email is still unverified. Open the link in your inbox, then check again.';
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (error) {
      if (mounted && !silent) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessage(error))));
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _shareNote(Note note) async {
    final password = note.locked
        ? await _actions.prompt(
            context,
            'Share a protected note',
            'Note password',
            secret: true,
          )
        : null;
    if (!mounted || (note.locked && password == null)) return;
    await _actions.share(context, note, password);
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
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('This source note is no longer available.')),
    );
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

  // ---------------------------------------------------------------- layout

  static const _wideBreakpoint = 1000.0;

  void _newNoteShortcut() {
    if (_store != null && !_loadFailed && !_busy) unawaited(_edit());
  }

  void _openAccount() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => AccountPage(store: widget.firebase!, user: widget.user!),
    ),
  );

  void _askAi() => _actions.ai(
    context,
    unlocked: Map.of(_unlocked),
    openNote: _openReference,
  );

  void _toggleView() {
    final next = !_grid;
    setState(() => _grid = next);
    _perform((store) => store.saveGridView(next));
  }

  Widget _viewToggle(bool ready) => IconButton(
    onPressed: !ready || _busy ? null : _toggleView,
    tooltip: _grid ? 'Switch to list view' : 'Switch to grid view',
    icon: Icon(_grid ? Icons.view_agenda_outlined : Icons.grid_view_rounded),
  );

  @override
  Widget build(BuildContext context) {
    final ready = _store != null && !_loadFailed;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, control: true):
            _newNoteShortcut,
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true):
            _newNoteShortcut,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            _searchFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () =>
            _searchFocus.requestFocus(),
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= _wideBreakpoint;
            final firebase = widget.firebase;
            return Scaffold(
              appBar: wide
                  ? null
                  : AppBar(
                      title: const _Brand(),
                      actions: [
                        if (firebase != null) ...[
                          IconButton(
                            onPressed: _askAi,
                            tooltip: 'Ask your notes',
                            icon: const Icon(Icons.auto_awesome_outlined),
                          ),
                          IconButton(
                            onPressed: _openAccount,
                            tooltip: 'Profile and preferences',
                            icon: const Icon(Icons.account_circle_outlined),
                          ),
                          IconButton(
                            onPressed: () => FirebaseAuth.instance.signOut(),
                            tooltip: 'Sign out',
                            icon: const Icon(Icons.logout),
                          ),
                        ],
                        if (ready) _viewToggle(ready),
                        const SizedBox(width: 4),
                      ],
                    ),
              floatingActionButton: ready && !wide
                  ? FloatingActionButton.extended(
                      onPressed: _busy ? null : () => _edit(),
                      icon: const Icon(Icons.add),
                      label: const Text('New note'),
                    )
                  : null,
              bottomNavigationBar: !wide && firebase != null
                  ? NavigationBar(
                      selectedIndex: _showShared ? 1 : 0,
                      onDestinationSelected: (index) =>
                          setState(() => _showShared = index == 1),
                      destinations: const [
                        NavigationDestination(
                          icon: Icon(Icons.sticky_note_2_outlined),
                          selectedIcon: Icon(Icons.sticky_note_2),
                          label: 'My notes',
                        ),
                        NavigationDestination(
                          icon: Icon(Icons.people_alt_outlined),
                          selectedIcon: Icon(Icons.people_alt),
                          label: 'Shared with me',
                        ),
                      ],
                    )
                  : null,
              body: wide
                  ? Row(
                      children: [
                        _buildSidebar(ready),
                        const VerticalDivider(width: 1),
                        Expanded(child: _buildBody(wide: true)),
                      ],
                    )
                  : _buildBody(wide: false),
            );
          },
        ),
      ),
    );
  }

  Widget _buildSidebar(bool ready) {
    final scheme = Theme.of(context).colorScheme;
    final firebase = widget.firebase;
    Widget section(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 20, 4, 6),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          letterSpacing: 1.1,
          fontWeight: FontWeight.w700,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
    return SizedBox(
      width: 272,
      child: Material(
        color: scheme.surfaceContainerLow,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(8, 4, 8, 20),
                  child: _Brand(),
                ),
                FilledButton.icon(
                  onPressed: ready && !_busy ? () => _edit() : null,
                  icon: const Icon(Icons.add),
                  label: const Text('New note'),
                ),
                const SizedBox(height: 16),
                _SideTile(
                  icon: Icons.sticky_note_2_outlined,
                  label: firebase == null ? 'Notes' : 'My notes',
                  count: _notes.length,
                  selected: !_showShared && _labelId == null,
                  onTap: () => setState(() {
                    _showShared = false;
                    _labelId = null;
                  }),
                ),
                if (firebase != null)
                  _SideTile(
                    icon: Icons.people_alt_outlined,
                    label: 'Shared with me',
                    count: _shared.length,
                    selected: _showShared,
                    onTap: () => setState(() => _showShared = true),
                  ),
                if (firebase != null) ...[
                  Row(
                    children: [
                      Expanded(child: section('LABELS')),
                      IconButton(
                        onPressed: _renameLabel,
                        tooltip: 'New label',
                        iconSize: 18,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                  Expanded(
                    child: _labels.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              'No labels yet',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          )
                        : ListView(
                            children: [
                              for (final entry in _labels.entries)
                                _SideTile(
                                  icon: Icons.label_outline,
                                  label: entry.value,
                                  count: _notes
                                      .where(
                                        (n) => n.labelIds.contains(entry.key),
                                      )
                                      .length,
                                  selected:
                                      !_showShared && _labelId == entry.key,
                                  onTap: () => setState(() {
                                    _showShared = false;
                                    _labelId = _labelId == entry.key
                                        ? null
                                        : entry.key;
                                  }),
                                  onMore: () => _manageLabel(entry.key),
                                ),
                            ],
                          ),
                  ),
                  const Divider(height: 24),
                  _SideTile(
                    icon: Icons.auto_awesome_outlined,
                    label: 'Ask your notes',
                    onTap: _askAi,
                  ),
                  _SideTile(
                    icon: Icons.account_circle_outlined,
                    label: 'Profile and preferences',
                    onTap: _openAccount,
                  ),
                  _SideTile(
                    icon: Icons.logout,
                    label: 'Sign out',
                    onTap: () => FirebaseAuth.instance.signOut(),
                  ),
                ] else
                  const Spacer(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _syncChip() {
    final status = _syncStatus;
    if (status == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final lower = status.toLowerCase();
    final (icon, color) = lower.contains('all changes synced')
        ? (Icons.cloud_done_outlined, scheme.primary)
        : lower.contains('cached')
        ? (Icons.cloud_off_outlined, scheme.tertiary)
        : lower.contains('pending') || lower.contains('connecting')
        ? (Icons.cloud_sync_outlined, scheme.secondary)
        : (Icons.error_outline, scheme.error);
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                status,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _verifyBanner() {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(
            Icons.mark_email_unread_outlined,
            color: scheme.onErrorContainer,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Verify your email to share notes.',
                  style: TextStyle(
                    color: scheme.onErrorContainer,
                    fontWeight: FontWeight.w500,
                  ),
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
        ],
      ),
    );
  }

  Widget _buildBody({required bool wide}) {
    final theme = Theme.of(context);
    if (_loadFailed) {
      return _EmptyState(
        icon: Icons.cloud_off_outlined,
        title: 'Could not open local notes.',
        action: FilledButton.tonal(
          onPressed: () {
            setState(() => _loadFailed = false);
            _load();
          },
          child: const Text('Retry'),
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
    final firebase = widget.firebase;
    final heading = _showShared
        ? 'Shared with me'
        : _labelId != null
        ? _labels[_labelId] ?? 'Label'
        : (firebase == null ? 'Notes' : 'My notes');

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1280),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 16, 8),
                child: Row(
                  children: [
                    if (_labelId != null && !_showShared)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Icon(
                          Icons.label_outline,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    Flexible(
                      child: Text(
                        heading,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '${notes.length}',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    if (firebase != null) Flexible(child: _syncChip()),
                    const SizedBox(width: 8),
                    _viewToggle(true),
                  ],
                ),
              ),
            if (firebase != null && !_verified) _verifyBanner(),
            Padding(
              padding: EdgeInsets.fromLTRB(
                wide ? 24 : 16,
                8,
                wide ? 24 : 16,
                8,
              ),
              child: TextField(
                focusNode: _searchFocus,
                onChanged: (value) {
                  _searchTimer?.cancel();
                  _searchTimer = Timer(
                    Duration(milliseconds: widget.firebase == null ? 0 : 250),
                    () {
                      if (mounted) setState(() => _query = value);
                    },
                  );
                },
                decoration: InputDecoration(
                  hintText: 'Search notes',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: wide
                      ? Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Center(
                            widthFactor: 1,
                            child: Text(
                              'Ctrl + F',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        )
                      : null,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: BorderSide(
                      color: theme.colorScheme.primary,
                      width: 1.6,
                    ),
                  ),
                ),
              ),
            ),
            if (!wide && firebase != null)
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  children: [
                    _syncChip(),
                    const SizedBox(width: 8),
                    if (!_showShared) ...[
                      for (final entry in _labels.entries)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: InputChip(
                            label: Text(entry.value),
                            selected: _labelId == entry.key,
                            onSelected: (selected) => setState(
                              () => _labelId = selected ? entry.key : null,
                            ),
                            deleteIcon: const Icon(Icons.more_horiz, size: 18),
                            deleteButtonTooltipMessage: 'Manage label',
                            onDeleted: () => _manageLabel(entry.key),
                          ),
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.add, size: 18),
                        label: const Text('Label'),
                        onPressed: _renameLabel,
                      ),
                    ],
                  ],
                ),
              ),
            const SizedBox(height: 4),
            Expanded(
              child: _showShared && !_sharedReady
                  ? _EmptyState(
                      icon: Icons.cloud_off_outlined,
                      title: _sharedError ?? 'Connecting to load shared notes…',
                    )
                  : notes.isEmpty
                  ? _query.trim().isNotEmpty
                        ? const _EmptyState(
                            icon: Icons.search_off,
                            title: 'No matching notes.',
                            message: 'Try a different keyword.',
                          )
                        : _showShared
                        ? const _EmptyState(
                            icon: Icons.people_alt_outlined,
                            title: 'No notes have been shared with you.',
                            message: 'Notes other people share with your email appear here.',
                          )
                        : _labelId != null
                        ? const _EmptyState(
                            icon: Icons.label_outline,
                            title: 'No notes with this label.',
                          )
                        : _EmptyState(
                            icon: Icons.edit_note,
                            title: 'Create your first note.',
                            message: 'Notes save automatically while you type.',
                            action: FilledButton.tonalIcon(
                              onPressed: _busy ? null : () => _edit(),
                              icon: const Icon(Icons.add),
                              label: const Text('Start writing'),
                            ),
                          )
                  : _buildNotes(notes, wide: wide),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotes(List<Note> notes, {required bool wide}) {
    final padding = EdgeInsets.fromLTRB(wide ? 24 : 16, 8, wide ? 24 : 16, 96);
    if (_grid) {
      return GridView.builder(
        padding: padding,
        itemCount: notes.length,
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 320,
          mainAxisSpacing: 14,
          crossAxisSpacing: 14,
          mainAxisExtent: 200,
        ),
        itemBuilder: (_, index) => _buildCard(notes[index]),
      );
    }
    return ListView.separated(
      padding: padding,
      itemCount: notes.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, index) => _buildCard(notes[index]),
    );
  }

  Widget _buildCard(Note note) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final firebase = widget.firebase;
    final recipient = firebase == null
        ? null
        : note.members[firebase.uid] as Map?;
    final sharedDate = DateTime.tryParse(recipient?['at'] as String? ?? '');
    final localizations = MaterialLocalizations.of(context);
    final labelNames = [for (final id in note.labelIds) ?_labels[id]];

    Widget statusIcon(IconData icon, String message, {Color? color}) => Tooltip(
      message: message,
      child: Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Icon(
          icon,
          size: 18,
          color: color ?? scheme.onSurfaceVariant,
          semanticLabel: message,
        ),
      ),
    );

    final preview = note.locked
        ? Row(
            children: [
              Icon(
                Icons.lock_outline,
                size: 16,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Enter the note password to open',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            ],
          )
        : Text(
            note.content,
            maxLines: _grid ? 5 : 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.4,
            ),
          );

    final menu = firebase != null && !firebase.owns(note)
        ? null
        : PopupMenuButton<String>(
            enabled: !_busy,
            tooltip: 'Note actions',
            iconSize: 20,
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.more_vert),
            onSelected: (action) {
              switch (action) {
                case 'pin':
                  _perform(
                    (store) => firebase == null
                        ? store.save(note.togglePin(DateTime.now()))
                        : firebase.togglePin(note),
                  );
                case 'share':
                  _shareNote(note);
                case 'labels':
                  _assignLabels(note);
                case 'delete':
                  _delete(note);
              }
            },
            itemBuilder: (_) => [
              if (firebase != null)
                const PopupMenuItem(
                  value: 'share',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.person_add_alt_outlined),
                    title: Text('Share by email'),
                  ),
                ),
              if (!note.locked)
                PopupMenuItem(
                  value: 'pin',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      note.pinnedAt == null
                          ? Icons.push_pin_outlined
                          : Icons.push_pin,
                    ),
                    title: Text(note.pinnedAt == null ? 'Pin' : 'Unpin'),
                  ),
                ),
              if (firebase != null && !note.locked)
                const PopupMenuItem(
                  value: 'labels',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.label_outline),
                    title: Text('Labels'),
                  ),
                ),
              PopupMenuItem(
                value: 'delete',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.delete_outline, color: scheme.error),
                  title: Text('Delete', style: TextStyle(color: scheme.error)),
                ),
              ),
            ],
          );

    final footer = Row(
      children: [
        Expanded(
          child: recipient != null
              ? Text(
                  '${recipient['role'] == 'edit' ? 'Can edit' : 'Can view'} · ${recipient['by']}'
                  '${sharedDate == null ? '' : ' · ${localizations.formatShortDate(sharedDate.toLocal())}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                )
              : Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  clipBehavior: Clip.hardEdge,
                  children: [
                    for (final name in labelNames.take(2))
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          name,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSecondaryContainer,
                          ),
                        ),
                      ),
                    if (labelNames.length > 2)
                      Text(
                        '+${labelNames.length - 2}',
                        style: theme.textTheme.labelSmall,
                      ),
                  ],
                ),
        ),
        if (recipient == null)
          Text(
            localizations.formatShortDate(note.updatedAt.toLocal()),
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
      ],
    );

    return Card(
      clipBehavior: Clip.antiAlias,
      color: note.pinnedAt != null
          ? scheme.primaryContainer.withValues(alpha: 0.35)
          : null,
      child: InkWell(
        onTap: _busy ? null : () => _edit(note),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      note.locked ? 'Protected note' : note.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (note.pinnedAt != null)
                    statusIcon(Icons.push_pin, 'Pinned', color: scheme.primary),
                  if (note.locked)
                    statusIcon(Icons.lock_outline, 'Password protected'),
                  if (note.members.isNotEmpty)
                    statusIcon(Icons.people_alt_outlined, 'Shared'),
                  if (menu != null) menu else const SizedBox(width: 12),
                ],
              ),
              const SizedBox(height: 6),
              if (!_grid)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: preview,
                ),
              if (_grid)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: preview,
                  ),
                ),
              const SizedBox(height: 10),
              Padding(padding: const EdgeInsets.only(right: 12), child: footer),
            ],
          ),
        ),
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            Icons.description_outlined,
            size: 20,
            color: scheme.onPrimary,
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            appName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
          ),
        ),
      ],
    );
  }
}

class _SideTile extends StatelessWidget {
  const _SideTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.count,
    this.selected = false,
    this.onMore,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int? count;
  final bool selected;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: ListTile(
        dense: true,
        selected: selected,
        selectedColor: scheme.onSecondaryContainer,
        selectedTileColor: scheme.secondaryContainer,
        contentPadding: const EdgeInsets.only(left: 12, right: 4),
        leading: Icon(icon, size: 20),
        title: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w500),
        ),
        onTap: onTap,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (count != null)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  '$count',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            if (onMore != null)
              IconButton(
                onPressed: onMore,
                tooltip: 'Manage label',
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.more_horiz),
              ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer.withValues(
                  alpha: 0.6,
                ),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 40, color: theme.colorScheme.primary),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}
