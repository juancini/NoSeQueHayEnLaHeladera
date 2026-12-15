import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:nsd/nsd.dart';

import '../../../core/database/app_database.dart';
import '../../groceries/data/drawing_image_storage.dart';
import 'discovered_sync_peer.dart';
import 'sync_data_store.dart';
import 'wifi_sync_peer.dart';

enum SyncPhase {
  idle,
  starting,
  searching,
  syncing,
  synced,
  discoveryUnavailable,
  error,
}

class SyncState {
  const SyncState({
    required this.phase,
    this.message,
    this.lastSyncedAt,
  });

  static const idle = SyncState(phase: SyncPhase.idle);

  final SyncPhase phase;
  final String? message;
  final DateTime? lastSyncedAt;
}

class SyncService extends WidgetsBindingObserver {
  SyncService(AppDatabase appDatabase, {DrawingImageStorage? imageStorage})
      : this._(appDatabase, imageStorage ?? DrawingImageStorage());

  SyncService._(this._appDatabase, this._imageStorage)
      : _store = SyncDataStore(_appDatabase, imageStorage: _imageStorage) {
    _syncClient = SyncClient(_store, _imageStorage);
    _host = SyncHost(_store, _imageStorage);
  }

  static const port = 47622;
  static const _serviceType = DiscoveredSyncPeer.serviceType;

