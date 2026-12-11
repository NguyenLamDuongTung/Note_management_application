import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';

import 'src/account.dart';
import 'src/note_store.dart';
import 'src/notes_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    const emulator = bool.fromEnvironment('FIREBASE_EMULATOR');
    const configuredProject = String.fromEnvironment('FIREBASE_PROJECT_ID');
    final project = emulator ? 'demo-papertrail' : configuredProject;
    const apiKey = String.fromEnvironment('FIREBASE_API_KEY');
    const appId = String.fromEnvironment('FIREBASE_APP_ID');
    const sender = String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
    if (!emulator &&
        [project, apiKey, appId, sender].any((value) => value.isEmpty)) {
      throw StateError('Set the Firebase Web configuration from Readme.txt.');
    }
    await Firebase.initializeApp(
      options: FirebaseOptions(
        apiKey: emulator ? 'demo-key' : apiKey,
        appId: emulator ? '1:1234567890:web:1234567890' : appId,
        messagingSenderId: emulator ? '1234567890' : sender,
        projectId: project,
        authDomain: emulator ? null : '$project.firebaseapp.com',
      ),
    );
    final firestore = FirebaseFirestore.instance;
    firestore.settings = const Settings(
      persistenceEnabled: true,
      webPersistentTabManager: WebPersistentMultipleTabManager(),
    );
    if (emulator) {
      await FirebaseAuth.instance.useAuthEmulator('127.0.0.1', 9099);
      firestore.useFirestoreEmulator('127.0.0.1', 8080);
      FirebaseFunctions.instance.useFunctionsEmulator('127.0.0.1', 5001);
    }
    runApp(const PapertrailApp());
  } catch (error) {
    runApp(
      MaterialApp(
        home: Scaffold(body: Center(child: Text('Setup error: $error'))),
      ),
    );
  }
}

class PapertrailApp extends StatelessWidget {
  const PapertrailApp({super.key, this.openStore});

  final Future<NoteStore> Function()? openStore;

  @override
  Widget build(BuildContext context) {
    final testStore = openStore;
    if (testStore != null) return _app(NotesPage(openStore: testStore));
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _app(
            const Scaffold(
              body: Center(
                child: Text(
                  'Could not restore your session. Reload to try again.',
                ),
              ),
            ),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          return _app(
            const Scaffold(body: Center(child: CircularProgressIndicator())),
          );
        }
        final user = snapshot.data;
        if (user == null) return _app(const AuthPage());
        return _Workspace(key: ValueKey(user.uid), user: user);
      },
    );
  }
}

Widget _app(Widget home, {bool dark = false, Key? key}) => MaterialApp(
  key: key,
  title: 'Papertrail',
  debugShowCheckedModeBanner: false,
  theme: ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF355F55),
      brightness: dark ? Brightness.dark : Brightness.light,
    ),
    useMaterial3: true,
  ),
  home: home,
);

class _Workspace extends StatefulWidget {
  const _Workspace({super.key, required this.user});
  final User user;
  @override
  State<_Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<_Workspace> {
  late final store = FirebaseNoteStore(widget.user.uid);
  late final preferences = store.preferences.snapshots();

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: preferences,
    builder: (context, snapshot) {
      final prefs = snapshot.data?.data() ?? {};
      return _app(
        NotesPage(
          openStore: () async => store,
          firebase: store,
          user: widget.user,
          preferences: prefs,
        ),
        dark: prefs['dark'] == true,
      );
    },
  );
}
