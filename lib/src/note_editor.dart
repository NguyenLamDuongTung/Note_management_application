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

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      canPop: !_dirty && _write == null && !_closing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_close());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.note == null ? 'New note' : 'Edit note'),
          leading: BackButton(onPressed: _close),
          actions: [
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
                      const PopupMenuItem(value: 'share', child: Text('Share')),
                      PopupMenuItem(
                        value: 'lock',
                        child: Text(
                          note.locked
                              ? 'Manage password'
                              : 'Protect with password',
                        ),
                      ),
                    ],
                    const PopupMenuItem(
                      value: 'files',
                      child: Text('Attachments'),
                    ),
                    const PopupMenuItem(
                      value: 'summary',
                      child: Text('AI summary'),
                    ),
                  ],
                ),
          ],
        ),
        body: _unavailable
            ? const Center(
                child: Text('Your access changed. Close this editor.'),
              )
            : Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 870),
                  child: ListView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 28,
                    ),
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(22),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextField(
                                controller: _title,
                                maxLength: 160,
                                onChanged: _scheduleSave,
                                readOnly: _closing || _readOnly,
                                textInputAction: TextInputAction.next,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineMedium,
                                decoration: const InputDecoration(
                                  labelText: 'Title',
                                  hintText: 'Give your note a title',
                                  alignLabelWithHint: true,
                                  counterText: '',
                                  contentPadding: EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                ),
                              ),
                              const Divider(height: 26),
                              TextField(
                                controller: _content,
                                maxLength: 50000,
                                style: TextStyle(
                                  fontSize: widget.fontSize,
                                  height: 1.55,
                                ),
                                onChanged: _scheduleSave,
                                readOnly: _closing || _readOnly,
                                minLines: 10,
                                maxLines: null,
                                keyboardType: TextInputType.multiline,
                                decoration: const InputDecoration(
                                  labelText: 'Content',
                                  hintText: 'Start writing…',
                                  alignLabelWithHint: true,
                                  contentPadding: EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                ),
                              ),
                              const Divider(height: 24),
                              StreamBuilder<String>(
                                stream: _firebase?.sync.changes.stream,
                                builder: (context, _) {
                                  final theme = Theme.of(context);
                                  return Semantics(
                                    liveRegion: true,
                                    child: Row(
                                      children: [
                                        Icon(
                                          _saveFailed || _conflict
                                              ? Icons.error_outline
                                              : Icons.cloud_outlined,
                                          size: 18,
                                          color: theme
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            _status,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color: theme
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                              if (_conflict)
                                Wrap(
                                  spacing: 8,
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
                                    TextButton(
                                      onPressed: () {
                                        setState(() => _conflict = false);
                                        unawaited(_flush());
                                      },
                                      child: const Text('Keep my version'),
                                    ),
                                  ],
                                ),
                              if (_saveFailed && _valid)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton(
                                    onPressed: _closing ? null : _flush,
                                    child: const Text('Retry'),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
