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
  bool _obscure = true;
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
    final theme = Theme.of(context);
    final title = switch (_mode) {
      _Mode.signIn => 'Sign in',
      _Mode.register => 'Create account',
      _Mode.reset => 'Send reset link',
    };
    final heading = switch (_mode) {
      _Mode.signIn => 'Welcome back',
      _Mode.register => 'Create your account',
      _Mode.reset => 'Reset your password',
    };
    final subtitle = switch (_mode) {
      _Mode.signIn => 'Sign in to continue to your notes.',
      _Mode.register => 'It only takes a minute to get started.',
      _Mode.reset => 'We will email you a link to choose a new password.',
    };
    final passwordToggle = IconButton(
      tooltip: _obscure ? 'Show password' : 'Hide password',
      onPressed: () => setState(() => _obscure = !_obscure),
      icon: Icon(
        _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
      ),
    );

    final form = AutofillGroup(
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              heading,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 28),
            if (_mode == _Mode.register) ...[
              TextFormField(
                controller: _name,
                maxLength: 80,
                autofillHints: const [AutofillHints.name],
                decoration: const InputDecoration(
                  labelText: 'Display name',
                  prefixIcon: Icon(Icons.person_outline),
                  counterText: '',
                ),
                validator: (value) =>
                    value!.trim().isEmpty ? 'Enter your name' : null,
              ),
              const SizedBox(height: 14),
            ],
            TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(
                labelText: 'Email',
                prefixIcon: Icon(Icons.mail_outline),
              ),
              onFieldSubmitted: (_) {
                if (_mode == _Mode.reset) _submit();
              },
              validator: (value) =>
                  RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value!.trim())
                  ? null
                  : 'Enter a valid email',
            ),
            if (_mode != _Mode.reset) ...[
              const SizedBox(height: 14),
              TextFormField(
                controller: _password,
                obscureText: _obscure,
                autofillHints: [
                  _mode == _Mode.signIn
                      ? AutofillHints.password
                      : AutofillHints.newPassword,
                ],
                decoration: InputDecoration(
                  labelText: 'Password',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: passwordToggle,
                ),
                onFieldSubmitted: (_) {
                  if (_mode == _Mode.signIn) _submit();
                },
                validator: (value) =>
                    value!.length >= 6 ? null : 'Enter at least six characters',
              ),
            ],
            if (_mode == _Mode.register) ...[
              const SizedBox(height: 14),
              TextFormField(
                controller: _confirm,
                obscureText: _obscure,
                decoration: const InputDecoration(
                  labelText: 'Confirm password',
                  prefixIcon: Icon(Icons.lock_outline),
                ),
                onFieldSubmitted: (_) => _submit(),
                validator: (value) =>
                    value == _password.text ? null : 'The passwords differ',
              ),
            ],
            if (_mode == _Mode.signIn)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _busy ? null : () => _changeMode(_Mode.reset),
                  child: const Text('Forgot password?'),
                ),
              )
            else
              const SizedBox(height: 16),
            if (_message case final message?) ...[
              Semantics(
                liveRegion: true,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 20,
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          message,
                          style: TextStyle(
                            color: theme.colorScheme.onSecondaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(title),
            ),
            const SizedBox(height: 20),
            if (_mode == _Mode.signIn)
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    "Don't have an account?",
                    style: theme.textTheme.bodyMedium,
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _changeMode(_Mode.register),
                    child: const Text('Create account'),
                  ),
                ],
              )
            else
              Center(
                child: TextButton.icon(
                  onPressed: _busy ? null : () => _changeMode(_Mode.signIn),
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: const Text('Back to sign in'),
                ),
              ),
          ],
        ),
      ),
    );

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          final formPane = Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!wide) ...[
                      const _AuthLogo(),
                      const SizedBox(height: 32),
                    ],
                    form,
                  ],
                ),
              ),
            ),
          );
          if (!wide) return SafeArea(child: formPane);
          return Row(
            children: [
              const Expanded(flex: 5, child: _BrandPanel()),
              Expanded(flex: 6, child: formPane),
            ],
          );
        },
      ),
    );
  }
}

class _AuthLogo extends StatelessWidget {
  const _AuthLogo({this.onDark = false});
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: onDark
                ? Colors.white.withValues(alpha: 0.18)
                : scheme.primary,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            Icons.description_outlined,
            color: onDark ? Colors.white : scheme.onPrimary,
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            appName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: onDark ? Colors.white : null,
            ),
          ),
        ),
      ],
    );
  }
}

