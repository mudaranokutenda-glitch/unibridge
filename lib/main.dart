import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'config.dart';
import 'brand.dart';
import 'push.dart';
import 'intro.dart';
import 'startup_sound.dart';
import 'l10n.dart';
import 'app_theme.dart';
import 'app_icons.dart';
import 'analytics.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await initFirebase(); // see push.dart
  // Push notifications are for the Android app only (not the web version).
  if (!kIsWeb) {
    FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);
    await initLocalNotifications();
  }

  await Supabase.initialize(
    url: supabaseUrl,
    anonKey: supabaseAnonKey,
  );

  // Firebase Analytics: daily users, screens, actions (see analytics.dart).
  unawaited(AppAnalytics.start());

  await AppSettings.load();
  await AppAssets.load();
  await StartupSound.load();

  runApp(const UniBridgeApp());
}

class UniBridgeApp extends StatelessWidget {
  const UniBridgeApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Rebuilds when the language or the theme changes (Profile tab).
    return ValueListenableBuilder<String>(
      valueListenable: AppSettings.language,
      builder: (context, language, _) => ValueListenableBuilder<ThemeMode>(
        valueListenable: AppSettings.themeMode,
        builder: (context, themeMode, _) => MaterialApp(
          navigatorKey: appNavigatorKey, // lets a tapped notification open a chat
          navigatorObservers: [analyticsObserver], // screen views for Analytics
          title: kAppName,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: themeMode,
          locale: Locale(language),
          supportedLocales: const [Locale('en'), Locale('fr')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          // The intro (about 1.5 seconds) then goes to the login or the home screen.
          home: const IntroScreen(),
        ),
      ),
    );
  }
}