  final AppDatabase _appDatabase;
  final SyncDataStore _store;
  final DrawingImageStorage _imageStorage;
  late final SyncClient _syncClient;
  late final SyncHost _host;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10);
  final _states = StreamController<SyncState>.broadcast();
  final Map<String, DiscoveredSyncPeer> _peers = {};
  final Map<String, Future<void>> _inFlight = {};
  final Map<String, Future<void>> _manualInFlight = {};

  HttpServer? _server;
  Registration? _registration;
  Discovery? _discovery;
  StreamSubscription<void>? _localChangesSubscription;
  Timer? _localChangeTimer;
  Future<void>? _startOperation;
  Future<void>? _discoveryStartOperation;
  int _generation = 0;
  int _discoveryGeneration = 0;
  String? _householdHash;
  String? _memberId;
  DateTime? _lastSyncedAt;
  SyncState _state = SyncState.idle;

  Stream<SyncState> get states => _states.stream;
  SyncState get state => _state;
  bool get isRunning => _server != null;

  /// Starts syncing for the current household. If it is already running, it
  /// looks for phones again, or restarts if the household changed.
  Future<void> start() {
    if (_startOperation != null) return _startOperation!;
    final operation =
        _start().catchError((Object error, StackTrace stackTrace) {
      stderr.writeln('Sync start failed: $error\n$stackTrace');
      _publish(
        SyncPhase.error,
        'No se pudo iniciar la sincronización. '
        'Se vuelve a intentar sola en un momento.',
      );
      Error.throwWithStackTrace(error, stackTrace);
    });
    _startOperation = operation;
    return operation.whenComplete(() => _startOperation = null);
  }

  Future<void> _start() async {
    if (_server != null) {
      final householdId = await _store.householdId;
      if (householdId != null &&
          SyncSignature.householdHash(householdId) == _householdHash &&
          await _appDatabase.readLocalState('member_id') == _memberId) {
        await refreshDiscovery();
        return;
      }
      await stop();
    }
    final generation = ++_generation;
    _publish(SyncPhase.starting);
    final householdId = await _store.householdId;
    final memberId = await _appDatabase.readLocalState('member_id');
    if (householdId == null || memberId == null) {
      throw StateError(
          'Creá o uníte a un hogar antes de activar la sincronización');
    }
    if (generation != _generation) return;
    _householdHash = SyncSignature.householdHash(householdId);
    _memberId = memberId;
    final lastSyncedAt =
        int.tryParse(await _appDatabase.readLocalState('last_sync_at') ?? '');
    _lastSyncedAt = lastSyncedAt == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(lastSyncedAt, isUtc: true)
            .toLocal();
    final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    if (generation != _generation) {
      await server.close(force: true);
      return;
    }
    _server = server;
    server.listen(
      (request) => unawaited(_handleRequest(request)),
      onError: (Object error, StackTrace stackTrace) {
        stderr.writeln('Sync server error: $error\n$stackTrace');
        _publish(SyncPhase.error, 'Error en el servidor local: $error');
      },
    );
    WidgetsBinding.instance.addObserver(this);
    _localChangesSubscription = _appDatabase.localChanges.listen((_) {
      _localChangeTimer?.cancel();
      _localChangeTimer = Timer(
        const Duration(milliseconds: 700),
        () => unawaited(_syncKnownPeers()),
      );
    });
    await _startDiscovery();
  }

  Future<void> stop() async {
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    _localChangeTimer?.cancel();
    _localChangeTimer = null;
    await _localChangesSubscription?.cancel();
    _localChangesSubscription = null;
    Object? cleanupError;
    try {
      await _stopDiscovery();
    } catch (error) {
      cleanupError = error;
    }
    final registration = _registration;
    _registration = null;
    if (registration != null) {
      try {
        await unregister(registration);
      } catch (error) {
        cleanupError ??= error;
      }
    }
    try {
      await _server?.close(force: true);
    } catch (error) {
      cleanupError ??= error;
    }
    _server = null;
    _householdHash = null;
    _memberId = null;
    _peers.clear();
    _inFlight.clear();
    _manualInFlight.clear();
    _host.reset();
    _publish(SyncPhase.idle);
    if (cleanupError != null) {
      throw StateError(
        'No se pudo cerrar toda la sincronización: $cleanupError',
      );
    }
  }

  Future<void> dispose() async {
    Object? cleanupError;
    try {
      await stop();
    } catch (error) {
      cleanupError = error;
    }
    _client.close(force: true);
    await _states.close();
    if (cleanupError != null) {
      throw StateError(
          'No se pudo cerrar el servicio de sincronización: $cleanupError');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_resume());
    } else if (state == AppLifecycleState.paused) {
      unawaited(_pauseDiscovery());
    }
  }

  /// The system can close the server while the app is in the background.
  Future<void> _resume() async {
    if (_server == null) return;
    if (await _isServerReachable()) {
      await refreshDiscovery();
      return;
    }
    try {
      await stop();
      await start();
    } catch (error, stackTrace) {
      stderr.writeln('Sync restart failed: $error\n$stackTrace');
      _publish(
        SyncPhase.error,
        'No se pudo reanudar la sincronización. '
        'Se vuelve a intentar sola en un momento.',
      );
    }
  }

  Future<bool> _isServerReachable() async {
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(seconds: 2),
      );
      socket.destroy();
      return true;
    } on SocketException {
      return false;
    }
  }

  Future<void> refreshDiscovery() async {
    if (_server == null) return;
    if (_discovery == null || _registration == null) {
      await _startDiscovery();
    } else {
      _publish(SyncPhase.searching, 'Buscando teléfonos del hogar…');
      await _syncKnownPeers();
    }
  }

  Future<void> syncNow() async {
    if (_server == null) {
      throw StateError('La sincronización todavía no está lista');
    }
    if (_discovery == null || _registration == null) await refreshDiscovery();
    if (_peers.isEmpty) {
      if (_state.phase != SyncPhase.discoveryUnavailable) {
        _publish(
          SyncPhase.searching,
          'Todavía no se encontraron otros teléfonos del hogar.',
        );
      }
      return;
    }
    await _syncKnownPeers();
  }

  Future<void> _startDiscovery() {
    if (_server == null || (_discovery != null && _registration != null)) {
      return Future.value();
    }
    if (_discoveryStartOperation != null) return _discoveryStartOperation!;
    final operation = _startDiscoveryInternal();
    _discoveryStartOperation = operation;
    return operation.whenComplete(() => _discoveryStartOperation = null);
  }

  Future<void> _startDiscoveryInternal() async {
    if (_server == null) return;
    final generation = _discoveryGeneration;
    _publish(SyncPhase.searching, 'Buscando teléfonos del hogar…');
    String? registrationError;
    try {
      final memberId = _memberId!;
      if (_registration == null) {
        final registration = await register(
          Service(
            name: 'helh-${memberId.replaceAll('-', '').substring(0, 8)}',
            type: _serviceType,
            port: port,
            txt: {
              'v': Uint8List.fromList(utf8.encode('${WifiSyncPeer.protocolVersion}')),
              'hh': Uint8List.fromList(utf8.encode(_householdHash!)),
              'mid': Uint8List.fromList(utf8.encode(memberId)),
            },
          ),
        );
        if (generation != _discoveryGeneration) {
          await unregister(registration);
          return;
        }
        _registration = registration;
      }
    } catch (error) {
      registrationError = error.toString();
    }

    if (generation != _discoveryGeneration || _server == null) return;

    try {
      if (_discovery == null) {
        final discovery = await startDiscovery(
          _serviceType,
          ipLookupType: IpLookupType.any,
        );
        if (generation != _discoveryGeneration) {
          await stopDiscovery(discovery);
          return;
        }
        _discovery = discovery;
        discovery.addServiceListener(_handleDiscoveredService);
        for (final service in discovery.services) {
          _handleDiscoveredService(service, ServiceStatus.found);
        }
      }
      if (registrationError != null) {
        _publish(
          SyncPhase.discoveryUnavailable,
          'No se pudo anunciar este teléfono para la búsqueda automática: '
          '$registrationError. Podés sincronizar desde las opciones manuales.',
        );
      } else {
        _publish(SyncPhase.searching, 'Buscando teléfonos del hogar…');
      }
    } catch (error) {
      _publish(
        SyncPhase.discoveryUnavailable,
        'No se pudo iniciar la búsqueda automática: $error. '
        'Podés sincronizar desde las opciones manuales.',
      );
    }
  }

  Future<void> _stopDiscovery() async {
    _discoveryGeneration++;
    final discovery = _discovery;
    _discovery = null;
    try {
      if (discovery != null) {
        discovery.removeServiceListener(_handleDiscoveredService);
        await stopDiscovery(discovery);
      }
    } finally {
      _peers.clear();
    }
  }

  Future<void> _pauseDiscovery() async {
    try {
      await _stopDiscovery();
      if (_server != null) {
        _publish(
          SyncPhase.searching,
          'La búsqueda se reanudará al volver a la app.',
        );
      }
    } catch (error) {
      _publish(
        SyncPhase.discoveryUnavailable,
        'No se pudo pausar la búsqueda local: $error',
      );
    }
  }

  void _handleDiscoveredService(Service service, ServiceStatus status) {
    final householdHash = _householdHash;
    final localMemberId = _memberId;
    if (householdHash == null || localMemberId == null) return;
    final peer = DiscoveredSyncPeer.parse(
      service,
      householdHash: householdHash,
      localMemberId: localMemberId,
    );
    if (peer == null) return;
    if (status == ServiceStatus.lost) {
      _peers.remove(peer.memberId);
      return;
    }
    _peers[peer.memberId] = peer;
    unawaited(_syncPeer(peer));
  }

  Future<void> _syncKnownPeers() async {
    await Future.wait(_peers.values.map(_syncPeer));
  }

  Future<void> _syncPeer(DiscoveredSyncPeer peer) async {
    final existing = _inFlight[peer.memberId];
    if (existing != null) return existing;
    final operation = _syncPeerWithRetry(peer);
    _inFlight[peer.memberId] = operation;
    try {
      await operation;
    } finally {
      if (identical(_inFlight[peer.memberId], operation)) {
        _inFlight.remove(peer.memberId);
      }
    }
  }

  Future<void> _syncPeerWithRetry(DiscoveredSyncPeer peer) async {
    Object? lastError;
    final generation = _generation;
    for (var attempt = 0; attempt < 4; attempt++) {
      final currentPeer = _peers[peer.memberId] ?? peer;
      var hasTransientFailure = false;
      for (var endpointIndex = 0;
          endpointIndex < currentPeer.endpoints.length;
          endpointIndex++) {
        if (generation != _generation || !_peers.containsKey(peer.memberId)) {
          return;
        }
        try {
          await _performSync(
            currentPeer.endpoints[endpointIndex],
            expectedPeerId: peer.memberId,
            generation: generation,
          );
          return;
        } catch (error) {
          lastError = error;
          if (WifiSyncPeer.isRetryable(error)) {
            hasTransientFailure = true;
          } else if (endpointIndex == currentPeer.endpoints.length - 1) {
            _publish(SyncPhase.error, 'No se pudo sincronizar: $error');
            return;
          }
        }
      }
      if (!hasTransientFailure) {
        _publish(SyncPhase.error, 'No se pudo sincronizar: $lastError');
        return;
      }
      if (attempt < 3 && _peers.containsKey(peer.memberId)) {
        await Future<void>.delayed(Duration(seconds: 1 << attempt));
      } else {
        break;
      }
    }
    _publish(
      SyncPhase.error,
      'No se pudo conectar con un teléfono del hogar: $lastError',
    );
  }

  Future<void> syncWith(Uri peer) async {
    for (final discoveredPeer in _peers.values) {
      if (discoveredPeer.endpoints.any(
        (endpoint) => endpoint.host == peer.host && endpoint.port == peer.port,
      )) {
        return _syncPeer(discoveredPeer);
      }
    }
    final key = '${peer.host}:${peer.port}';
    final existing = _manualInFlight[key];
    if (existing != null) return existing;
    final operation = _performSync(peer);
    _manualInFlight[key] = operation;
    try {
      await operation;
    } finally {
      if (identical(_manualInFlight[key], operation)) {
        _manualInFlight.remove(key);
      }
    }
  }

  Future<void> _performSync(
    Uri peer, {
    String? expectedPeerId,
    int? generation,
  }) async {
    final syncGeneration = generation ?? _generation;
    if (peer.scheme != 'http' || peer.host.isEmpty) {
      throw ArgumentError.value(
        peer,
        'peer',
        'Use an HTTP address on the local network',
      );
    }
    _publish(SyncPhase.syncing, 'Sincronizando…');
    try {
      await _exchangeWith(
        peer,
        expectedPeerId: expectedPeerId,
        generation: syncGeneration,
      );
      if (syncGeneration != _generation) return;
      _lastSyncedAt = DateTime.now();
      _publish(SyncPhase.synced, 'Lista sincronizada');
    } catch (error) {
      if (syncGeneration != _generation) return;
      _publish(SyncPhase.error, 'No se pudo sincronizar: $error');
      rethrow;
    }
  }

  Future<void> _exchangeWith(
    Uri peer, {
    String? expectedPeerId,
    required int generation,
  }) async {
    final householdId = await _store.householdId;
    final secretValue = await _appDatabase.readLocalState('household_secret');
    final memberId = await _appDatabase.readLocalState('member_id');
    if (householdId == null || secretValue == null || memberId == null) {
      throw StateError('Creá o uníte a un hogar antes de sincronizar');
    }
    await _syncClient.syncWith(
      WifiSyncPeer(
        client: _client,
        address: peer.hasPort ? peer : peer.replace(port: port),
        signature: SyncSignature(secretValue),
        householdHash: SyncSignature.householdHash(householdId),
        memberId: memberId,
        expectedId: expectedPeerId,
      ),
      address: peer.host,
      isCurrent: () => generation == _generation,
    );
  }

  static final _imagePath = RegExp(r'^/sync/images/([0-9a-f]{64})$');

  /// Answers another phone that is syncing with this one.
  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    try {
      final imageHash = _imagePath.firstMatch(request.uri.path)?.group(1);
      switch ((request.method, request.uri.path)) {
        case ('POST', '/sync/verify'):
          final (identity, data) = await _readSigned(request);
          final nonce = data['nonce'];
          if (nonce is! String || nonce.length < 32 || nonce.length > 128) {
            throw const FormatException('Invalid sync verification request');
          }
          await _answerWithData(response, identity, {
            'nonce': nonce,
            'protocol_version': WifiSyncPeer.protocolVersion,
          });
        case ('POST', '/sync/manifest'):
          final (identity, data) = await _readSigned(request);
          await _answerWithData(
            response,
            identity,
            await _host.negotiate(identity.memberId, data),
          );
        case ('POST', '/sync'):
          final (identity, data) = await _readSigned(request);
          await _answerWithData(
            response,
            identity,
            await _host.exchange(identity.memberId, data),
          );
          _lastSyncedAt = DateTime.now();
          _publish(SyncPhase.synced, 'Lista sincronizada');
        case ('POST', _) when imageHash != null:
          final bytes =
              await WifiSyncPeer.readBytes(request, WifiSyncPeer.maxImageBytes);
          final identity = await _authenticate(request, bytes);
          await _host.receiveImage(identity.memberId, imageHash, bytes);
          await _answer(response, identity, const [], ContentType.binary);
        case ('GET', _) when imageHash != null:
          final identity = await _authenticate(request, const []);
          final bytes = await _host.imageFor(identity.memberId, imageHash);
          if (bytes == null) {
            await _refuse(response, HttpStatus.notFound);
          } else {
            await _answer(
              response,
              identity,
              bytes,
              WifiSyncPeer.imageContentType(bytes),
            );
          }
        default:
          await _refuse(response, HttpStatus.notFound);
      }
    } on BodyTooLargeException {
      await _refuse(response, HttpStatus.requestEntityTooLarge);
    } on SyncAuthenticationException {
      await _refuse(response, HttpStatus.unauthorized);
    } on SyncInterruptedException {
      await _refuse(response, HttpStatus.serviceUnavailable);
    } on FormatException catch (error) {
      await _refuse(response, HttpStatus.badRequest, error.message);
    } catch (error, stackTrace) {
      stderr.writeln('Sync request failed: $error\n$stackTrace');
      await _refuse(response, HttpStatus.internalServerError);
    }
  }

  Future<(_Identity, Map<String, Object?>)> _readSigned(
    HttpRequest request,
  ) async {
    final body =
        await WifiSyncPeer.readBytes(request, WifiSyncPeer.maxBodyBytes);
    final identity = await _authenticate(request, body);
    final data = jsonDecode(utf8.decode(body));
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid sync request');
    }
    if (data['member_id'] != identity.memberId ||
        data['household_hash'] != identity.householdHash) {
      throw const SyncAuthenticationException();
    }
    return (identity, data);
  }

  Future<_Identity> _authenticate(HttpRequest request, List<int> body) async {
    final householdId = await _store.householdId;
    final secret = await _appDatabase.readLocalState('household_secret');
    final memberId = request.headers.value('X-Member');
    final timestamp = request.headers.value('X-Time');
    final signature = request.headers.value('X-Signature');
    if (householdId == null ||
        secret == null ||
        memberId == null ||
        memberId.isEmpty ||
        memberId.length > 128 ||
        timestamp == null ||
        signature == null) {
      throw const SyncAuthenticationException();
    }
    final identity = _Identity(
      memberId,
      SyncSignature.householdHash(householdId),
      SyncSignature(secret),
    );
    if (request.headers.value('X-Household') != identity.householdHash ||
        !identity.signature.verify(timestamp, body, signature)) {
      throw const SyncAuthenticationException();
    }
    return identity;
  }

  Future<void> _answerWithData(
    HttpResponse response,
    _Identity identity,
    Map<String, Object?> data,
  ) async {
    final memberId = await _appDatabase.readLocalState('member_id');
    if (memberId == null) throw StateError('Missing local member identity');
    final body = utf8.encode(
      jsonEncode({
        ...data,
        'member_id': memberId,
        'household_hash': identity.householdHash,
      }),
    );
    await _answer(response, identity, body, ContentType.json);
  }

  Future<void> _answer(
    HttpResponse response,
    _Identity identity,
    List<int> body,
    ContentType contentType,
  ) async {
    final timestamp = SyncSignature.now();
    response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = contentType
      ..headers.set('X-Household', identity.householdHash)
      ..headers.set('X-Time', timestamp)
      ..headers.set('X-Signature', identity.signature.sign(timestamp, body))
      ..add(body);
    await response.close();
  }

  Future<void> _refuse(
    HttpResponse response,
    int status, [
    String? reason,
  ]) async {
    response.statusCode = status;
    if (reason != null) response.write(reason);
    await response.close();
  }

  void _publish(SyncPhase phase, [String? message]) {
    _state = SyncState(
      phase: phase,
      message: message,
      lastSyncedAt: _lastSyncedAt,
    );
    if (!_states.isClosed) _states.add(_state);
  }
}

/// The phone that is asking, and how to sign what it gets back.
class _Identity {
  const _Identity(this.memberId, this.householdHash, this.signature);

  final String memberId;
  final String householdHash;
  final SyncSignature signature;
}
