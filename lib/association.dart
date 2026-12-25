import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'config.dart';
import 'app_theme.dart';
import 'student_space.dart';
import 'profiles.dart';
import 'roles.dart';
import 'wilayas.dart';
import 'l10n.dart';
import 'analytics.dart';
import 'errors.dart';

// ---------------- AZSA association: affiliation fee and meetings ----------------
// Database: sql file 2026-12-21-14 (affiliation_settings, affiliation_payments,
// meetings). Hiding a button is not the security: the database rules are.

const int kMaxReceiptBytes = 5 * 1024 * 1024;

const Map<String, String> kAffiliationStatus = {
  'PENDING': 'Waiting for confirmation',
  'CONFIRMED': 'Paid',
  'REJECTED': 'Not accepted',
};

Color affiliationColor(String? status) => switch (status) {
      'CONFIRMED' => AppColors.success,
      'REJECTED' => AppColors.cancelled,
      'PENDING' => AppColors.warning,
      _ => AppColors.expired,
    };

String _two(int n) => n.toString().padLeft(2, '0');

// 25/12/2026 18:30 (phone's local time).
String dateTimeText(DateTime d) {
  final l = d.toLocal();
  return '${_two(l.day)}/${_two(l.month)}/${l.year} ${_two(l.hour)}:${_two(l.minute)}';
}

Future<Map<String, dynamic>?> loadAffiliationSettings() async {
  final s = await supabase
      .from('affiliation_settings')
      .select()
      .eq('id', 1)
      .maybeSingle();
  return s;
}

// ================= Student: pay the affiliation fee =================

class AffiliationScreen extends StatefulWidget {
  const AffiliationScreen({super.key});
  @override
  State<AffiliationScreen> createState() => _AffiliationScreenState();
}

class _AffiliationScreenState extends State<AffiliationScreen> {
  final String year = currentAcademicYear();
  Map<String, dynamic>? settings;
  List<Map<String, dynamic>> payments = [];
  bool loading = true;
  bool sending = false;
  // The student opened the payment page: remind them to add the receipt.
  bool openedPaymentPage = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  // Opens the payment page (Algérie Poste / bank) inside the app, with an X
  // at the top to come back. The card number is typed only on that official
  // page: AZSA never sees it.
  Future<void> openPaymentPage(String link) async {
    final uri = Uri.tryParse(link);
    var opened = false;
    if (uri != null) {
      try {
        opened = await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
      } catch (_) {
        opened = false;
      }
      if (!opened) {
        try {
          opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
        } catch (_) {
          opened = false;
        }
      }
    }
    if (!mounted) return;
    if (opened) {
      setState(() => openedPaymentPage = true);
    } else {
      showSnack(context, tr("Couldn't open the payment page"));
    }
  }

