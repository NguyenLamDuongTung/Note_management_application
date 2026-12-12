import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'note.dart';
import 'note_actions.dart';
import 'note_store.dart';

class NoteEditor extends StatefulWidget {
  const NoteEditor({
    super.key,
    required this.store,
    this.note,
    this.password,
    this.fontSize = 16,
  });

  final NoteStore store;
  final Note? note;
  final String? password;
  final double fontSize;

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late final _title = TextEditingController(text: widget.note?.title);
  late final _content = TextEditingController(text: widget.note?.content);
  late final _id = widget.note?.id ?? const Uuid().v4();
  late Note? _saved = widget.note;
  late final AppLifecycleListener _lifecycle;
  Timer? _debounce;
  Future<bool>? _write;
  bool _saveFailed = false;
  bool _closing = false;
  bool _unavailable = false;
  bool _conflict = false;
  Note? _remote;
  StreamSubscription<Note?>? _subscription;
  FirebaseNoteStore? get _firebase {
    final store = widget.store;
    return store is FirebaseNoteStore ? store : null;
  }

  bool get _readOnly =>
      _unavailable || (_saved != null && _firebase?.canEdit(_saved!) == false);

  void _watch() {
    final store = _firebase;
    if (store == null || _subscription != null) return;
    _subscription = store
        .watchNote(_id)
        .listen(
          (note) => unawaited(_receive(note)),
          onError: (Object error) {
            if (mounted) setState(() => _unavailable = true);
          },
        );
  }

  Future<void> _receive(Note? note) async {
    if (!mounted) return;
    if (note == null || note.locked != (_saved?.locked ?? false)) {
      setState(() => _unavailable = true);
      return;
    }
    if (note.locked) {
      if (note.updatedAt.isBefore(_saved!.updatedAt)) {
        setState(
          () => _saved = note!.withContent(_saved!.title, _saved!.content),
        );
        return;
      }
      if (_write != null || note.updatedAt == _saved!.updatedAt) return;
      try {
        final data = await _firebase!.call('readLocked', {
          'id': _id,
          'password': widget.password,
        });
        if (!mounted ||
            _write != null ||
            note.updatedAt.isBefore(_saved!.updatedAt)) {
          return;
        }
        note = note.withContent(
          data['title'] as String,
          data['content'] as String,
        );
      } catch (_) {
        if (mounted) setState(() => _unavailable = true);
        return;
      }
    }
    final incoming = note;
    if (incoming.title == _saved?.title &&
        incoming.content == _saved?.content) {
      setState(() => _saved = incoming);
      return;
    }
    if (_write != null) return;
    setState(() {
      if (_dirty) {
        _conflict = true;
        _remote = incoming;
        _debounce?.cancel();
      } else {
        _saved = incoming;
        _title.text = incoming.title;
        _content.text = incoming.content;
      }
    });
  }

  String get _draftTitle => _title.text.trim();
  String get _draftContent => _content.text;
  bool get _valid => _draftTitle.isNotEmpty && _draftContent.trim().isNotEmpty;
  bool get _dirty =>
      _draftTitle != (_saved?.title ?? '') ||
      _draftContent != (_saved?.content ?? '');

