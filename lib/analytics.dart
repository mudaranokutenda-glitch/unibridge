import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;
import 'package:flutter/material.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'config.dart';

// ---------------- Firebase Analytics ----------------
// Sends usage numbers to Firebase (Analytics dashboard): daily users, how long
// people stay, which screens they open, and a few actions (new request, new
// listing, message sent...).
// Never sent: names, emails, phone numbers, amounts, bank or passport data,
// message text. The user id is the random account id (no personal data).
// Android app only (the web version sends nothing).

class AppAnalytics {
  static FirebaseAnalytics? get _a {
    if (kIsWeb) return null;
    try {
      return FirebaseAnalytics.instance;
    } catch (_) {
      return null;
    }
  }

  static bool _started = false;

  // Called once in main(), after Firebase and Supabase have started.
  static Future<void> start() async {
    if (_started || _a == null) return;
    _started = true;
    try {
      await _a!.setAnalyticsCollectionEnabled(true);
      await _a!.logAppOpen();
      await _setUser(supabase.auth.currentUser?.id);
      supabase.auth.onAuthStateChange.listen((data) {
        final event = data.event;
        if (event == AuthChangeEvent.signedIn) {
          _setUser(data.session?.user.id);
          final provider =
              data.session?.user.appMetadata['provider']?.toString() ?? 'email';
          log('login', {'method': provider});
        } else if (event == AuthChangeEvent.signedOut) {
          _setUser(null);
        }
      });
    } catch (e) {
      debugPrint('Analytics not started: $e');
    }
  }

  static Future<void> _setUser(String? id) async {
    try {
      await _a?.setUserId(id: id);
    } catch (_) {}
  }

  // The role (student, rep, attache...) so the dashboard can split users by role.
  static Future<void> setRole(String? role) async {
    if (role == null || role.isEmpty) return;
    try {
      await _a?.setUserProperty(name: 'role', value: role);
    } catch (_) {}
  }

  static Future<void> screen(String name) async {
    try {
      await _a?.logScreenView(screenName: name, screenClass: name);
    } catch (_) {}
  }

  // A custom event. Names: letters, numbers and _ only, max 40 characters.
  static Future<void> log(String name, [Map<String, Object>? params]) async {
    try {
      await _a?.logEvent(name: name, parameters: params);
    } catch (_) {}
  }
}

// Logs every screen the app opens (chat, listing, guide...). Our screens are
// opened with MaterialPageRoute without a name, so the name is taken from the
// screen widget itself, for example "ListingDetailScreen".
class AnalyticsRouteObserver extends RouteObserver<PageRoute<dynamic>> {
  void _send(Route<dynamic>? route) {
    if (route is! PageRoute) return;
    var name = route.settings.name;
    if ((name == null || name == '/') && route is MaterialPageRoute) {
      final ctx = route.navigator?.context;
      if (ctx != null) {
        try {
          name = route.builder(ctx).runtimeType.toString();
        } catch (_) {}
      }
    }
    if (name == null || name.isEmpty || name == '/') return;
    name = name.replaceAll(RegExp(r'^_+'), '');
    if (name.length > 100) name = name.substring(0, 100);
    AppAnalytics.screen(name);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _send(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    _send(newRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _send(previousRoute);
  }
}

final AnalyticsRouteObserver analyticsObserver = AnalyticsRouteObserver();
