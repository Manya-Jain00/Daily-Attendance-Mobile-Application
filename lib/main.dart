import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/data/firestore_company_repository.dart';
import 'core/data/firestore_employee_repository.dart';
import 'features/auth/firebase_auth_service.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  if (useEmulators) await connectToEmulators();
  runApp(
    DailyAttendanceApp(
      auth: FirebaseAuthService(),
      openCompany: FirestoreCompanyRepository.new,
      openEmployees: FirestoreEmployeeRepository.new,
    ),
  );
}

/// Testing on this computer: `flutter run --dart-define=EMULATORS=true`
/// uses the Firebase emulators (`firebase emulators:start`) instead of the
/// live project, so nothing real is read or changed. Debug builds only.
const useEmulators = kDebugMode && bool.fromEnvironment('EMULATORS');

/// The Android emulator reaches this computer at 10.0.2.2. Login codes
/// aren't sent by SMS: the Auth emulator shows them in its log and at
/// http://localhost:4000/auth.
Future<void> connectToEmulators() async {
  const host = String.fromEnvironment(
    'EMULATOR_HOST',
    defaultValue: '10.0.2.2',
  );
  await FirebaseAuth.instance.useAuthEmulator(host, 9099);
  FirebaseFirestore.instance.useFirestoreEmulator(host, 8080);
}