  Widget payOnlineCard(String link) {
    final scheme = Theme.of(context).colorScheme;
    return AppCard(
      color: scheme.primary.withValues(alpha: 0.10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.credit_card, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(tr('Pay online with your card'),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
              tr('Edahabia (Algérie Poste) or CIB card. The secure payment page opens; type your card details there, not in AZSA.'),
              style: const TextStyle(fontSize: 13, color: kMutedText)),
          const SizedBox(height: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50)),
            icon: const Icon(Icons.lock_outline),
            label: Text(tr('Pay {fee} DA now', {'fee': fee})),
            onPressed: () => openPaymentPage(link),
          ),
          if (openedPaymentPage) ...[
            const SizedBox(height: 10),
            Text(
                tr('Paid? Take a screenshot of the confirmation page, then tap "+ Add payment receipt" below.'),
                style: const TextStyle(
                    color: AppColors.warning, fontWeight: FontWeight.w600)),
          ],
        ],
      ),
    );
  }

  Future<void> load() async {
    try {
      final s = await loadAffiliationSettings();
      final p = await supabase
          .from('affiliation_payments')
          .select()
          .eq('user_id', supabase.auth.currentUser!.id)
          .order('created_at', ascending: false);
      if (!mounted) return;
      setState(() {
        settings = s;
        payments = List<Map<String, dynamic>>.from(p);
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => loading = false);
      showSnack(context, tr('Could not load: {error}', {'error': friendlyError(e, short: true)}));
    }
  }

  int get fee => (settings?['fee_dzd'] as num?)?.toInt() ?? 500;

  // This year's payment that still counts (waiting or paid).
  Map<String, dynamic>? get current => payments
      .where((p) => p['academic_year'] == year && p['status'] != 'REJECTED')
      .firstOrNull;

  Map<String, dynamic>? get lastRejected => payments
      .where((p) => p['academic_year'] == year && p['status'] == 'REJECTED')
      .firstOrNull;

  Future<void> addReceipt() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'pdf'],
    );
    if (file == null || !mounted) return;
    final ext = (file.extension ?? '').toLowerCase().replaceAll('jpeg', 'jpg');
    if (!['jpg', 'png', 'pdf'].contains(ext)) {
      showSnack(context, tr('Please choose a photo (JPG, PNG) or a PDF.'));
      return;
    }
    final size = await file.length() ?? 0;
    if (size > kMaxReceiptBytes) {
      if (mounted) showSnack(context, tr('This file is too big (max 5 MB).'));
      return;
    }

    setState(() => sending = true);
    final myId = supabase.auth.currentUser!.id;
    final path = '$myId/$year/${DateTime.now().millisecondsSinceEpoch}.$ext';
    try {
      await supabase.storage.from('affiliation-receipts').uploadBinary(
            path,
            await file.readAsBytes(),
            fileOptions: FileOptions(contentType: contentTypeFor(ext)),
          );
      try {
        await supabase.from('affiliation_payments').insert({
          'user_id': myId,
          'academic_year': year,
          'amount_dzd': fee,
          'receipt_path': path,
        });
        AppAnalytics.log('affiliation_receipt_sent');
      } catch (e) {
        // Do not leave a receipt without its payment row.
        await supabase.storage.from('affiliation-receipts').remove([path]);
        rethrow;
      }
      await load();
      if (mounted) {
        showSnack(context, tr('Receipt sent. AZSA will confirm your payment.'));
      }
    } catch (e) {
      if (mounted) {
        showSnack(context, tr('Could not send: {error}', {'error': friendlyError(e, short: true)}));
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Widget copyRow(String label, String? value) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return const SizedBox.shrink();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(label, style: const TextStyle(color: kMutedText, fontSize: 12)),
      subtitle: SelectableText(v,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      trailing: IconButton(
        tooltip: tr('Copy'),
        icon: const Icon(Icons.copy),
        onPressed: () {
          Clipboard.setData(ClipboardData(text: v));
          showSnack(context, tr('Copied.'));
        },
      ),
    );
  }

  Widget statusCard() {
    final c = current;
    final status = c?['status']?.toString();
    final color = affiliationColor(status);
    final text = c == null
        ? tr('Not paid yet')
        : tr(kAffiliationStatus[status] ?? '$status');
    return AppCard(
      child: Row(
        children: [
          IconCircle(
            icon: status == 'CONFIRMED'
                ? Icons.verified
                : status == 'PENDING'
                    ? Icons.hourglass_top
                    : Icons.payments_outlined,
            color: color,
          ),
          const SizedBox(width: AppSpace.l),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Affiliation fee {year}', {'year': year}),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text('$fee DA',
                    style: const TextStyle(
                        fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(text,
                    style: TextStyle(color: color, fontWeight: FontWeight.w700)),
                if (status == 'CONFIRMED' && c?['decided_at'] != null)
                  Text(tr('Confirmed on {date}', {'date': shortDate(c!['decided_at'])}),
                      style: const TextStyle(fontSize: 12, color: kMutedText)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = settings;
    final link = (s?['payment_link'] ?? '').toString().trim();
    final instructions = (s?['instructions'] ?? '').toString().trim();
    final rejected = current == null ? lastRejected : null;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Affiliation fee'))),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, 12, 16,
                    32 + MediaQuery.paddingOf(context).bottom),
                children: [
                  statusCard(),
                  if (rejected != null) ...[
                    const SizedBox(height: AppSpace.m),
                    AppCard(
                      color: AppColors.cancelled.withValues(alpha: 0.10),
                      child: Text(
                        tr('Your last receipt was not accepted: {reason}', {
                          'reason': (rejected['staff_note'] ?? '').toString().isEmpty
                              ? tr('no reason given')
                              : rejected['staff_note']
                        }),
                      ),
                    ),
                  ],
                  if (link.isNotEmpty) ...[
                    const SizedBox(height: AppSpace.l),
                    payOnlineCard(link),
                  ],
                  const SizedBox(height: AppSpace.l),
                  Text(link.isNotEmpty ? tr('Or pay by transfer') : tr('How to pay'),
                      style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: Theme.of(context).colorScheme.primary)),
                  const SizedBox(height: AppSpace.s),
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('1. Pay {fee} DA to the AZSA account below (BaridiMob, post office or bank transfer).',
                            {'fee': fee})),
                        const SizedBox(height: 4),
                        Text(tr('2. Take a photo or screenshot of the receipt.')),
                        const SizedBox(height: 4),
                        Text(tr('3. Tap "+ Add payment receipt". AZSA confirms it and you get a notification.')),
                        const SizedBox(height: 8),
                        copyRow(tr('Account name'), s?['account_name']),
                        copyRow(tr('CCP number'), s?['ccp_number']),
                        copyRow(tr('RIP'), s?['rip']),
                        if ((s?['ccp_number'] ?? '').toString().trim().isEmpty &&
                            (s?['rip'] ?? '').toString().trim().isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                                tr('The account details are not added yet. Ask the AZSA President or your Governor.'),
                                style: const TextStyle(color: AppColors.warning)),
                          ),
                        if (instructions.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(instructions),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpace.l),
                  if (current == null)
                    FilledButton.icon(
                      icon: sending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.add),
                      label: Text(sending
                          ? tr('Sending...')
                          : tr('Add payment receipt')),
                      onPressed: sending ? null : addReceipt,
                    ),
                  if (payments.isNotEmpty) ...[
                    const SizedBox(height: AppSpace.xl),
                    Text(tr('My payments'),
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    for (final p in payments)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.receipt_long,
                            color: affiliationColor(p['status']?.toString())),
                        title: Text('${p['academic_year']} · ${p['amount_dzd']} DA'),
                        subtitle: Text(
                            '${tr(kAffiliationStatus[p['status']] ?? '${p['status']}')} · ${shortDate(p['created_at'])}'),
                        onTap: () => openPrivateFile(
                            context, 'affiliation-receipts', '${p['receipt_path']}'),
                      ),
                  ],
                ],
              ),
            ),
    );
  }
}

