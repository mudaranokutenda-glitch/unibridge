import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'config.dart';
import 'brand.dart';
import 'push.dart';
import 'profiles.dart';
import 'requests.dart';
import 'marketplace.dart';
import 'chat.dart';
import 'rates.dart';
import 'student_space.dart';
import 'staff_tools.dart';
import 'notifications.dart';
import 'posters.dart';
import 'request_row.dart';
import 'wilayas.dart';
import 'bottom_bar.dart';
import 'app_icons.dart';
import 'app_theme.dart';
import 'errors.dart';
import 'l10n.dart';
import 'analytics.dart';
import 'offline.dart';

// ---------------- Home: bottom navigation with 4 tabs ----------------

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int tab = 0;
  // Bumped each time the Marketplace tab is opened (it then reloads).
  final marketplaceReload = ValueNotifier<int>(0);
  // Bumped after a new request was made (the Requests tab then reloads).
  final requestsReload = ValueNotifier<int>(0);

  static const _tabNames = ['Requests', 'Marketplace', 'Student space', 'Profile'];

  void selectTab(int i) {
    setState(() => tab = i);
    AppAnalytics.screen(_tabNames[i]);
    if (i == 1) marketplaceReload.value++;
  }

  // The round "+" in the middle of the bottom bar: on the Marketplace tab it
  // sells an item, everywhere else it makes a new request.
  Future<void> openPlus() async {
    if (tab == 1) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const CreateListingScreen()),
      );
      if (!mounted) return;
      marketplaceReload.value++;
      return;
    }
    await openNewRequest();
  }

  Future<void> openNewRequest() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => CreateRequestScreen()),
    );
    if (!mounted) return;
    selectTab(0);
    requestsReload.value++;
  }

  @override
  void dispose() {
    marketplaceReload.dispose();
    requestsReload.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // Covers the case where the app was already signed in from a previous
    // session (so AuthScreen's submit() never ran this time).
    setupPushNotifications();
    AppAnalytics.screen('Requests'); // the first tab
    // The red number on every bell (live).
    NotificationCenter.start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        listenForForegroundNotifications(context);
        listenForNotificationTaps();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // The bottom bar floats: the pages scroll underneath it.
      extendBody: true,
      // IndexedStack keeps each tab as it was when you come back to it.
      // A new language rebuilds all tabs so every text is translated.
      body: Stack(
        children: [
          Positioned.fill(child: tabs()),
          // "You're offline" pill, just above the floating bar.
          Positioned(
            left: 0,
            right: 0,
            bottom: MediaQuery.paddingOf(context).bottom + 14,
            child: const Center(child: OfflinePill()),
          ),
        ],
      ),
      floatingActionButton:
          NewRequestButton(onPressed: openPlus, selling: tab == 1),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
      bottomNavigationBar:
          AppBottomBar(selectedIndex: tab, onSelect: selectTab),
    );
  }

  Widget tabs() {
    return ValueListenableBuilder<String>(
        valueListenable: AppSettings.language,
        builder: (context, language, _) => KeyedSubtree(
          key: ValueKey(language),
          child: IndexedStack(
            index: tab,
            children: [
              // Tapping my profile bar on the Requests tab opens the Profile tab.
              OpenRequestsScreen(
                  onOpenProfile: () => selectTab(3),
                  reloadSignal: requestsReload),
              MarketplaceScreen(reloadSignal: marketplaceReload),
              const StudentSpaceScreen(),
              const EditMyProfileScreen(),
            ],
          ),
        ),
    );
  }
}

// ---------------- Requests tab: browse + create requests ----------------

class OpenRequestsScreen extends StatefulWidget {
  final VoidCallback? onOpenProfile;
  final ValueListenable<int>? reloadSignal;
  const OpenRequestsScreen({super.key, this.onOpenProfile, this.reloadSignal});
  @override
  State<OpenRequestsScreen> createState() => _OpenRequestsScreenState();
}

