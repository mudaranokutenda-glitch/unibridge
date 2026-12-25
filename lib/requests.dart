import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'config.dart';
import 'app_theme.dart';
import 'profiles.dart';
import 'chat.dart';
import 'request_row.dart';
import 'wilayas.dart';
import 'errors.dart';
import 'l10n.dart';
import 'analytics.dart';

// ---------------- My requests (mine + matched) ----------------

class CreateRequestScreen extends StatefulWidget {
  const CreateRequestScreen({super.key});
  @override
  State<CreateRequestScreen> createState() => _CreateRequestScreenState();
}

class _CreateRequestScreenState extends State<CreateRequestScreen> {
  String type = 'SEND';
  final amountController = TextEditingController();
  String currency = 'USD';
  bool loading = false;
  String? errorMessage;

  Future<void> submit() async {
    setState(() {
      loading = true;
      errorMessage = null;
    });
    try {
      // "50,5" (French keyboard) is the same as "50.5".
      final amount = double.tryParse(
          amountController.text.trim().replaceAll(' ', '').replaceAll(',', '.'));
      if (amount == null || amount <= 0 || amount > 1000000) {
        setState(() {
          errorMessage = tr('Enter a valid amount');
          loading = false;
        });
        return;
      }
      await supabase.from('transaction_requests').insert({
        'type': type,
        'amount': amount,
        'currency': currency,
        'creator_id': supabase.auth.currentUser!.id,
      });
      AppAnalytics.log('request_created', {'type': type, 'currency': currency});
      if (mounted) Navigator.of(context).pop();
    } on PostgrestException catch (e) {
      // Messages written by the database (for example the limit of 3 open
      // requests) are shown as they are.
      if (mounted) setState(() => errorMessage = friendlyError(e));
    } catch (e) {
      if (mounted) setState(() => errorMessage = friendlyError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('New request'))),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: ListView(
          children: [
            Text(tr('Who are you looking for?'),
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w700)),
            RadioListTile<String>(
              title: Text(tr('Anyone who wants to receive')),
              subtitle: Text(tr('I send the money')),
              value: 'SEND',
              groupValue: type,
              onChanged: (v) => setState(() => type = v!),
            ),
            RadioListTile<String>(
              title: Text(tr('Anyone who wants to send')),
              subtitle: Text(tr('I receive the money')),
              value: 'RECEIVE',
              groupValue: type,
              onChanged: (v) => setState(() => type = v!),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: amountController,
              decoration: InputDecoration(labelText: tr('Amount')),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: currency,
              decoration: InputDecoration(labelText: tr('Currency')),
              items: ['USD', 'EUR'].map((c) {
                return DropdownMenuItem(value: c, child: Text(c));
              }).toList(),
              onChanged: (v) => setState(() => currency = v!),
            ),
            const SizedBox(height: 20),
            if (errorMessage != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(errorMessage!,
                    style: const TextStyle(color: AppColors.cancelled)),
              ),
            ElevatedButton(
              onPressed: loading ? null : submit,
              child: Text(loading ? tr('Please wait...') : tr('Post request')),
            ),
          ],
        ),
      ),
    );
  }
}
// ---------------- My requests (mine + matched) ----------------

class MyRequestsScreen extends StatefulWidget {
  const MyRequestsScreen({super.key});
  @override
  State<MyRequestsScreen> createState() => _MyRequestsScreenState();
}

