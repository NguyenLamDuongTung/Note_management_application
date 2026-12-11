import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'note_store.dart';

String errorMessage(Object error) => error is FirebaseAuthException
    ? error.message ?? 'Authentication failed.'
    : error.toString().replaceFirst('Exception: ', '');

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});
  @override
  State<AuthPage> createState() => _AuthPageState();
}

enum _Mode { signIn, register, reset }

class _AuthPageState extends State<AuthPage> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  _Mode _mode = _Mode.signIn;
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    for (final controller in [_email, _name, _password, _confirm]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final auth = FirebaseAuth.instance;
    try {
      switch (_mode) {
        case _Mode.signIn:
          await auth.signInWithEmailAndPassword(
            email: _email.text.trim(),
            password: _password.text,
          );
        case _Mode.register:
          final credential = await auth.createUserWithEmailAndPassword(
            email: _email.text.trim(),
            password: _password.text,
          );
          await credential.user!.updateDisplayName(_name.text.trim());
          await credential.user!.sendEmailVerification();
        case _Mode.reset:
          await auth.sendPasswordResetEmail(email: _email.text.trim());
          if (mounted) {
            setState(
              () => _message = 'If the address is registered, a reset link will arrive by email.',
            );
          }
      }
    } catch (error) {
      if (mounted) setState(() => _message = errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _changeMode(_Mode mode) => setState(() {
    _mode = mode;
    _message = null;
    _password.clear();
    _confirm.clear();
  });

  @override
  Widget build(BuildContext context) {
    final title = switch (_mode) {
      _Mode.signIn => 'Sign in',
      _Mode.register => 'Create account',
      _Mode.reset => 'Send reset link',
    };
    final theme = Theme.of(context);
    final form = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 424),
        child: AutofillGroup(
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: PaperBrand(),
                ),
                const SizedBox(height: 34),
                Text(switch (_mode) {
                  _Mode.signIn => 'Welcome back',
                  _Mode.register => 'Create your account',
                  _Mode.reset => 'Reset your password',
                }, style: theme.textTheme.headlineLarge),
                const SizedBox(height: 8),
                Text(switch (_mode) {
                  _Mode.signIn => 'Sign in to open your notes.',
                  _Mode.register => 'Start your personal notes workspace.',
                  _Mode.reset => 'Enter your email to receive a reset link.',
                }, style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                const SizedBox(height: 24),
                if (_mode == _Mode.register) ...[
                  TextFormField(
                    controller: _name,
                    maxLength: 80,
                    autofillHints: const [AutofillHints.name],
                    decoration: const InputDecoration(
                      labelText: 'Display name',
                    ),
                    validator: (value) =>
                        value!.trim().isEmpty ? 'Enter your name' : null,
                  ),
                  const SizedBox(height: 10),
                ],
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  decoration: const InputDecoration(
                    labelText: 'Email',
                    prefixIcon: Icon(Icons.mail_outline),
                  ),
                  validator: (value) =>
                      RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                          .hasMatch(value!.trim())
                      ? null
                      : 'Enter a valid email',
                ),
                if (_mode != _Mode.reset) ...[
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _password,
                    obscureText: true,
                    autofillHints: [
                      _mode == _Mode.signIn
                          ? AutofillHints.password
                          : AutofillHints.newPassword,
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Password',
                      prefixIcon: Icon(Icons.lock_outline),
                    ),
                    onFieldSubmitted: (_) {
                      if (_mode == _Mode.signIn) _submit();
                    },
                    validator: (value) => value!.length >= 6
                        ? null
                        : 'Enter at least six characters',
                  ),
                ],
                if (_mode == _Mode.register) ...[
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _confirm,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Confirm password',
                    ),
                    onFieldSubmitted: (_) => _submit(),
                    validator: (value) =>
                        value == _password.text ? null : 'The passwords differ',
                  ),
                ],
                if (_message case final message?) ...[
                  const SizedBox(height: 12),
                  Semantics(liveRegion: true, child: Text(message)),
                ],
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: Text(_busy ? 'Please wait…' : title),
                ),
                if (_mode == _Mode.signIn) ...[
                  TextButton(
                    onPressed: _busy ? null : () => _changeMode(_Mode.register),
                    child: const Text('Create account'),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _changeMode(_Mode.reset),
                    child: const Text('Forgot password?'),
                  ),
                ] else
                  TextButton(
                    onPressed: _busy ? null : () => _changeMode(_Mode.signIn),
                    child: const Text('Back to sign in'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 960;
          return Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(wide ? 40 : 20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1070),
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    children: [
                      if (wide)
                        const Positioned.fill(
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: .5,
                            child: ColoredBox(color: Color(0xFF203E33)),
                          ),
                        ),
                      Row(
                        children: [
                          if (wide) const Expanded(child: _AuthIllustration()),
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: wide ? 48 : 24,
                                vertical: wide ? 46 : 30,
                              ),
                              child: form,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _AuthIllustration extends StatelessWidget {
  const _AuthIllustration();

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 510),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: SizedBox(
              width: 220,
              height: 205,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Transform.rotate(
                    angle: 0.20,
                    child: Container(
                      width: 139,
                      height: 170,
                      decoration: BoxDecoration(
                        color: const Color(0xFF97B5A3),
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                  Transform.translate(
                    offset: const Offset(-16, 1),
                    child: Transform.rotate(
                      angle: -0.13,
                      child: Container(
                        width: 146,
                        height: 174,
                        padding: const EdgeInsets.all(22),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFBF8EC),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.article_outlined,
                              color: Color(0xFF244D3E),
                              size: 29,
                            ),
                            const SizedBox(height: 17),
                            for (final width in [84.0, 65.0, 96.0, 48.0])
                              Container(
                                width: width,
                                height: 5,
                                margin: const EdgeInsets.only(bottom: 10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFC8D4C7),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Your notes in one place',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium
                ?.copyWith(color: const Color(0xFFFFFEFC)),
          ),
          const SizedBox(height: 8),
          const Text(
            'Write, organize, and share your notes.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFFC8D9CD)),
          ),
        ],
      ),
    );
  }
}

class AccountPage extends StatefulWidget {
  const AccountPage({super.key, required this.store, required this.user});
  final FirebaseNoteStore store;
  final User user;
  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  late final _name = TextEditingController(text: widget.user.displayName);
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    for (final controller in [_name, _current, _next, _confirm]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    if (_busy) return;
    setState(() => _busy = true);
    String message;
    try {
      await action();
      message = success;
    } catch (error) {
      message = errorMessage(error);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _avatar() async {
    final pick = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg'],
      withData: true,
    );
    if (pick == null) return;
    final bytes = pick.files.single.bytes!;
    final png =
        bytes.length >= 8 &&
        bytes[0] == 137 &&
        bytes[1] == 80 &&
        bytes[2] == 78 &&
        bytes[3] == 71;
    final jpeg =
        bytes.length >= 3 &&
        bytes[0] == 255 &&
        bytes[1] == 216 &&
        bytes[2] == 255;
    if (bytes.length > 128 * 1024 || (!png && !jpeg)) {
      throw Exception('Choose a valid PNG or JPEG up to 128 KB.');
    }
    await widget.store.savePreferences({'avatar': base64Encode(bytes)});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Profile and preferences')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: StreamBuilder(
          stream: widget.store.preferences.snapshots(),
          builder: (context, snapshot) {
            final prefs = snapshot.data?.data() ?? {};
            final avatar = prefs['avatar'] as String?;
            return ListView(
              padding: const EdgeInsets.all(24),
              children: [
                _settingsSection(context, 'Profile', [
                  Center(
                    child: CircleAvatar(
                      radius: 36,
                      foregroundImage: avatar == null || avatar.isEmpty
                          ? null
                          : MemoryImage(base64Decode(avatar)),
                      child: const Icon(Icons.person_outline, size: 34),
                    ),
                  ),
                  Center(
                    child: TextButton(
                      onPressed: _busy
                          ? null
                          : () => _run(_avatar, 'Avatar settings updated.'),
                      child: const Text('Choose avatar'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(widget.user.email ?? ''),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _name,
                    maxLength: 80,
                    decoration: const InputDecoration(
                      labelText: 'Display name',
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: _busy
                          ? null
                          : () => _run(() async {
                              if (_name.text.trim().isEmpty) {
                                throw Exception('Enter a display name.');
                              }
                              await widget.user.updateDisplayName(
                                _name.text.trim(),
                              );
                            }, 'Profile updated.'),
                      child: const Text('Update name'),
                    ),
                  ),
                ]),
                const SizedBox(height: 14),
                _settingsSection(context, 'Appearance', [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Dark theme'),
                    value: prefs['dark'] == true,
                    onChanged: (value) => _run(
                      () => widget.store.savePreferences({'dark': value}),
                      'Theme updated.',
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Note font size'),
                    trailing: DropdownButton<int>(
                      value: prefs['fontSize'] as int? ?? 16,
                      items: [14, 16, 18, 20]
                          .map(
                            (size) => DropdownMenuItem(
                              value: size,
                              child: Text('$size'),
                            ),
                          )
                          .toList(),
                      onChanged: (size) {
                        if (size != null) {
                          _run(
                            () => widget.store.savePreferences({
                              'fontSize': size,
                            }),
                            'Font size updated.',
                          );
                        }
                      },
                    ),
                  ),
                ]),
                const SizedBox(height: 14),
                _settingsSection(context, 'Change password', [
                  for (final (controller, label) in [
                    (_current, 'Current password'),
                    (_next, 'New password'),
                    (_confirm, 'Confirm new password'),
                  ]) ...[
                    TextField(
                      controller: controller,
                      obscureText: true,
                      decoration: InputDecoration(labelText: label),
                    ),
                    const SizedBox(height: 10),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                            if (_next.text.length < 6 ||
                                _next.text != _confirm.text) {
                              throw Exception(
                                'Enter the same new password twice with at least six characters.',
                              );
                            }
                            await widget.user.reauthenticateWithCredential(
                              EmailAuthProvider.credential(
                                email: widget.user.email!,
                                password: _current.text,
                              ),
                            );
                            await widget.user.updatePassword(_next.text);
                            if (context.mounted) {
                              Navigator.of(context)
                                  .popUntil((route) => route.isFirst);
                            }
                            await FirebaseAuth.instance.signOut();
                          }, 'Password changed. Sign in again.'),
                    child: const Text('Change password'),
                  ),
                ]),
                const SizedBox(height: 14),
              ],
            );
          },
        ),
      ),
    ),
  );

  Widget _settingsSection(
    BuildContext context,
    String title,
    List<Widget> children,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 14),
            ...children,
          ],
        ),
      ),
    );
  }
}
