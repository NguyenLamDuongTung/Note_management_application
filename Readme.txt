PAPER NOTES | FLUTTER WEB

Repository
https://github.com/NguyenLamDuongTung/Note_management_application

Prerequisites
- Flutter 3.50.3 with Dart 3.14.3, Chrome, and Node.js 22.
- Firebase CLI: npm install -g firebase-tools
- For the Firebase Emulator Suite, install Java 21 or newer.

1. Try the browser app locally without a Firebase account

From the project root:
  flutter pub get
  npm ci --prefix functions
  firebase emulators:start --project demo-papertrail --only auth,firestore,functions

In another terminal, from the same root:
  flutter run -d chrome --web-port=7357 --dart-define=FIREBASE_EMULATOR=true

Create an account in the browser. Open http://127.0.0.1:4000 for the
Firebase Emulator Suite. Verification and reset links are printed in the emulator
terminal. To test sharing, open the app in two separate browser profiles and
create a different account in each one.

2. Connect a live Firebase project

- In Firebase Console, create or choose a project and register a Web app.
- Enable Email/Password under Authentication > Sign-in method. In Project
  settings > Your apps, copy the Web app config values to firebase-web.json.
  Start by copying firebase-web.example.json to firebase-web.json.
- Create the default Cloud Firestore database. Deploy the repository rules
  and indexes before using it.
- For local verification or password-reset testing with production Firebase,
  use the standard Firebase-hosted email action handler. Add localhost to
  Authentication > Settings > Authorized domains if needed on your project.
- For Ask your notes and AI summary on Spark, open Firebase AI Logic in the
  Firebase Console and choose Get started > Gemini Developer API. Keep the
  project on Spark with no billing account attached. The Flutter web build uses
  Gemini 3.5 Flash-Lite and the regular Firebase Web configuration. No
  GEMINI_API_KEY or Functions deployment is needed for these two features.
- Register the existing Firebase Web app under App Check with reCAPTCHA v3.
  Include the deployed Hosting domain in the reCAPTCHA configuration. Put the
  reCAPTCHA site key in FIREBASE_APP_CHECK_SITE_KEY in firebase-web.json.
  Enter the reCAPTCHA secret only in Firebase Console.
- For localhost, run:
  flutter run -d chrome --web-port=7357 --dart-define-from-file=firebase-web.json --dart-define=FIREBASE_APP_CHECK_DEBUG=true
  Submit an AI request once and register the App Check debug token printed in
  Chrome DevTools under App Check > Apps > Manage debug tokens for the Web
  app. Keep this token private. The debug provider works only on loopback in
  debug builds.
- The free model has limited quota. Google may use content sent on the free
  tier to improve its products. Firebase Web API key restrictions must allow
  Firebase AI Logic. The local Firebase demo project cannot call the live API.

  firebase login
  firebase deploy --only firestore --project YOUR_PROJECT_ID
  flutter run -d chrome --dart-define-from-file=firebase-web.json

To share a note, open its menu and choose Share by email. Enter the verified
email of another Paper Notes account and choose Can view or Can edit. The
recipient signs in with that account and opens Shared with me. Sharing grants
in-app access. Firebase Authentication sends verification emails.

If Firestore is already configured and you only need to deploy the sharing
function, run the following command on a Blaze project:

  firebase deploy --only functions:shareNote --project YOUR_PROJECT_ID

3. Build and publish the web release

  flutter build web --release --no-wasm-dry-run --dart-define-from-file=firebase-web.json
  firebase deploy --only hosting --project YOUR_PROJECT_ID

Use the Hosting URL printed by Firebase. There is no preconfigured production
project, public deployment, or preloaded grading account in this repository.

4. Verify changes

  dart format --output=none --set-exit-if-changed lib test integration_test
  flutter analyze
  flutter test
  node --check functions/index.js

For the browser integration test, leave the Firebase emulators running.
Install ChromeDriver for the Chrome version on your machine, add it to PATH,
and run chromedriver --port=4444 in another terminal. Then run:

  flutter drive --driver=integration_test/driver.dart --target=integration_test/note_flow_test.dart -d web-server --browser-name=chrome --dart-define=FIREBASE_EMULATOR=true

5. Architecture and limitations

The project uses Flutter State and StreamBuilder. Widgets manage drafts,
navigation, and dialogs. FirebaseNoteStore handles Firestore queries, write
queue feedback, preferences, and callable functions. Firebase Authentication
manages account passwords. Firestore rules enforce per-user access and
restrict collaborator writes to note text. Cloud Functions handle privileged
operations, recipient lookups, attachments, and protected content.

The personal note list is scoped to the active UID. Firestore's browser
IndexedDB cache allows previously loaded personal notes and queued writes to
survive a reload on supported browsers in normal browsing mode. The app
shows cached and pending states and reports rejected writes. Shared notes
require server authorization before appearing. Protected content is fetched
only after password validation and kept in editor memory. Actions protected
by Cloud Functions require a connection. Browser IndexedDB persists on the
device. Use a private browser profile for sensitive notes on a shared computer.
A remote change that arrives during editing can be accepted or overwritten
explicitly. Concurrent offline changes to the same text fields resolve in
server commit order. Save work before closing the browser immediately.

Passwords for protected notes are salted and hashed with scrypt. Plaintext
protected note content is held separately from the public note metadata and
is readable only by authorized callable functions. Sharing, permission
changes, and revocation are live. Attachments are limited to 12 per note and
512 KB per file for Firestore storage. AI question answering considers up to
30 personal and 30 shared notes according to the selected scope. It sends up
to 10 ranked excerpts to Gemini 3.5 Flash-Lite through Firebase AI Logic.
Referenced notes open from the workspace. Protected notes are excluded from
AI, and other notes can be summarized from the editor.

This project intentionally targets Web. The 503107 grading brief also calls
for a native release artifact from the same project.
