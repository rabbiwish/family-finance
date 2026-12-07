import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// Firebase SDK options for Family Finance (`family-finance-app-bd`).
class DefaultFirebaseOptions {
  const DefaultFirebaseOptions._();

  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
      case TargetPlatform.linux:
      case TargetPlatform.fuchsia:
        return web;
    }
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyBNyIKN72bmUq3vIDtCHFMFIAaulEe7a1w',
    appId: '1:1041244450810:web:c40815228c030db8ae3e43',
    messagingSenderId: '1041244450810',
    projectId: 'family-finance-app-bd',
    authDomain: 'family-finance-app-bd.firebaseapp.com',
    storageBucket: 'family-finance-app-bd.firebasestorage.app',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyDq1aRe51aA9jE_lMBY60_tHsvkh111coQ',
    appId: '1:1041244450810:android:97943ab4dbbb5712ae3e43',
    messagingSenderId: '1041244450810',
    projectId: 'family-finance-app-bd',
    storageBucket: 'family-finance-app-bd.firebasestorage.app',
  );
}
