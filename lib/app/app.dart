import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme/cafe_theme.dart';
import '../features/household/domain/entities/household_invite.dart';
import '../features/household/presentation/pages/household_page.dart';
import '../features/groceries/presentation/pages/grocery_page.dart';
import '../features/groceries/presentation/widgets/kitchen_background.dart';
import '../features/plans/presentation/providers/plan_providers.dart';
import '../features/reminders/data/reminder_notification_scheduler.dart';
import '../features/household/domain/entities/household.dart';
import '../features/household/presentation/providers/household_providers.dart';
import '../features/reminders/presentation/providers/reminder_providers.dart';
import '../features/sync/presentation/providers/sync_providers.dart';
import '../features/vault/presentation/providers/vault_providers.dart';

class HeladeraApp extends ConsumerStatefulWidget {
  const HeladeraApp({super.key});

  @override
  ConsumerState<HeladeraApp> createState() => _HeladeraAppState();
}

class _HeladeraAppState extends ConsumerState<HeladeraApp>
    with WidgetsBindingObserver {
  final _navigatorKey = GlobalKey<NavigatorState>();
  late final AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSubscription;
  ReminderNotificationScheduler? _reminderScheduler;
  String? _lastOpenedInvite;
  String? _pendingInvite;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refreshReminders(start: true));
    });
    ref.listenManual<AsyncValue<Household?>>(
      currentHouseholdProvider,
      (_, household) => _keepSyncing(household),
      fireImmediately: true,
    );
    _appLinks = AppLinks();
    _linkSubscription = _appLinks.uriLinkStream.listen(
      _handleIncomingLink,
      onError: (Object error, StackTrace stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'app links',
          ),
        );
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_openInitialLink());
      // The private lists of whoever is signed in, with or without a household.
      if (ref.read(vaultSyncProvider) case final vault?) {
        unawaited(vault.sync());
      }
      // Something may have been paid without the server finding out.
      if (ref.read(planPurchasesProvider) case final purchases?) {
        unawaited(purchases.start());
      }
    });
  }

  /// Sync is on whenever there is a household, also right after creating or
  /// joining one.
  void _keepSyncing(AsyncValue<Household?> household) => household.when(
        data: (current) {
          if (current == null && !ref.exists(autoSyncProvider)) return;
          unawaited(ref.read(autoSyncProvider).setHousehold(current?.id));
          if (ref.read(serverSyncProvider) case final server?) {
            unawaited(server.refresh());
          }
        },
        loading: () {},
        error: (_, __) {},
      );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshReminders());
    }
  }

  Future<void> _refreshReminders({bool start = false}) async {
    try {
      final ReminderNotificationScheduler activeScheduler =
          _reminderScheduler ??
              ref.read(reminderNotificationSchedulerProvider);
      _reminderScheduler = activeScheduler;
      if (start) {
        await activeScheduler.start();
      } else {
        await activeScheduler.refreshNow();
      }
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'reminder notifications',
        ),
      );
    }
  }

  Future<void> _openInitialLink() async {
    try {
      final uri = await _appLinks.getInitialLink();
      if (mounted && uri != null) _handleIncomingLink(uri);
      final pendingInvite = _pendingInvite;
      if (mounted && pendingInvite != null) {
        _handleIncomingLink(Uri.parse(pendingInvite));
      }
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'app links',
        ),
      );
    }
  }

  void _handleIncomingLink(Uri uri) {
    if (!HouseholdInvite.supportsUri(uri)) return;
    final payload = uri.toString();
    if (_lastOpenedInvite == payload) return;
    final navigator = _navigatorKey.currentState;
    if (navigator == null) {
      _pendingInvite = payload;
      return;
    }
    _lastOpenedInvite = payload;
    _pendingInvite = null;
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => HouseholdPage(invitePayload: payload),
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_linkSubscription?.cancel());
    unawaited(_reminderScheduler?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = buildCafeTheme().copyWith(
      extensions: const [KitchenPalette()],
    );
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'La heladera',
      debugShowCheckedModeBanner: false,
      theme: theme,
      // Computers scroll by dragging too.
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        dragDevices: PointerDeviceKind.values.toSet(),
      ),
      builder: (context, child) => KitchenBackground(
        child: child ?? const SizedBox.shrink(),
      ),
      home: const GroceryPage(),
    );
  }
}