// ================= Staff: confirm payments =================

class AffiliationPaymentsScreen extends StatefulWidget {
  const AffiliationPaymentsScreen({super.key});
  @override
  State<AffiliationPaymentsScreen> createState() =>
      _AffiliationPaymentsScreenState();
}

class _AffiliationPaymentsScreenState extends State<AffiliationPaymentsScreen> {
  String year = currentAcademicYear();
  String filter = 'PENDING'; // PENDING, CONFIRMED, REJECTED or ALL
  List<Map<String, dynamic>> rows = [];
  Map<String, Map<String, dynamic>> people = {};
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => loading = true);
    try {
      final data = await supabase
          .from('affiliation_payments')
          .select()
          .eq('academic_year', year)
          .order('created_at', ascending: false);
      final list = List<Map<String, dynamic>>.from(data);
      final names =
          await fetchPublicProfiles(list.map((r) => r['user_id']?.toString()));
      if (!mounted) return;
      setState(() {
        rows = list;
        people = names;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => loading = false);
      showSnack(context, tr('Could not load: {error}', {'error': friendlyError(e, short: true)}));
    }
  }

  int count(String status) => rows.where((r) => r['status'] == status).length;

  Future<void> decide(Map<String, dynamic> r, bool confirm) async {
    String? note;
    if (!confirm) {
      final controller = TextEditingController();
      note = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Not accepted')),
          content: TextField(
            controller: controller,
            maxLength: 300,
            decoration: InputDecoration(
                labelText: tr('Reason (the student sees it)')),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(controller.text),
              child: Text(tr('Send')),
            ),
          ],
        ),
      );
      // (not disposed here: the dialog may still be closing and use it)
      if (note == null) return;
    }
    try {
      await supabase.rpc('decide_affiliation', params: {
        'p_id': r['id'],
        'p_confirm': confirm,
        'p_note': note,
      });
      await load();
      if (mounted) {
        showSnack(context, confirm ? tr('Payment confirmed.') : tr('Payment not accepted.'));
      }
    } catch (e) {
      if (mounted) showSnack(context, friendlyError(e));
    }
  }

  void openRow(Map<String, dynamic> r) {
    final name = publicDisplayName(people[r['user_id']?.toString()] ?? const {});
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(name,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              Text('${r['academic_year']} · ${r['amount_dzd']} DA · ${shortDate(r['created_at'])}',
                  style: const TextStyle(color: kMutedText)),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.receipt_long),
                label: Text(tr('Open the receipt')),
                onPressed: () => openPrivateFile(
                    context, 'affiliation-receipts', '${r['receipt_path']}'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                icon: const Icon(Icons.check),
                label: Text(tr('Confirm payment')),
                onPressed: r['status'] == 'CONFIRMED'
                    ? null
                    : () {
                        Navigator.of(sheet).pop();
                        decide(r, true);
                      },
              ),
              const SizedBox(height: 8),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: AppColors.cancelled),
                onPressed: r['status'] == 'REJECTED'
                    ? null
                    : () {
                        Navigator.of(sheet).pop();
                        decide(r, false);
                      },
                child: Text(tr('Not accepted')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = filter == 'ALL'
        ? rows
        : rows.where((r) => r['status'] == filter).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Affiliation fees')),
        actions: [
          IconButton(
            tooltip: tr('Fee and account details'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const AffiliationSettingsScreen())),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
              16, 8, 16, 32 + MediaQuery.paddingOf(context).bottom),
          children: [
            DropdownButtonFormField<String>(
              initialValue: year,
              decoration: InputDecoration(labelText: tr('Academic year')),
              items: [
                for (final y in academicYearChoices())
                  DropdownMenuItem(value: y, child: Text(y)),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() => year = v);
                load();
              },
            ),
            const SizedBox(height: 8),
            Text(
                tr('Paid: {paid} · Waiting: {waiting}',
                    {'paid': count('CONFIRMED'), 'waiting': count('PENDING')}),
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final f in const ['PENDING', 'CONFIRMED', 'REJECTED', 'ALL'])
                  ChoiceChip(
                    label: Text(f == 'ALL'
                        ? tr('All')
                        : tr(kAffiliationStatus[f] ?? f)),
                    selected: filter == f,
                    onSelected: (_) => setState(() => filter = f),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Center(child: Text(tr('Nothing here.'))),
              )
            else
              for (final r in shown)
                Card(
                  child: ListTile(
                    leading: Icon(Icons.receipt_long,
                        color: affiliationColor(r['status']?.toString())),
                    title: Text(publicDisplayName(
                        people[r['user_id']?.toString()] ?? const {})),
                    subtitle: Text(
                        '${r['amount_dzd']} DA · ${shortDate(r['created_at'])} · ${tr(kAffiliationStatus[r['status']] ?? '${r['status']}')}'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => openRow(r),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

// ================= Staff: fee and account details =================

class AffiliationSettingsScreen extends StatefulWidget {
  const AffiliationSettingsScreen({super.key});
  @override
  State<AffiliationSettingsScreen> createState() =>
      _AffiliationSettingsScreenState();
}

class _AffiliationSettingsScreenState extends State<AffiliationSettingsScreen> {
  final formKey = GlobalKey<FormState>();
  final fee = TextEditingController();
  final accountName = TextEditingController();
  final ccp = TextEditingController();
  final rip = TextEditingController();
  final link = TextEditingController();
  final instructions = TextEditingController();
  bool loading = true;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final c in [fee, accountName, ccp, rip, link, instructions]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    try {
      final s = await loadAffiliationSettings();
      if (!mounted) return;
      setState(() {
        fee.text = '${s?['fee_dzd'] ?? 500}';
        accountName.text = '${s?['account_name'] ?? ''}';
        ccp.text = '${s?['ccp_number'] ?? ''}';
        rip.text = '${s?['rip'] ?? ''}';
        link.text = '${s?['payment_link'] ?? ''}';
        instructions.text = '${s?['instructions'] ?? ''}';
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => loading = false);
      showSnack(context, tr('Could not load: {error}', {'error': friendlyError(e, short: true)}));
    }
  }

  String? emptyToNull(String v) => v.trim().isEmpty ? null : v.trim();

  Future<void> save() async {
    if (!formKey.currentState!.validate()) return;
    setState(() => saving = true);
    try {
      final rows = await supabase
          .from('affiliation_settings')
          .update({
            'fee_dzd': int.parse(fee.text.trim()),
            'account_name': emptyToNull(accountName.text),
            'ccp_number': emptyToNull(ccp.text),
            'rip': emptyToNull(rip.text),
            'payment_link': emptyToNull(link.text),
            'instructions': emptyToNull(instructions.text),
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', 1)
          .select('id');
      if (!mounted) return;
      if ((rows as List).isEmpty) {
        showSnack(context, tr('Not saved: only staff can change this.'));
      } else {
        showSnack(context, tr('Saved.'));
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        showSnack(context, tr('Could not save: {error}', {'error': friendlyError(e, short: true)}));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget field(TextEditingController c, String label,
      {String? helper,
      TextInputType? keyboard,
      int maxLines = 1,
      String? Function(String?)? validator}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: c,
        keyboardType: keyboard,
        maxLines: maxLines,
        decoration: InputDecoration(
            labelText: label, helperText: helper, helperMaxLines: 3),
        validator: validator,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Fee and account details'))),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: formKey,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                    16, 16, 16, 32 + MediaQuery.paddingOf(context).bottom),
                children: [
                  field(fee, tr('Fee (DA)'),
                      keyboard: TextInputType.number,
                      validator: (v) {
                        final n = int.tryParse((v ?? '').trim());
                        return n == null || n < 0 || n > 100000
                            ? tr('Enter an amount in DA')
                            : null;
                      }),
                  field(accountName, tr('Account name'),
                      helper: tr('The name on the AZSA account.')),
                  field(ccp, tr('CCP number'), helper: tr('e.g. 0012345678 clé 90')),
                  field(rip, tr('RIP')),
                  field(link, tr('Online payment link (optional)'),
                      keyboard: TextInputType.url,
                      helper: tr('The payment page from Algérie Poste, your bank or a payment service (Edahabia/CIB). Students see a big "Pay now" button. Leave empty if there is none.'),
                      validator: (v) {
                        final t = (v ?? '').trim();
                        return t.isEmpty || t.startsWith('https://')
                            ? null
                            : tr('The link must start with https://');
                      }),
                  field(instructions, tr('Extra instructions (optional)'),
                      maxLines: 4),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: saving ? null : save,
                    child: Text(saving ? tr('Saving...') : tr('Save')),
                  ),
                ],
              ),
            ),
    );
  }
}

// ================= Meetings (Google Meet links) =================

class MeetingsScreen extends StatefulWidget {
  const MeetingsScreen({super.key});
  @override
  State<MeetingsScreen> createState() => _MeetingsScreenState();
}

class _MeetingsScreenState extends State<MeetingsScreen> {
  List<Map<String, dynamic>> meetings = [];
  MyRole role = MyRole.student;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final r = await loadMyRole();
      final data = await supabase
          .from('meetings')
          .select()
          .order('starts_at', ascending: false)
          .limit(100);
      if (!mounted) return;
      setState(() {
        role = r;
        meetings = List<Map<String, dynamic>>.from(data);
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => loading = false);
      showSnack(context, tr('Could not load: {error}', {'error': friendlyError(e, short: true)}));
    }
  }

  DateTime? startOf(Map<String, dynamic> m) =>
      DateTime.tryParse('${m['starts_at']}')?.toLocal();

  Future<void> edit([Map<String, dynamic>? m]) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => MeetingEditorScreen(existing: m)));
    if (saved == true) load();
  }

  Future<void> delete(Map<String, dynamic> m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Delete this meeting?')),
        content: Text('${m['title']}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel')),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: AppColors.cancelled),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await supabase.from('meetings').delete().eq('id', m['id']);
      await load();
    } catch (e) {
      if (mounted) showSnack(context, friendlyError(e));
    }
  }

  Widget meetingCard(Map<String, dynamic> m, {required bool past}) {
    final start = startOf(m);
    final description = (m['description'] ?? '').toString().trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.m),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconCircle(
                    icon: Icons.video_call_outlined,
                    color: past ? AppColors.expired : AppColors.sky),
                const SizedBox(width: AppSpace.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${m['title']}',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700)),
                      if (start != null)
                        Text(dateTimeText(start),
                            style: const TextStyle(color: kMutedText)),
                    ],
                  ),
                ),
                if (role.canManageMeetings)
                  PopupMenuButton<String>(
                    onSelected: (v) => v == 'edit' ? edit(m) : delete(m),
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'edit', child: Text(tr('Edit'))),
                      PopupMenuItem(value: 'delete', child: Text(tr('Delete'))),
                    ],
                  ),
              ],
            ),
            if (description.isNotEmpty) ...[
              const SizedBox(height: AppSpace.s),
              Text(description),
            ],
            if (!past) ...[
              const SizedBox(height: AppSpace.m),
              FilledButton.icon(
                icon: const Icon(Icons.video_call),
                label: Text(tr('Join the meeting')),
                onPressed: () => openLink(context, '${m['meet_link']}'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // A meeting counts as "coming" until 3 hours after it starts.
    final cutoff = DateTime.now().subtract(const Duration(hours: 3));
    final coming = meetings
        .where((m) => (startOf(m) ?? DateTime(0)).isAfter(cutoff))
        .toList()
      ..sort((a, b) => (startOf(a) ?? DateTime(0)).compareTo(startOf(b) ?? DateTime(0)));
    final past = meetings
        .where((m) => !(startOf(m) ?? DateTime(0)).isAfter(cutoff))
        .toList();
    return Scaffold(
      appBar: AppBar(title: Text(tr('Meetings'))),
      floatingActionButton: role.canManageMeetings
          ? FloatingActionButton.extended(
              onPressed: () => edit(),
              icon: const Icon(Icons.add),
              label: Text(tr('New meeting')),
            )
          : null,
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                    16, 12, 16, 96 + MediaQuery.paddingOf(context).bottom),
                children: [
                  if (coming.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(child: Text(tr('No meetings planned.'))),
                    )
                  else
                    for (final m in coming) meetingCard(m, past: false),
                  if (past.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
                      child: Text(tr('Past meetings'),
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, color: kMutedText)),
                    ),
                    for (final m in past) meetingCard(m, past: true),
                  ],
                ],
              ),
            ),
    );
  }
}

