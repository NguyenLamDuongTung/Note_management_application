import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';

import 'src/account.dart';
import 'src/app_theme.dart';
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
    runApp(const PaperNotesApp());
  } catch (error) {
    runApp(
      MaterialApp(
        home: Scaffold(body: Center(child: Text('Setup error: $error'))),
      ),
    );
  }
}

class PaperNotesApp extends StatelessWidget {
  const PaperNotesApp({super.key, this.openStore});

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
  title: appName,
  debugShowCheckedModeBanner: false,
  theme: appTheme(Brightness.light),
  darkTheme: appTheme(Brightness.dark),
  themeMode: dark ? ThemeMode.dark : ThemeMode.light,
  home: home,
);

/// One shared visual language for every screen: flat surfaces, soft
/// outlines, rounded corners and filled inputs.
ThemeData appTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF2F6B5E),
    brightness: brightness,
  );
  final rounded12 = BorderRadius.circular(12);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    visualDensity: VisualDensity.standard,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: rounded12,
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: rounded12,
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: rounded12,
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: rounded12,
        borderSide: BorderSide(color: scheme.error),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: rounded12),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        shape: RoundedRectangleBorder(borderRadius: rounded12),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    dialogTheme: DialogThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: rounded12),
    ),
  );
}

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