class _MyRequestsScreenState extends State<MyRequestsScreen> {
  List<Map<String, dynamic>> myRequests = [];
  Map<String, Map<String, dynamic>> profiles = {};
  Set<String> ratedIds = {};
  bool loading = true;
  String? loadError;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      loadError = null;
    });
    try {
      final myId = supabase.auth.currentUser!.id;
      final data = await supabase
          .from('transaction_requests')
          .select()
          .or('creator_id.eq.$myId,matched_with_id.eq.$myId')
          .isFilter('archived_at', null)
          .order('updated_at', ascending: false);
      final loaded = List<Map<String, dynamic>>.from(data);
      final loadedProfiles = await fetchPublicProfiles(
        loaded.map((r) => otherPartyId(r, myId)),
      );
      final rated = await fetchMyRatedRequestIds();
      await loadRequestExpiryHours();
      if (!mounted) return;
      setState(() {
        myRequests = loaded;
        profiles = loadedProfiles;
        ratedIds = rated;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
        loadError = friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('My requests'))),
      body: RefreshIndicator(
        onRefresh: load,
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : loadError != null
                ? ListView(
                    children: [
                      const SizedBox(height: 100),
                      Center(child: Text(loadError!, textAlign: TextAlign.center)),
                      const SizedBox(height: 12),
                      Center(
                        child: FilledButton(
                            onPressed: load, child: Text(tr('Try again'))),
                      ),
                    ],
                  )
                : myRequests.isEmpty
                ? ListView(
                    children: [
                      SizedBox(height: 100),
                      Center(child: Text(tr('You have no requests yet.'))),
                    ],
                  )
                : ListView.separated(
                    itemCount: myRequests.length,
                    separatorBuilder: (_, _) => const RequestRowDivider(),
                    itemBuilder: (context, index) => myRequestRow(
                      context,
                      myRequests[index],
                      profiles,
                      onChanged: load,
                      ratedIds: ratedIds,
                    ),
                  ),
      ),
    );
  }
}
// ---------------- One row of "my requests" ----------------
// Shared by the My requests screen and the home screen.
// Cancel on my own open request; tap opens the chat once matched.

Widget myRequestRow(
  BuildContext context,
  Map<String, dynamic> r,
  Map<String, Map<String, dynamic>> profiles, {
  required VoidCallback onChanged,
  Set<String> ratedIds = const {},
}) {
  final myId = supabase.auth.currentUser!.id;
  final status = r['status'];
  final otherId = otherPartyId(r, myId);
  final other = otherId == null ? null : profiles[otherId];
  final hasChat =
      otherId != null && status != 'OPEN' && status != 'CANCELLED';
  Future<void> openChat() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ChatScreen(requestId: r['id'])),
    );
    onChanged();
  }

  // Completed and not rated by me yet: ask me to rate the other person.
  final mustRate = status == 'COMPLETED' &&
      otherId != null &&
      !ratedIds.contains(r['id'].toString());
  final expired = requestIsExpired(r);
  return RequestRow(
    // Expired = grey (not the red of a cancelled request).
    danger: status == 'CANCELLED' && !expired,
    person: other,
    placeholderIcon: expired
        ? Icons.timer_off_outlined
        : status == 'CANCELLED'
            ? Icons.block
            : Icons.hourglass_empty,
    placeholderTitle: expired
        ? tr('Expired')
        : status == 'CANCELLED'
        ? tr('Cancelled')
        : otherId == null
            ? tr('Waiting for someone to match')
            : tr('AZSA user'),
    subtitle: other == null
        ? requestHeadline(r, withAmount: false)
        : [
            requestHeadline(r, withAmount: false),
            if (validWilaya(other['wilaya']) != null) validWilaya(other['wilaya'])!,
          ].join(' · '),
    amount: formatAmount(r['amount'], r['currency']),
    status: requestStatusText(r),
    action: status == 'OPEN' && r['creator_id'] == myId
        ? IconButton(
            icon: const Icon(Icons.cancel_outlined),
            tooltip: tr('Cancel request'),
            visualDensity: VisualDensity.compact,
            onPressed: () async {
              await cancelMyRequest(context, r['id']);
              onChanged();
            },
          )
        : mustRate
            ? SmallRowButton(label: tr('Rate'), onPressed: openChat)
            : null,
    onTap: hasChat ? openChat : null,
  );
}

// Ids of the requests I have already rated.
Future<Set<String>> fetchMyRatedRequestIds() async {
  try {
    final rows = await supabase
        .from('ratings')
        .select('request_id')
        .eq('rater_id', supabase.auth.currentUser!.id);
    return {for (final r in rows) r['request_id'].toString()};
  } catch (e) {
    debugPrint('Could not load my ratings: $e');
    return {};
  }
}

// ---------------- Cancel my request ----------------

Future<void> cancelMyRequest(BuildContext context, String requestId) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(tr('Cancel this request?')),
      content: Text(tr('It will no longer be visible to other users.')),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(tr('Keep it')),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(tr('Cancel request')),
        ),
      ],
    ),
  );
  if (confirmed != true) return;

  try {
    await supabase.rpc('cancel_request', params: {'p_request_id': requestId});
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Request cancelled.'))),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Could not cancel: {error}', {'error': friendlyError(e, short: true)}))),
      );
    }
  }
}
