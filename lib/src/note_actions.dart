import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_ai/firebase_ai.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'account.dart';
import 'note.dart';
import 'note_ai.dart';
import 'note_store.dart';

class NoteActions {
  const NoteActions(this.store);
  final FirebaseNoteStore store;

  Future<String?> prompt(
    BuildContext context,
    String title,
    String label, {
    bool secret = false,
    bool confirm = false,
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) => _InputDialog(
        title: title,
        label: label,
        secret: secret,
        confirm: confirm,
      ),
    );
  }

  Future<T?> run<T>(BuildContext context, Future<T> Function() action) async {
    try {
      return await action();
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessage(error))));
      }
      return null;
    }
  }

  Future<Note?> unlock(BuildContext context, Note note, String password) =>
      run(context, () async {
        final data = await store.call('readLocked', {
          'id': note.id,
          'password': password,
        });
        return note.withContent(
          data['title'] as String,
          data['content'] as String,
        );
      });

  Future<void> protection(
    BuildContext context,
    Note note,
    String? password,
  ) async {
    final action = note.locked
        ? await showDialog<String>(
            context: context,
            builder: (context) => SimpleDialog(
              title: const Text('Note protection'),
              children: [
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, 'change'),
                  child: const Text('Change password'),
                ),
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, 'remove'),
                  child: const Text('Remove protection'),
                ),
              ],
            ),
          )
        : 'enable';
    if (action == null || !context.mounted) return;
    String? replacement;
    if (action != 'remove') {
      replacement = await prompt(
        context,
        'Protect this note',
        'New note password',
        secret: true,
        confirm: true,
      );
      if (replacement == null || !context.mounted) return;
    } else {
      password = await prompt(
        context,
        'Remove protection',
        'Current note password',
        secret: true,
      );
      if (password == null || !context.mounted) return;
    }
    final result = await run(
      context,
      () => store.call('setProtection', {
        'id': note.id,
        'password': password,
        'newPassword': replacement,
      }),
    );
    if (result != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            action == 'remove'
                ? 'Protection removed.'
                : 'Note password updated.',
          ),
        ),
      );
    }
  }

  Future<void> share(BuildContext context, Note note, String? password) async {
    await showDialog<void>(
      context: context,
      builder: (_) =>
          _ShareDialog(store: store, note: note, password: password),
    );
  }

  Future<void> attachments(
    BuildContext context,
    Note note,
    String? password,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (_) =>
          _AttachmentsDialog(store: store, note: note, password: password),
    );
  }

  Future<void> ai(
    BuildContext context, {
    Note? note,
    ValueChanged<String>? openNote,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _AiDialog(store: store, note: note, openNote: openNote),
    );
  }
}

class _InputDialog extends StatefulWidget {
  const _InputDialog({
    required this.title,
    required this.label,
    required this.secret,
    required this.confirm,
  });
  final String title;
  final String label;
  final bool secret;
  final bool confirm;
  @override
  State<_InputDialog> createState() => _InputDialogState();
}

class _InputDialogState extends State<_InputDialog> {
  final _form = GlobalKey<FormState>();
  final _value = TextEditingController();
  final _confirmation = TextEditingController();
  @override
  void dispose() {
    _value.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) {
      Navigator.pop(context, widget.secret ? _value.text : _value.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _value,
            autofocus: true,
            obscureText: widget.secret,
            maxLength: widget.secret ? 128 : 80,
            decoration: InputDecoration(labelText: widget.label),
            onFieldSubmitted: (_) {
              if (!widget.confirm) _submit();
            },
            validator: (text) => text!.trim().isEmpty
                ? 'Enter a value'
                : widget.confirm && text.length < 8
                ? 'Use at least eight characters'
                : null,
          ),
          if (widget.confirm)
            TextFormField(
              controller: _confirmation,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Confirm password'),
              validator: (text) =>
                  text == _value.text ? null : 'The passwords differ',
              onFieldSubmitted: (_) => _submit(),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Continue')),
    ],
  );
}

