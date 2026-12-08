import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/household/domain/entities/household_invite.dart';
import '../features/household/presentation/pages/household_page.dart';
import '../features/groceries/presentation/pages/grocery_page.dart';
import '../features/groceries/presentation/widgets/kitchen_background.dart';
import '../features/reminders/data/reminder_notification_scheduler.dart';
import '../features/reminders/presentation/providers/reminder_providers.dart';

TextTheme _boldTextTheme(TextTheme theme) => TextTheme(
      displayLarge: theme.displayLarge?.copyWith(fontWeight: FontWeight.bold),
      displayMedium: theme.displayMedium?.copyWith(fontWeight: FontWeight.bold),
      displaySmall: theme.displaySmall?.copyWith(fontWeight: FontWeight.bold),
      headlineLarge: theme.headlineLarge?.copyWith(fontWeight: FontWeight.bold),
      headlineMedium:
          theme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
      headlineSmall: theme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
      titleLarge: theme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
      titleMedium: theme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
      titleSmall: theme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
      bodyLarge: theme.bodyLarge?.copyWith(fontWeight: FontWeight.bold),
      bodyMedium: theme.bodyMedium?.copyWith(fontWeight: FontWeight.bold),
      bodySmall: theme.bodySmall?.copyWith(fontWeight: FontWeight.bold),
      labelLarge: theme.labelLarge?.copyWith(fontWeight: FontWeight.bold),
      labelMedium: theme.labelMedium?.copyWith(fontWeight: FontWeight.bold),
      labelSmall: theme.labelSmall?.copyWith(fontWeight: FontWeight.bold),
    );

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
    });
  }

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
    const seedColor = Color(0xFF477A5B);
    final baseTheme = ThemeData(
      useMaterial3: true,
      fontFamily: 'ShortStack',
      colorScheme: ColorScheme.fromSeed(seedColor: seedColor),
      scaffoldBackgroundColor: Colors.transparent,
      extensions: const [KitchenPalette()],
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
      ),
    );
    final theme = baseTheme.copyWith(
      textTheme: _boldTextTheme(baseTheme.textTheme),
      primaryTextTheme: _boldTextTheme(baseTheme.primaryTextTheme),
    );
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'La heladera',
      debugShowCheckedModeBanner: false,
      theme: theme,
      builder: (context, child) => KitchenBackground(
        child: child ?? const SizedBox.shrink(),
      ),
      home: const GroceryPage(),
    );
  }
}