class _OpenRequestsScreenState extends State<OpenRequestsScreen>
    with WidgetsBindingObserver {
  List<Map<String, dynamic>> requests = []; // other people's open requests
  List<Map<String, dynamic>> myRequests = []; // I created it or I matched it
  Set<String> ratedIds = {}; // requests I already rated
  List<Map<String, dynamic>> suggestions = []; // suggested matches for me
  Map<String, dynamic>? recentAlert; // emergency alert of the last 3 days
  String? hiddenAlertId; // the alert I closed
  String? respondingTo; // suggestion being accepted / declined
  String? matchingId; // request being matched (the button is locked meanwhile)
  Map<String, Map<String, dynamic>> profiles = {};
  bool loading = true;

  // The wilaya of the person who posted the request ('' if unknown).
  String creatorWilaya(Map<String, dynamic> r) {
    final w = (profiles[r['creator_id']]?['wilaya'] ?? '').toString().trim();
    return w == 'OTHER' ? '' : w;
  }

  // Live updates: any change in transaction_requests reloads both lists.
  RealtimeChannel? requestsChannel;
  Timer? reloadTimer;
  // While offline: try again every 20 seconds.
  Timer? offlineRetry;
  // While the app is in the background, live changes don't reload anything:
  // coming back reloads once.
  bool appVisible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    loadRequests();
    offlineRetry = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted && appVisible && Offline.isOffline.value) {
        loadRequests(quiet: true);
      }
    });
    widget.reloadSignal?.addListener(reloadFromSignal);
    // An emergency alert arrived while the app is open: show the banner.
    onEmergencyAlertReceived = () => reloadSoon();
    requestsChannel = supabase
        .channel('home-requests')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'transaction_requests',
          callback: (_) => reloadSoon(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'match_suggestions',
          callback: (_) => reloadSoon(),
        )
        .subscribe();
  }

  // Several changes often come together (match + status, or many students
  // posting at the same time). Wait a little and reload once.
  void reloadSoon() {
    if (!appVisible) return; // done when the app comes back
    reloadTimer?.cancel();
    reloadTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) loadRequests(quiet: true);
    });
  }

  // Coming back to the app: reload, in case we missed a change while away.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      appVisible = true;
      reloadSoon();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      appVisible = false;
      reloadTimer?.cancel();
    }
  }

  void reloadFromSignal() => loadRequests(quiet: true);

  @override
  void dispose() {
    widget.reloadSignal?.removeListener(reloadFromSignal);
    WidgetsBinding.instance.removeObserver(this);
    onEmergencyAlertReceived = null;
    reloadTimer?.cancel();
    offlineRetry?.cancel();
    final channel = requestsChannel;
    if (channel != null) supabase.removeChannel(channel);
    super.dispose();
  }

  // quiet = no spinner (used by live updates, so the list does not flash).
  Future<void> loadRequests({bool quiet = false}) async {
    if (!quiet) setState(() => loading = true);
    try {
      final myId = supabase.auth.currentUser!.id;
      // Everything that doesn't depend on another answer is asked AT THE SAME
      // TIME (one wait instead of seven). Only the two lists can fail; the
      // other helpers handle their own errors.
      final results = await Future.wait<dynamic>([
        supabase
            .from('transaction_requests')
            .select()
            .eq('status', 'OPEN')
            .neq('creator_id', myId)
            .isFilter('archived_at', null)
            .order('created_at', ascending: false)
            .limit(200),
        supabase
            .from('transaction_requests')
            .select()
            .or('creator_id.eq.$myId,matched_with_id.eq.$myId')
            .isFilter('archived_at', null)
            .order('updated_at', ascending: false)
            .limit(200),
        fetchHiddenUserIds(), // people I blocked or who blocked me
        loadRequestExpiryHours(),
        loadMySuggestions(),
        fetchMyRatedRequestIds(),
        loadRecentAlert(),
      ]);
      final hidden = results[2] as Set<String>;
      // An expired request leaves the open list at once (the database job
      // cancels it within 15 minutes).
      final loaded = List<Map<String, dynamic>>.from(results[0] as List)
          .where((r) => !hidden.contains(r['creator_id']))
          .where((r) => !requestIsExpired(r))
          .toList();
      final mine = List<Map<String, dynamic>>.from(results[1] as List);
      final loadedSuggestions = results[4] as List<Map<String, dynamic>>;
      final rated = results[5] as Set<String>;
      final alert = results[6] as Map<String, dynamic>?;
      // My own profile is loaded too, for the profile bar at the top.
      final loadedProfiles = await fetchPublicProfiles([
        myId,
        ...loaded.map((r) => r['creator_id'] as String?),
        ...mine.map((r) => otherPartyId(r, myId)),
        ...loadedSuggestions.map((x) => x['other_user_id']?.toString()),
      ]);
      if (!mounted) return;
      setState(() {
        requests = loaded;
        myRequests = mine;
        suggestions = loadedSuggestions;
        ratedIds = rated;
        recentAlert = alert;
        profiles = loadedProfiles;
        loading = false;
      });
      Offline.markOnline();
      // A copy for opening the app without internet.
      Offline.save('requests', {
        'requests': loaded,
        'mine': mine,
        'profiles': loadedProfiles,
      });
    } catch (e) {
      if (!mounted) return;
      if (Offline.isNetworkError(e)) {
        Offline.noteError(e);
        // No internet: show the last saved lists (if nothing is shown yet).
        if (requests.isEmpty && myRequests.isEmpty) {
          final saved = await Offline.load('requests');
          if (!mounted) return;
          if (saved is Map) {
            setState(() {
              requests = offlineList(saved['requests']);
              myRequests = offlineList(saved['mine']);
              profiles = offlineMapOfMaps(saved['profiles']);
            });
          }
        }
        setState(() => loading = false);
        return;
      }
      setState(() => loading = false);
      if (!quiet) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e))),
        );
      }
    }
  }

  // My suggested matches ([] if they can't be loaded).
  Future<List<Map<String, dynamic>>> loadMySuggestions() async {
    try {
      return List<Map<String, dynamic>>.from(
          await supabase.rpc('my_match_suggestions') as List);
    } catch (e) {
      debugPrint('Could not load suggestions: $e');
      return [];
    }
  }

  Future<void> matchWithRequest(Map<String, dynamic> r) async {
    final String requestId = r['id'].toString();
    if (matchingId != null) return;
    // Matching opens a real exchange with this person: ask first.
    final creator = profiles[r['creator_id']];
    final name = creator == null ? tr('this student') : publicDisplayName(creator);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Match with {name}?', {'name': name})),
        content: Text(tr(
            '{request}. A chat opens with this student. Only exchange money when you both agree.',
            {'request': requestHeadline(r)})),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Match')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => matchingId = requestId);
    try {
      await supabase.rpc('match_request', params: {'p_request_id': requestId});
      loadRequests();
      if (mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => ChatScreen(requestId: requestId)),
        );
      }
    } catch (e) {
      // Maybe someone else matched it first: refresh the list.
      loadRequests(quiet: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e))),
        );
      }
    } finally {
      if (mounted) setState(() => matchingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const AppWordmark(size: 26),
        actions: [
          const NotificationBell(),
          IconButton(
            icon: const AppIcon(
                name: 'rates',
                fallback: Icons.currency_exchange,
                size: 22,
                circle: true),
            tooltip: tr('Exchange rates'),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ExchangeRatesScreen()),
              );
            },
          ),
        ],
      ),
      body: Column(
        children: [
          MyProfileBar(
            profile: profiles[supabase.auth.currentUser!.id],
            loading: loading,
            onTap: () => widget.onOpenProfile?.call(),
          ),
          Expanded(child: requestList()),
        ],
      ),
    );
  }

  // Small section title ("My requests", "Open requests").
  Widget sectionHeader(String text) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 4),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }

  Widget emptyLine(String text) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
      child: Text(
        text,
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }

  // Rows with a thin divider between them (none after the last one).
  List<Widget> withDividers(List<Widget> rows) => [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const RequestRowDivider(),
          rows[i],
        ],
      ];

  // "New requests (9)": the title with the number in green.
  Widget newRequestsHeader(int count) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 4),
      child: Text.rich(
        TextSpan(
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w800,
              ),
          children: [
            TextSpan(text: tr('New requests')),
            const TextSpan(text: ' '),
            TextSpan(
              text: '($count)',
              style: const TextStyle(
                  color: AppColors.success, fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }

  // One scrolling page: posters, NEW requests (on top), suggestions, mine.
  // The alert and the posters stay still at the top; only the requests scroll.
  Widget requestList() {
    return Column(
      children: [
        if (recentAlert != null && recentAlert!['id'] != hiddenAlertId)
          AlertBanner(
            alert: recentAlert!,
            onClose: () =>
                setState(() => hiddenAlertId = recentAlert!['id']?.toString()),
          ),
        const PosterCarousel(),
        Expanded(child: scrollingRequests()),
      ],
    );
  }

  Widget scrollingRequests() {
    return RefreshIndicator(
      onRefresh: loadRequests,
      child: ListView(
        // Room at the bottom so the floating bar and the + never cover the
        // last row (the bar's height is in the bottom padding).
        padding: EdgeInsetsDirectional.only(
            bottom: MediaQuery.paddingOf(context).bottom + 40),
        children: [
          if (loading)
            const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            newRequestsHeader(requests.length),
            if (requests.isEmpty)
              emptyLine(tr('No open requests right now.'))
            else
              ...withDividers([
                for (final r in requests) openRequestRow(r),
              ]),
            if (suggestions.isNotEmpty) ...[
              sectionHeader(tr('Suggested matches')),
              for (final x in suggestions) suggestionCard(x),
            ],
            sectionHeader(tr('My requests')),
            if (myRequests.isEmpty)
              emptyLine(tr('You have no requests yet.'))
            else
              ...withDividers([
                for (final r in myRequests)
                  myRequestRow(context, r, profiles,
                      ratedIds: ratedIds,
                      onChanged: () => loadRequests(quiet: true)),
              ]),
          ],
        ],
      ),
    );
  }

  // Accept or decline a suggested match. Both must accept.
  Future<void> respondToSuggestion(String id, bool accept) async {
    setState(() => respondingTo = id);
    try {
      final matched = await supabase.rpc('respond_match_suggestion',
          params: {'p_id': id, 'p_accept': accept});
      await loadRequests(quiet: true);
      if (!mounted) return;
      if (matched != null) {
        Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => ChatScreen(requestId: matched.toString())));
      } else {
        // After an accept, a suggestion that has disappeared from my list
        // was closed by the database (a request is no longer open, or a block).
        final gone = accept && !suggestions.any((x) => x['id'].toString() == id);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(gone
                ? tr('This match is no longer available.')
                : accept
                    ? tr('Accepted. Waiting for the other student.')
                    : tr('Suggestion declined.'))));
      }
    } catch (e) {
      await loadRequests(quiet: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e))),
        );
      }
    } finally {
      if (mounted) setState(() => respondingTo = null);
    }
  }

  Widget suggestionCard(Map<String, dynamic> x) {
    final id = x['id'].toString();
    final other = profiles[x['other_user_id']?.toString()];
    final busy = respondingTo == id;
    final iAccepted = x['i_accepted'] == true;
    final expires = DateTime.tryParse('${x['expires_at']}')?.toLocal();
    final hoursLeft =
        expires?.difference(DateTime.now()).inHours;
    return Card(
      margin: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('A match is available. Accept or decline'),
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            RequestRow(
              person: other,
              // Only the wilaya: rating and completed count are on the profile.
              subtitle: validWilaya(other?['wilaya']) ?? '',
              amount: formatAmount(x['amount'], x['currency']),
              status: tr('Your request: {type}', {'type': typeLabel(x['my_type'])}),
            ),
            if (hoursLeft != null)
              Text(tr('Expires in {hours} h', {'hours': hoursLeft < 0 ? 0 : hoursLeft}),
                  style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 8),
            if (iAccepted)
              Text(tr('You accepted. Waiting for the other student.'))
            else
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: busy ? null : () => respondToSuggestion(id, false),
                    child: Text(tr('Decline')),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: busy ? null : () => respondToSuggestion(id, true),
                    child: Text(tr('Accept')),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget openRequestRow(Map<String, dynamic> r) {
    final creator = profiles[r['creator_id']];
    final busy = matchingId == r['id'].toString();
    return RequestRow(
      person: creator,
      // "Anyone to receive 30 USD" right under the name.
      headline: requestHeadline(r),
      // Only the wilaya: rating and completed count are on the profile.
      subtitle: creatorWilaya(r),
      action: SmallRowButton(
        label: busy ? '...' : tr('Match'),
        onPressed: matchingId != null ? null : () => matchWithRequest(r),
      ),
      // Not matched yet, so no chat: show who created it.
      onTap: creator == null
          ? null
          : () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      UserProfileScreen(userId: creator['id'].toString()),
                ),
              ),
    );
  }
}
