import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'config.dart';
import 'l10n.dart';

// ---------------- Offline: open the app without internet ----------------
// When a page loads fine, a copy of what it showed is saved on the phone.
// Without internet the page shows that copy, and a small "You're offline"
// pill appears above the bottom bar. Sending, matching and chatting still
// need internet. Nothing private (bank, passport, documents) is saved here.

class Offline {
  Offline._();

  // true after a network error, false again after the next success.
  static final ValueNotifier<bool> isOffline = ValueNotifier<bool>(false);

  static bool isNetworkError(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('socketexception') ||
        s.contains('failed host lookup') ||
        s.contains('clientexception') ||
        s.contains('connection') ||
        s.contains('network') ||
        s.contains('timed out') ||
        s.contains('timeoutexception');
  }

  static void markOnline() {
    if (isOffline.value) isOffline.value = false;
  }

  // Call in a catch: switches to offline only for a network error.
  static void noteError(Object e) {
    if (isNetworkError(e)) isOffline.value = true;
  }

  // One copy per account, so two people on one phone never see each other's.
  static String _key(String name) =>
      'offline_${supabase.auth.currentUser?.id ?? 'none'}_$name';

  static Future<void> save(String name, Object? data) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key(name), jsonEncode(data));
    } catch (e) {
      debugPrint('Offline copy not saved ($name): $e');
    }
  }

  static Future<dynamic> load(String name) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final s = prefs.getString(_key(name));
      return s == null ? null : jsonDecode(s);
    } catch (e) {
      debugPrint('Offline copy not read ($name): $e');
      return null;
    }
  }

  // At log out: remove every saved copy on this phone.
  static Future<void> clearAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys().where((k) => k.startsWith('offline_'))) {
        await prefs.remove(k);
      }
    } catch (e) {
      debugPrint('Offline copies not cleared: $e');
    }
    isOffline.value = false;
  }
}

// JSON gives back Map<String, dynamic> / List<dynamic>: turn them back into
// the types the pages use.
List<Map<String, dynamic>> offlineList(dynamic v) => v is List
    ? v.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList()
    : <Map<String, dynamic>>[];

Map<String, Map<String, dynamic>> offlineMapOfMaps(dynamic v) => v is Map
    ? {
        for (final e in v.entries)
          if (e.value is Map)
            e.key.toString(): Map<String, dynamic>.from(e.value as Map)
      }
    : <String, Map<String, dynamic>>{};

// The small pill shown above the bottom bar while offline.
class OfflinePill extends StatelessWidget {
  const OfflinePill({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: Offline.isOffline,
      builder: (context, offline, _) => IgnorePointer(
        child: AnimatedOpacity(
          opacity: offline ? 1 : 0,
          duration: const Duration(milliseconds: 250),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF37474F),
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.25),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off, size: 16, color: Colors.white),
                const SizedBox(width: 8),
                Text(tr("You're offline. Showing saved information."),
                    style: const TextStyle(color: Colors.white, fontSize: 12.5)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