class _ShareDialog extends StatefulWidget {
  const _ShareDialog({
    required this.store,
    required this.note,
    required this.password,
  });
  final FirebaseNoteStore store;
  final Note note;
  final String? password;
  @override
  State<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<_ShareDialog> {
  final _email = TextEditingController();
  late final _stream = widget.store.watchNote(widget.note.id);
  String _role = 'read';
  bool _busy = false;
  String? _error;
  String? _success;

  Future<void> _change(String email, String role) async {
    if (_busy) return;
    email = email.trim();
    if (role != 'remove' &&
        (email.length > 254 || !RegExp(r'^[^\s@]+@[^\s@]+$').hasMatch(email))) {
      setState(() {
        _success = null;
        _error = 'Enter the recipient’s email address.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _success = null;
    });
    try {
      await widget.store.call('shareNote', {
        'id': widget.note.id,
        'password': widget.password,
        'email': email,
        'role': role,
      });
      if (!mounted) return;
      _email.clear();
      setState(() {
        _success = role == 'remove'
            ? 'Access revoked.'
            : 'Access saved. The note appears in Shared with me for $email.';
      });
    } on FirebaseFunctionsException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = switch (error.code) {
          'internal' || 'unavailable' || 'deadline-exceeded' =>
            'Sharing is unavailable. Check your connection and try again.',
          _ => error.message ?? 'Could not share this note.',
        };
      });
    } catch (error) {
      if (mounted) setState(() => _error = errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Share note'),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Share with a Paper Notes account that has a verified email.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _email,
              enabled: !_busy,
              onSubmitted: (email) => _change(email, _role),
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Recipient email'),
            ),
            DropdownButton<String>(
              value: _role,
              items: const [
                DropdownMenuItem(value: 'read', child: Text('Can view')),
                DropdownMenuItem(value: 'edit', child: Text('Can edit')),
              ],
              onChanged: _busy ? null : (role) => setState(() => _role = role!),
            ),
            FilledButton(
              onPressed: _busy ? null : () => _change(_email.text, _role),
              child: const Text('Share'),
            ),
            if ((_error ?? _success) case final message?)
              Semantics(liveRegion: true, child: Text(message)),
            const SizedBox(height: 12),
            StreamBuilder<Note?>(
              stream: _stream,
              builder: (context, snapshot) {
                final members = snapshot.data?.members ?? widget.note.members;
                return Column(
                  children: [
                    for (final member in members.values.cast<Map>())
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(member['email'] as String),
                        subtitle: Text(
                          member['role'] == 'edit' ? 'Can edit' : 'Can view',
                        ),
                        trailing: PopupMenuButton<String>(
                          tooltip: 'Change permission',
                          enabled: !_busy,
                          onSelected: (role) =>
                              _change(member['email'] as String, role),
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'read',
                              child: Text('Can view'),
                            ),
                            PopupMenuItem(
                              value: 'edit',
                              child: Text('Can edit'),
                            ),
                            PopupMenuItem(
                              value: 'remove',
                              child: Text('Revoke access'),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  );
}

class _AttachmentsDialog extends StatefulWidget {
  const _AttachmentsDialog({
    required this.store,
    required this.note,
    required this.password,
  });
  final FirebaseNoteStore store;
  final Note note;
  final String? password;
  @override
  State<_AttachmentsDialog> createState() => _AttachmentsDialogState();
}

class _AttachmentsDialogState extends State<_AttachmentsDialog> {
  late Future<Map<String, dynamic>> _files = _request('listFiles');
  bool _busy = false;
  String? _error;

  Future<Map<String, dynamic>> _request(
    String action, [
    Map<String, dynamic> data = const {},
  ]) => widget.store.call(action, {
    'id': widget.note.id,
    'password': widget.password,
    ...data,
  });

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) setState(() => _files = _request('listFiles'));
    } catch (error) {
      if (mounted) setState(() => _error = errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick() => _run(() async {
    final selection = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      withData: true,
    );
    if (selection == null) return;
    for (final file in selection.files) {
      if (file.bytes == null || file.size == 0 || file.size > 512 * 1024) {
        throw Exception('Choose non-empty files up to 512 KB each.');
      }
      await _request('addFile', {
        'name': file.name,
        'bytes': base64Encode(file.bytes!),
      });
    }
  });

  Future<void> _download(Map file) => _run(() async {
    final result = await _request('readFile', {'fileId': file['id']});
    await FilePicker.platform.saveFile(
      fileName: file['name'] as String,
      bytes: Uint8List.fromList(base64Decode(result['bytes'] as String)),
    );
  });

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Attachments'),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.store.canEdit(widget.note))
              FilledButton.icon(
                onPressed: _busy ? null : _pick,
                icon: const Icon(Icons.attach_file),
                label: const Text('Add files'),
              ),
            if (_busy) const LinearProgressIndicator(),
            if (_error case final error?) Text(error),
            FutureBuilder(
              future: _files,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Text(errorMessage(snapshot.error!));
                }
                if (!snapshot.hasData) return const LinearProgressIndicator();
                final files = (snapshot.data!['files'] as List).cast<Map>();
                return Column(
                  children: [
                    if (files.isEmpty) const Text('No attachments'),
                    for (final file in files)
                      ListTile(
                        title: Text(file['name'] as String),
                        leading: IconButton(
                          tooltip: 'Download',
                          icon: const Icon(Icons.download),
                          onPressed: _busy ? null : () => _download(file),
                        ),
                        trailing: !widget.store.canEdit(widget.note)
                            ? null
                            : IconButton(
                                tooltip: 'Remove attachment',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: _busy
                                    ? null
                                    : () => _run(() async {
                                        await _request('deleteFile', {
                                          'fileId': file['id'],
                                        });
                                      }),
                              ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  );
}

class _AiDialog extends StatefulWidget {
  const _AiDialog({required this.store, this.note, this.openNote});
  final FirebaseNoteStore store;
  final Note? note;
  final ValueChanged<String>? openNote;
  @override
  State<_AiDialog> createState() => _AiDialogState();
}

class _AiDialogState extends State<_AiDialog> {
  final _query = TextEditingController();
  NoteAiResult? _result;
  AiScope _scope = AiScope.all;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final question = _query.text.trim();
    if (_busy || (widget.note == null && question.isEmpty)) return;
    setState(() {
      _busy = true;
      _result = null;
      _error = null;
    });
    try {
      final ai = NoteAi(widget.store);
      final note = widget.note;
      final result = note == null
          ? await ai.ask(question, _scope)
          : await ai.summarize(note.id);
      if (mounted) setState(() => _result = result);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = switch (error) {
          NoteAiException(:final message) => message,
          QuotaExceeded() =>
            'The free AI quota is currently exhausted. Try again later.',
          ServiceApiNotEnabled() || InvalidApiKey() => 'Enable Gemini Developer API in Firebase AI Logic for this project.',
          FirebaseAIException(:final message)
              when message.toLowerCase().contains('app check') =>
            'Firebase rejected App Check. Check the registered web app or '
                'the localhost debug token.',
          TimeoutException() => 'The request timed out. Try again.',
          FirebaseException(code: 'permission-denied') =>
            'You no longer have access to the selected notes.',
          _ => 'Could not get an answer. Try again.',
        };
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.note == null ? 'Ask your notes' : 'AI summary'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Selected text is sent to Gemini’s free tier and may be used '
              'to improve Google products. Protected notes are excluded.',
            ),
            if (widget.note == null) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<AiScope>(
                initialValue: _scope,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Search in'),
                items: [
                  for (final scope in AiScope.values)
                    DropdownMenuItem(value: scope, child: Text(scope.label)),
                ],
                onChanged: _busy
                    ? null
                    : (scope) {
                        if (scope != null) setState(() => _scope = scope);
                      },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _query,
                enabled: !_busy,
                maxLength: 500,
                decoration: const InputDecoration(
                  labelText: 'Question',
                  hintText: 'What deadlines are mentioned in my notes?',
                ),
                onSubmitted: (_) {
                  if (!_busy) _generate();
                },
              ),
            ],
            const SizedBox(height: 12),
            if (_busy)
              LinearProgressIndicator(
                semanticsLabel: widget.note == null
                    ? 'Looking through your notes'
                    : 'Summarizing your note',
              ),
            if (_error case final error?)
              Semantics(liveRegion: true, child: Text(error)),
            if (_result case final result?) ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest
                      .withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(
                  result.answer,
                  style: const TextStyle(height: 1.5),
                ),
              ),
              if (widget.note == null && result.sources.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Sources', style: Theme.of(context).textTheme.labelLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final source in result.sources)
                      ActionChip(
                        avatar: const Icon(
                          Icons.description_outlined,
                          size: 18,
                        ),
                        label: Text(source.title),
                        tooltip: 'Open note',
                        onPressed: widget.openNote == null
                            ? null
                            : () {
                                Navigator.pop(context);
                                widget.openNote!(source.id);
                              },
                      ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      FilledButton(
        onPressed: _busy ? null : _generate,
        child: Text(
          widget.note == null
              ? 'Ask'
              : _result == null
              ? 'Generate'
              : 'Regenerate',
        ),
      ),
    ],
  );
}