  @override
  void initState() {
    super.initState();
    if (widget.note != null) _watch();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.inactive ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused) {
          unawaited(_flush());
        }
      },
    );
  }

  void _scheduleSave(String _) {
    setState(() => _saveFailed = false);
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 450),
      () => unawaited(_flush()),
    );
  }

  Future<bool> _flush() async {
    _debounce?.cancel();
    final current = _write;
    if (current != null) return current;
    if (!_dirty || !_valid || _readOnly || _conflict) return !_dirty;

    final work = _persist();
    setState(() {
      _saveFailed = false;
      _write = work;
    });
    final succeeded = await work;
    _write = null;
    if (mounted) setState(() {});
    return succeeded;
  }

  Future<bool> _persist() async {
    try {
      while (mounted && _dirty && _valid) {
        final note = Note(
          id: _id,
          title: _draftTitle,
          content: _draftContent,
          updatedAt: DateTime.now(),
          pinnedAt: _saved?.pinnedAt,
          owner: _saved?.owner ?? '',
          locked: _saved?.locked ?? false,
          labelIds: _saved?.labelIds ?? const [],
          members: _saved?.members ?? const {},
        );
        final store = _firebase;
        if (note.locked && store != null) {
          final result = await store.call('editLocked', {
            'id': note.id,
            'password': widget.password,
            'title': note.title,
            'content': note.content,
          });
          _saved = Note.fromMap(note.id, {
            ...note.toMap(),
            'owner': note.owner,
            'locked': true,
            'members': note.members,
            'labelIds': note.labelIds,
            'updatedAt': result['updatedAt'],
          });
          continue;
        } else {
          await widget.store.save(note);
        }
        _saved = store != null && note.owner.isEmpty
            ? Note.fromMap(note.id, {...note.toMap(), 'owner': store.uid})
            : note;
        if (mounted) _watch();
      }
    } catch (_) {
      _saveFailed = true;
      return false;
    }
    return mounted && !_dirty;
  }

  Future<void> _close() async {
    if (_closing) return;
    setState(() => _closing = true);
    try {
      final saved = await _flush();
      if (!mounted) return;
      if (!saved && _dirty) {
        final discard = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Discard unsaved changes?'),
            content: Text(
              _valid
                  ? 'Your changes could not be saved on this device.'
                  : 'A note needs both a title and content.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep editing'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Discard'),
              ),
            ],
          ),
        );
        if (discard != true || !mounted) return;
      }
      Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _closing = false);
    }
  }

  String get _status {
    if (_unavailable) return 'Access changed. Reopen the note to continue.';
    if (_readOnly) return 'Read-only';
    if (_conflict) return 'Someone changed this note while you were editing.';
    if (_write != null) return 'Saving…';
    if (_dirty && !_valid) return 'Enter a title and content';
    if (_saveFailed) return 'Could not save on this device';
    if (_dirty) return 'Waiting to save…';
    if (_saved != null) {
      return _firebase == null
          ? 'Saved on this device'
          : (_saved!.locked ? 'Saved' : _firebase!.sync.message);
    }
    return 'Enter a title and content';
  }

  @override
  void dispose() {
    _debounce?.cancel();
    unawaited(_subscription?.cancel());
    _lifecycle.dispose();
    _title.dispose();
    _content.dispose();
    super.dispose();
  }

  Widget _statusPill(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status = _status;
    final lower = status.toLowerCase();
    final (icon, color) = _saveFailed || _unavailable || _conflict
        ? (Icons.error_outline, scheme.error)
        : _write != null ||
              lower.contains('waiting') ||
              lower.contains('pending')
        ? (Icons.sync, scheme.secondary)
        : lower.startsWith('saved') || lower.contains('synced')
        ? (Icons.cloud_done_outlined, scheme.primary)
        : lower.contains('cached')
        ? (Icons.cloud_off_outlined, scheme.tertiary)
        : (Icons.edit_outlined, scheme.onSurfaceVariant);
    return Semantics(
      liveRegion: true,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 320),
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    InputDecoration plain(String hint) => InputDecoration(
      hintText: hint,
      filled: false,
      counterText: '',
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      contentPadding: EdgeInsets.zero,
    );

    return PopScope<void>(
      canPop: !_dirty && _write == null && !_closing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_close());
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _close),
          title: Text(widget.note == null ? 'New note' : 'Edit note'),
          actions: [
            if (_unavailable)
              const SizedBox.shrink()
            else
              Flexible(
                child: StreamBuilder<String>(
                  stream: _firebase?.sync.changes.stream,
                  builder: (context, _) => _statusPill(context),
                ),
              ),
            const SizedBox(width: 8),
            if (_firebase case final store?)
              if (_saved case final note?)
                PopupMenuButton<String>(
                  tooltip: 'More note actions',
                  enabled: !_unavailable && !_conflict,
                  onSelected: (action) async {
                    if (!await _flush() || !context.mounted) return;
                    final actions = NoteActions(store);
                    switch (action) {
                      case 'share':
                        await actions.share(context, note, widget.password);
                      case 'lock':
                        await actions.protection(
                          context,
                          note,
                          widget.password,
                        );
                        if (context.mounted) await _close();
                      case 'files':
                        await actions.attachments(
                          context,
                          note,
                          widget.password,
                        );
                      case 'summary':
                        await actions.ai(
                          context,
                          note: note,
                          password: widget.password,
                        );
                    }
                  },
                  itemBuilder: (_) => [
                    if (store.owns(note)) ...[
                      const PopupMenuItem(
                        value: 'share',
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.person_add_alt_outlined),
                          title: Text('Share'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'lock',
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            note.locked ? Icons.lock_reset : Icons.lock_outline,
                          ),
                          title: Text(
                            note.locked
                                ? 'Manage password'
                                : 'Protect with password',
                          ),
                        ),
                      ),
                    ],
                    const PopupMenuItem(
                      value: 'files',
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.attach_file),
                        title: Text('Attachments'),
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'summary',
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.auto_awesome_outlined),
                        title: Text('AI summary'),
                      ),
                    ),
                  ],
                ),
            const SizedBox(width: 8),
          ],
        ),
        body: _unavailable
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.block, size: 48, color: scheme.error),
                      const SizedBox(height: 12),
                      const Text(
                        'Your access or the note protection changed. Close this editor.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              )
            : Column(
                children: [
                  if (_conflict)
                    Container(
                      width: double.infinity,
                      color: scheme.tertiaryContainer,
                      padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.merge_type,
                                color: scheme.onTertiaryContainer,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                'Someone else changed this note.',
                                style: TextStyle(
                                  color: scheme.onTertiaryContainer,
                                ),
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 4,
                            children: [
                              TextButton(
                                onPressed: () {
                                  final remote = _remote!;
                                  setState(() {
                                    _conflict = false;
                                    _saved = remote;
                                    _title.text = remote.title;
                                    _content.text = remote.content;
                                  });
                                },
                                child: const Text('Use synced version'),
                              ),
                              FilledButton.tonal(
                                onPressed: () {
                                  setState(() => _conflict = false);
                                  unawaited(_flush());
                                },
                                child: const Text('Keep my version'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  if (_readOnly)
                    Container(
                      width: double.infinity,
                      color: scheme.secondaryContainer,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.visibility_outlined,
                            size: 18,
                            color: scheme.onSecondaryContainer,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'View only. You cannot edit this note.',
                            style: TextStyle(
                              color: scheme.onSecondaryContainer,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (_saveFailed && _valid)
                    Container(
                      width: double.infinity,
                      color: scheme.errorContainer,
                      padding: const EdgeInsets.fromLTRB(20, 4, 12, 4),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline,
                            color: scheme.onErrorContainer,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'This change has not been saved yet.',
                              style: TextStyle(color: scheme.onErrorContainer),
                            ),
                          ),
                          TextButton(
                            onPressed: _closing ? null : _flush,
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(28, 24, 28, 48),
                          children: [
                            TextField(
                              controller: _title,
                              maxLength: 160,
                              onChanged: _scheduleSave,
                              readOnly: _closing || _readOnly,
                              textInputAction: TextInputAction.next,
                              autofocus: widget.note == null,
                              style: theme.textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                              ),
                              decoration: plain('Title'),
                            ),
                            const SizedBox(height: 12),
                            Divider(color: scheme.outlineVariant),
                            const SizedBox(height: 16),
                            TextField(
                              controller: _content,
                              maxLength: 50000,
                              style: TextStyle(
                                fontSize: widget.fontSize,
                                height: 1.6,
                              ),
                              onChanged: _scheduleSave,
                              readOnly: _closing || _readOnly,
                              minLines: 12,
                              maxLines: null,
                              keyboardType: TextInputType.multiline,
                              decoration: plain('Content'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
