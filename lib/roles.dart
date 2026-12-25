import 'package:flutter/material.dart';
import 'config.dart';
import 'l10n.dart';
import 'analytics.dart';
import 'offline.dart';

// ---------------- My role ----------------
// student, rep (Governor), attache, admin, president, vice_president,
// secretary_general.
// Only decides which buttons and screens the app shows. The real security
// is in the database rules (RLS) and the Edge Functions.

class MyRole {
  final String role;
  final String? repWilaya;
  const MyRole(this.role, this.repWilaya);

  // Staff see all students and documents: the Educational Attaché, the admin,
  // and the AZSA President and Vice President (database: is_staff()).
  bool get isStaff => const ['attache', 'admin', 'president', 'vice_president']
      .contains(role);
  bool get isAdmin => role == 'admin';
  bool get isSecretary => role == 'secretary_general';
  // Can add, change and delete meetings (database: can_manage_meetings()).
  bool get canManageMeetings =>
      const ['secretary_general', 'president', 'vice_president', 'admin']
          .contains(role);
  bool get isRep => role == 'rep' && repWilaya != null;
  // Can open the students list (staff: all wilayas, rep: their own).
  bool get canSeeStudents => isStaff || isRep;

  static const student = MyRole('student', null);

  // "Governor of 23 - Annaba", "AZSA President", ...
  String get title => role == 'rep' && repWilaya != null
      ? tr('Governor of {wilaya}', {'wilaya': repWilaya})
      : roleLabel(role);
}

String roleLabel(String? role) => switch (role) {
      'rep' => tr('Governor'),
      'attache' => tr('Educational Attaché'),
      'admin' => tr('Administrator'),
      'president' => tr('AZSA President'),
      'vice_president' => tr('AZSA Vice President'),
      'secretary_general' => tr('Secretary General'),
      _ => tr('Student'),
    };

Future<MyRole> loadMyRole() async {
  try {
    final data = await supabase.rpc('my_role');
    final rows = List<Map<String, dynamic>>.from(data as List);
    final role = rows.isEmpty
        ? MyRole.student
        : MyRole(
            (rows.first['role'] ?? 'student').toString(),
            rows.first['rep_wilaya']?.toString(),
          );
    Offline.save('role', {'role': role.role, 'rep_wilaya': role.repWilaya});
    AppAnalytics.setRole(role.role);
    return role;
  } catch (e) {
    debugPrint('Could not load role: $e');
    // No internet: the role saved last time on this phone.
    if (Offline.isNetworkError(e)) {
      final saved = await Offline.load('role');
      if (saved is Map && saved['role'] != null) {
        return MyRole('${saved['role']}', saved['rep_wilaya']?.toString());
      }
    }
    // Before the roles SQL is run, everyone is simply a student.
    return MyRole.student;
  }
}