class _BrandPanel extends StatelessWidget {
  const _BrandPanel();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    Widget feature(IconData icon, String label) => Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              label,
              style: text.bodyLarge?.copyWith(color: Colors.white),
            ),
          ),
        ],
      ),
    );
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.primary,
            Color.lerp(scheme.primary, Colors.black, 0.35)!,
          ],
        ),
      ),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(56),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const _AuthLogo(onDark: true),
              const SizedBox(height: 56),
              Text(
                'Your notes,\neverywhere you work.',
                style: text.displaySmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Write, organize and share notes in real time, with AI that answers from what you wrote.',
                style: text.titleMedium?.copyWith(
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ),
              const SizedBox(height: 36),
              feature(Icons.bolt_outlined, 'Auto-save while you type'),
              feature(
                Icons.people_alt_outlined,
                'Share with view or edit access',
              ),
              feature(
                Icons.lock_outline,
                'Protect private notes with a password',
              ),
              feature(
                Icons.auto_awesome_outlined,
                'Summaries and answers from your notes',
              ),
            ],
          ),
        ),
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

  Widget _section(
    BuildContext context, {
    required IconData icon,
    required String title,
    String? subtitle,
    required List<Widget> children,
  }) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 16),
            ...children,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final user = widget.user;
    return Scaffold(
      appBar: AppBar(title: const Text('Profile and preferences')),
      body: StreamBuilder(
        stream: widget.store.preferences.snapshots(),
        builder: (context, snapshot) {
          final prefs = snapshot.data?.data() ?? {};
          final avatar = prefs['avatar'] as String?;
          final fontSize = prefs['fontSize'] as int? ?? 16;
          final name = user.displayName?.trim() ?? '';
          final initials = (name.isNotEmpty ? name : (user.email ?? '?'))
              .trim()
              .split(RegExp(r'\s+'))
              .where((part) => part.isNotEmpty)
              .take(2)
              .map((part) => part[0].toUpperCase())
              .join();
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Row(
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              CircleAvatar(
                                radius: 40,
                                backgroundColor:
                                    theme.colorScheme.primaryContainer,
                                foregroundImage:
                                    avatar == null || avatar.isEmpty
                                    ? null
                                    : MemoryImage(base64Decode(avatar)),
                                child: Text(
                                  initials,
                                  style: theme.textTheme.headlineSmall
                                      ?.copyWith(
                                        color: theme
                                            .colorScheme
                                            .onPrimaryContainer,
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                              ),
                              Positioned(
                                right: -6,
                                bottom: -6,
                                child: IconButton.filled(
                                  tooltip: 'Choose avatar',
                                  iconSize: 18,
                                  onPressed: _busy
                                      ? null
                                      : () => _run(
                                          _avatar,
                                          'Avatar settings updated.',
                                        ),
                                  icon: const Icon(Icons.photo_camera_outlined),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(width: 24),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name.isEmpty ? 'No display name' : name,
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  user.email ?? '',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Chip(
                                  visualDensity: VisualDensity.compact,
                                  avatar: Icon(
                                    user.emailVerified
                                        ? Icons.verified_outlined
                                        : Icons.error_outline,
                                    size: 16,
                                  ),
                                  label: Text(
                                    user.emailVerified
                                        ? 'Email verified'
                                        : 'Email not verified',
                                  ),
                                ),
                                Text(
                                  'PNG or JPEG, up to 128 KB',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _section(
                    context,
                    icon: Icons.badge_outlined,
                    title: 'Profile',
                    children: [
                      TextField(
                        controller: _name,
                        maxLength: 80,
                        decoration: const InputDecoration(
                          labelText: 'Display name',
                          prefixIcon: Icon(Icons.person_outline),
                          counterText: '',
                        ),
                      ),
                      const SizedBox(height: 12),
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
                    ],
                  ),
                  const SizedBox(height: 16),
                  _section(
                    context,
                    icon: Icons.palette_outlined,
                    title: 'Appearance',
                    subtitle:
                        'Saved to your account and applied on every device.',
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        secondary: const Icon(Icons.dark_mode_outlined),
                        title: const Text('Dark theme'),
                        value: prefs['dark'] == true,
                        onChanged: (value) => _run(
                          () => widget.store.savePreferences({'dark': value}),
                          'Theme updated.',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text('Note font size', style: theme.textTheme.bodyLarge),
                      const SizedBox(height: 10),
                      SegmentedButton<int>(
                        segments: [
                          for (final size in [14, 16, 18, 20])
                            ButtonSegment(value: size, label: Text('$size')),
                        ],
                        selected: {fontSize},
                        showSelectedIcon: false,
                        onSelectionChanged: (selection) => _run(
                          () => widget.store.savePreferences({
                            'fontSize': selection.first,
                          }),
                          'Font size updated.',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest
                              .withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'Preview: this is how your notes will look.',
                          style: TextStyle(fontSize: fontSize.toDouble()),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _section(
                    context,
                    icon: Icons.shield_outlined,
                    title: 'Change password',
                    subtitle: 'You will be signed out and must sign in again.',
                    children: [
                      for (final (controller, label) in [
                        (_current, 'Current password'),
                        (_next, 'New password'),
                        (_confirm, 'Confirm new password'),
                      ]) ...[
                        TextField(
                          controller: controller,
                          obscureText: true,
                          decoration: InputDecoration(
                            labelText: label,
                            prefixIcon: const Icon(Icons.lock_outline),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton(
                          onPressed: _busy
                              ? null
                              : () => _run(() async {
                                  if (_next.text.length < 6 ||
                                      _next.text != _confirm.text) {
                                    throw Exception(
                                      'Enter the same new password twice with at least six characters.',
                                    );
                                  }
                                  await widget.user
                                      .reauthenticateWithCredential(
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
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
