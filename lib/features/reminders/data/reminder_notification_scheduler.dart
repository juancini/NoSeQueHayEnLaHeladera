import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../groceries/domain/entities/product.dart';
import '../../groceries/domain/repositories/grocery_repository.dart';
import '../domain/entities/reminder_schedule.dart';
import '../domain/repositories/reminder_repository.dart';
import 'reminder_notification_planner.dart';

class ReminderNotificationScheduler {
  ReminderNotificationScheduler({
    required GroceryRepository groceryRepository,
    required ReminderRepository reminderRepository,
    FlutterLocalNotificationsPlugin? plugin,
    ReminderNotificationPlanner? planner,
  })  : _groceryRepository = groceryRepository,
        _reminderRepository = reminderRepository,
        _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
        _planner = planner ?? ReminderNotificationPlanner();

  static const _payloadPrefix = 'grocery-reminder:';
  static const _channelId = 'grocery_reminders';

  final GroceryRepository _groceryRepository;
  final ReminderRepository _reminderRepository;
  final FlutterLocalNotificationsPlugin _plugin;
  final ReminderNotificationPlanner _planner;

  StreamSubscription<List<Product>>? _productsSubscription;
  StreamSubscription<List<ReminderSchedule>>? _remindersSubscription;
  List<Product>? _products;
  List<ReminderSchedule>? _reminders;
  tz.Location? _location;
  Future<void>? _initialization;
  bool _isRefreshing = false;
  bool _refreshAgain = false;
  bool _disposed = false;
  String? _productsSignature;
  String? _remindersSignature;

  Future<void> start() async {
    await _ensureInitialized();
    if (_disposed) return;
    _productsSubscription ??= _groceryRepository.watchHouseholdProducts().listen(
      (products) {
        final signature = _productSignature(products);
        if (signature == _productsSignature) return;
        _productsSignature = signature;
        _products = products;
        unawaited(_refreshFromStream());
      },
      onError: _reportError,
    );
    _remindersSubscription ??= _reminderRepository.watchReminders().listen(
      (reminders) {
        final signature = _reminderSignature(reminders);
        if (signature == _remindersSignature) return;
        _remindersSignature = signature;
        _reminders = reminders;
        unawaited(_refreshFromStream());
      },
      onError: _reportError,
    );
  }

  Future<void> _refreshFromStream() async {
    try {
      await _queueRefresh();
    } catch (error, stackTrace) {
      _reportError(error, stackTrace);
    }
  }

  Future<bool> requestPermission() async {
    await _ensureInitialized();
    if (defaultTargetPlatform == TargetPlatform.android) {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final granted = await android?.requestNotificationsPermission();
      return granted ?? await android?.areNotificationsEnabled() ?? false;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final ios = _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      return await ios?.requestPermissions(
            alert: true,
            sound: true,
            badge: false,
          ) ??
          false;
    }
    return true;
  }

  Future<void> refreshNow() async {
    await _ensureInitialized();
    _products ??= await _groceryRepository.watchHouseholdProducts().first;
    _reminders ??= await _reminderRepository.watchReminders().first;
    await _queueRefresh();
  }

  Future<void> _ensureInitialized() {
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    tz_data.initializeTimeZones();
    final timeZoneName = (await FlutterTimezone.getLocalTimezone()).identifier;
    _location = tz.getLocation(timeZoneName);
    tz.setLocalLocation(_location!);
    final initialized = await _plugin.initialize(
      const InitializationSettings(
        // Android only draws its shape: the icon of the app would be a square.
        android: AndroidInitializationSettings('ic_notification'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestSoundPermission: false,
          requestBadgePermission: false,
        ),
      ),
    );
    if (initialized != true) {
      throw StateError('No se pudo inicializar el servicio de notificaciones');
    }
  }

  Future<void> _queueRefresh() async {
    if (_disposed) return;
    if (_isRefreshing) {
      _refreshAgain = true;
      return;
    }
    _isRefreshing = true;
    try {
      do {
        _refreshAgain = false;
        final products = _products;
        final reminders = _reminders;
        final location = _location;
        if (products != null && reminders != null && location != null) {
          await _schedule(products, reminders, location);
        }
      } while (_refreshAgain && !_disposed);
    } finally {
      _isRefreshing = false;
    }
  }

  Future<void> _schedule(
    List<Product> products,
    List<ReminderSchedule> reminders,
    tz.Location location,
  ) async {
    final pending = await _plugin.pendingNotificationRequests();
    for (final request in pending) {
      if (request.payload?.startsWith(_payloadPrefix) ?? false) {
        await _plugin.cancel(request.id);
      }
    }
    if (reminders.isNotEmpty && !await _notificationsEnabled()) {
      throw StateError(
        'Las notificaciones están desactivadas para esta aplicación.',
      );
    }
    final occurrences = _planner.plan(
      reminders: reminders,
      products: products,
      now: DateTime.now(),
      location: location,
    );
    for (final occurrence in occurrences) {
      await _plugin.zonedSchedule(
        occurrence.id,
        occurrence.title,
        occurrence.body,
        occurrence.scheduledAt,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            'Recordatorios de compras',
            channelDescription: 'Avisos de productos que faltan en casa',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: '$_payloadPrefix${occurrence.scheduleId}',
      );
    }
  }

  Future<bool> _notificationsEnabled() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      final enabled = await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.areNotificationsEnabled();
      return enabled ?? false;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final permissions = await _plugin
          .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin>()
          ?.checkPermissions();
      return permissions?.isEnabled == true ||
          permissions?.isProvisionalEnabled == true;
    }
    return true;
  }

  String _productSignature(List<Product> products) => products
      .map((product) => [
            product.id,
            product.name,
            product.lastsDays,
            product.lastBoughtAt,
            product.lastEmptiedAt,
          ].join(':'))
      .join('|');

  String _reminderSignature(List<ReminderSchedule> reminders) => reminders
      .map((reminder) =>
          '${reminder.id}:${reminder.weekdays}:${reminder.hour}:${reminder.minute}')
      .join('|');

  void _reportError(Object error, [StackTrace? stackTrace]) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'reminder notifications',
      ),
    );
  }

  Future<void> dispose() async {
    _disposed = true;
    await _productsSubscription?.cancel();
    await _remindersSubscription?.cancel();
  }
}
