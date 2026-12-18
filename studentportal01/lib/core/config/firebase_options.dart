import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

/// Default [FirebaseOptions] for use with your Firebase apps.
///
/// Example:
/// ```dart
/// import 'firebase_options.dart';
/// // ...
/// await Firebase.initializeApp(
///   options: DefaultFirebaseOptions.currentPlatform,
/// );
/// ```
class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      throw UnsupportedError(
        'DefaultFirebaseOptions have not been configured for web',
      );
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not supported for this platform.',
        );
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyBS3AshMPQP57xW89hqg4dX1RsorS9y1VY',
    appId: '1:1054904189680:android:76175e788c60649d6bb835',
    messagingSenderId: '1054904189680',
    projectId: 'studentportal-fb0c8',
    storageBucket: 'studentportal-fb0c8.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyBUg3luoC5uICLLEuEhdChdY6oyOHDOZhA',
    appId: '1:1054904189680:ios:ced7d0c9d6e945f16bb835',
    messagingSenderId: '1054904189680',
    projectId: 'studentportal-fb0c8',
    storageBucket: 'studentportal-fb0c8.firebasestorage.app',
    iosBundleId: 'com.studentportal.studentPortal.7XRXR6XV54',
  );
}