class MeetingEditorScreen extends StatefulWidget {
  final Map<String, dynamic>? existing;
  const MeetingEditorScreen({super.key, this.existing});
  @override
  State<MeetingEditorScreen> createState() => _MeetingEditorScreenState();
}

class _MeetingEditorScreenState extends State<MeetingEditorScreen> {
  final formKey = GlobalKey<FormState>();
  final title = TextEditingController();
  final description = TextEditingController();
  final link = TextEditingController();
  DateTime? start;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    final m = widget.existing;
    if (m != null) {
      title.text = '${m['title'] ?? ''}';
      description.text = '${m['description'] ?? ''}';
      link.text = '${m['meet_link'] ?? ''}';
      start = DateTime.tryParse('${m['starts_at']}')?.toLocal();
    }
  }

  @override
  void dispose() {
    title.dispose();
    description.dispose();
    link.dispose();
    super.dispose();
  }

  Future<void> pickStart() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: start ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 2),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start ?? now),
    );
    if (time == null || !mounted) return;
    setState(() => start =
        DateTime(day.year, day.month, day.day, time.hour, time.minute));
  }

  Future<void> save() async {
    if (!formKey.currentState!.validate()) return;
    if (start == null) {
      showSnack(context, tr('Choose the date and time.'));
      return;
    }
    setState(() => saving = true);
    final data = {
      'title': title.text.trim(),
      'description':
          description.text.trim().isEmpty ? null : description.text.trim(),
      'starts_at': start!.toUtc().toIso8601String(),
      'meet_link': link.text.trim(),
    };
    try {
      if (widget.existing == null) {
        await supabase.from('meetings').insert(data);
        AppAnalytics.log('meeting_created');
      } else {
        await supabase
            .from('meetings')
            .update(data)
            .eq('id', widget.existing!['id']);
      }
      if (!mounted) return;
      showSnack(
          context,
          widget.existing == null
              ? tr('Meeting added. All members get a notification.')
              : tr('Saved.'));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        showSnack(context, tr('Could not save: {error}', {'error': friendlyError(e, short: true)}));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.existing == null ? tr('New meeting') : tr('Edit meeting'))),
      body: Form(
        key: formKey,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
              16, 16, 16, 32 + MediaQuery.paddingOf(context).bottom),
          children: [
            TextFormField(
              controller: title,
              maxLength: 120,
              decoration: InputDecoration(labelText: tr('Title')),
              validator: (v) => (v ?? '').trim().length < 2 ? tr('Required') : null,
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: description,
              maxLines: 4,
              maxLength: 1000,
              decoration: InputDecoration(labelText: tr('What is it about? (optional)')),
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event),
              title: Text(start == null ? tr('Choose the date and time') : dateTimeText(start!)),
              trailing: const Icon(Icons.edit_calendar_outlined),
              onTap: pickStart,
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: link,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: tr('Google Meet link'),
                hintText: 'https://meet.google.com/abc-defg-hij',
              ),
              validator: (v) {
                final t = (v ?? '').trim();
                return t.startsWith('https://') && !t.contains(' ')
                    ? null
                    : tr('Paste a link that starts with https://');
              },
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                icon: const Icon(Icons.open_in_new),
                label: Text(tr('Create a new Google Meet link')),
                onPressed: () => openLink(context, 'https://meet.google.com/new'),
              ),
            ),
            Text(
                tr('Tip: tap "Create a new Google Meet link", copy the link Google shows, then paste it above.'),
                style: const TextStyle(fontSize: 12, color: kMutedText)),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: saving ? null : save,
              child: Text(saving ? tr('Saving...') : tr('Save')),
            ),
          ],
        ),
      ),
    );
  }
}
