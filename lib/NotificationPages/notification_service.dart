// notification_service.dart

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stomp_dart_client/stomp_dart_client.dart';
import 'package:vibration/vibration.dart';

import '../Utils/BaseURL.dart' as BASE_URL;
import 'notification_model.dart';

class NotificationService extends ChangeNotifier {
  // ──────────────────────────── state ────────────────────────────
  List<NotificationModel> _notifications = [];
  int _unreadCount = 0;
  bool _isLoading = false;
  bool _isConnected = false;

  StompClient? _stompClient;
  AudioPlayer? _audioPlayer;
  BuildContext? _context;

  Timer? _reconnectTimer;
  Timer? _pollingTimer;
  Timer? _heartbeatWatchdog;
  Timer? _restPollingTimer;

  int _reconnectAttempts = 0;
  static const int _maxReconnectAttemptsForBackoff = 20;

  bool _isConnecting = false;
  bool _isPolling = false;
  String? _subscribedUserId;

  // ──────────────────────────── config ───────────────────────────
  static const String _stompEndpointPath = '/ws';
  static const bool _useSockJs = false; // Raw WebSocket

  // ──────────────────────────── getters ──────────────────────────
  List<NotificationModel> get notifications => _notifications;
  int get unreadCount => _unreadCount;
  bool get isLoading => _isLoading;
  bool get isConnected => _isConnected;

  void setContext(BuildContext context) => _context = context;

  // ──────────────────────────── ctor ─────────────────────────────
  NotificationService() {
    _init();
  }

  Future<void> _init() async {
    if (!kIsWeb) {
      _audioPlayer = AudioPlayer();
    }
    
    // 1. Initial load
    await loadUnreadNotifications();
    
    // 2. Start REST Polling (like Chat screen does)
    _startRestPolling();
    
    // 3. Attempt WS connection (as a bonus trigger)
    final ok = await connectWebSocket();
    if (!ok) {
      debugPrint('⚠️ WS initial connect failed — relying on REST polling');
    }
  }

  // ================================================================
  // REST Polling (The Guaranteed Fix)
  // ================================================================
  
  void _startRestPolling() {
    _restPollingTimer?.cancel();
    _restPollingTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (!_isConnected) {
        // If WS is down, poll faster to catch notifications quickly
        await loadUnreadNotifications(silent: true);
      } else {
        // If WS is up, still poll every 15s as a safety net
        await loadUnreadNotifications(silent: true);
      }
    });
    debugPrint('📡 [REST Polling] started (5s interval)');
  }

  // ================================================================
  // WebSocket
  // ================================================================

  bool _socketLooksAlive() {
    if (_stompClient == null) return false;
    if (!_isConnected) return false;
    try {
      return _stompClient!.connected;
    } catch (_) {
      return false;
    }
  }

  Future<bool> connectWebSocket({bool force = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getString('userId');
    final token = prefs.getString('jwt_token');

    if (userId == null || userId.isEmpty) return false;
    if (token == null || token.isEmpty) return false;

    if (!force && _socketLooksAlive() && _subscribedUserId == userId) {
      debugPrint('✅ [connectWS] already connected (verified) as $userId');
      return true;
    }

    if (_isConnecting) return _isConnected;

    _isConnecting = true;
    _isConnected = false;
    _subscribedUserId = null;
    _teardownClient();
    _reconnectTimer?.cancel();

    try {
      final wsUrl = _buildWsUrl(token);
      debugPrint('🔌 [connectWS] URL=${_redactToken(wsUrl)} sockJS=$_useSockJs user=$userId');

      final completer = Completer<bool>();

      final config = StompConfig(
        url: wsUrl,
        stompConnectHeaders: {
          'Authorization': 'Bearer $token',
        },
        onConnect: (frame) => _onStompConnect(
          frame,
          userId: userId,
          completer: completer,
        ),
        onWebSocketError: (error) => _onStompWsError(error, completer: completer),
        onDisconnect: (frame) => _onStompDisconnect(frame, completer: completer),
        onStompError: (frame) => debugPrint('❌ [STOMP ERROR] ${frame.body}'),
        onDebugMessage: (msg) {
          if (kDebugMode) debugPrint('🐛 WS: $msg');
        },
        connectionTimeout: const Duration(seconds: 10),
      );

      _stompClient = StompClient(config: config);
      _stompClient!.activate();

      Future.delayed(const Duration(seconds: 12), () {
        if (!completer.isCompleted) {
          if (_stompClient?.connected == true) {
            _isConnected = true;
            _isConnecting = false;
            _subscribedUserId = userId;
            notifyListeners();
            completer.complete(true);
          } else {
            _isConnecting = false;
            _isConnected = false;
            _subscribedUserId = null;
            completer.complete(false);
          }
        }
      });

      return await completer.future;
    } catch (e) {
      _isConnecting = false;
      _isConnected = false;
      _subscribedUserId = null;
      return false;
    } finally {
      _isConnecting = false;
    }
  }

  void _onStompConnect(StompFrame frame, {required String userId, required Completer<bool> completer}) {
    _isConnected = true;
    _isConnecting = false;
    _reconnectAttempts = 0;
    _subscribedUserId = userId;
    notifyListeners();

    debugPrint('✅ [STOMP CONNECTED] subscribing for user=$userId');

    // Subscribe to all possible destinations
    _safeSubscribe('/user/$userId/queue/notifications', label: 'user-queue');
    _safeSubscribe('/queue/notifications-user$userId', label: 'raw-user-queue');
    _safeSubscribe('/queue/notifications', label: 'raw-queue');
    _safeSubscribe('/topic/notifications', label: 'topic');

    _startHeartbeatWatchdog();
    if (!completer.isCompleted) completer.complete(true);
  }

  void _safeSubscribe(String destination, {required String label}) {
    try {
      _stompClient!.subscribe(
        destination: destination,
        callback: (frame) {
          final body = frame.body;
          if (body != null && body.isNotEmpty) {
            debugPrint('📨 [WS RECV $label] $body');
            // ONLY trigger a REST reload here. Don't try to parse the payload directly.
            // This guarantees the list is always in sync with the server.
            loadUnreadNotifications(silent: true);
          }
        },
      );
      debugPrint('📡 subscribed [$label] → $destination');
    } catch (e) {
      debugPrint('❌ subscribe [$label] failed: $e');
    }
  }

  void _onStompWsError(Object error, {required Completer<bool> completer}) {
    debugPrint('❌ [WS ERROR] $error');
    _handleDisconnect();
    if (!completer.isCompleted) completer.complete(false);
  }

  void _onStompDisconnect(StompFrame frame, {required Completer<bool> completer}) {
    debugPrint('🔌 [WS DISCONNECTED] ${frame.body}');
    _handleDisconnect();
    if (!completer.isCompleted) completer.complete(false);
  }

  void _handleDisconnect() {
    _isConnected = false;
    _isConnecting = false;
    _subscribedUserId = null;
    _heartbeatWatchdog?.cancel();
    notifyListeners();
    _attemptReconnection();
  }

  void _attemptReconnection() {
    _reconnectTimer?.cancel();
    _reconnectAttempts++;

    final capped = _reconnectAttempts.clamp(1, _maxReconnectAttemptsForBackoff);
    final delaySeconds = (capped * 3).clamp(3, 30);
    final delay = Duration(seconds: delaySeconds);

    _reconnectTimer = Timer(delay, () async {
      if (_isConnecting) return;
      if (_socketLooksAlive()) return;
      await connectWebSocket(force: true);
      if (!_isConnected) _attemptReconnection();
    });
  }

  void _startHeartbeatWatchdog() {
    _heartbeatWatchdog?.cancel();
    _heartbeatWatchdog = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_socketLooksAlive()) {
        _handleDisconnect();
      }
    });
  }

  void _teardownClient() {
    try {
      _stompClient?.deactivate();
    } catch (_) {}
    _stompClient = null;
  }

  // ================================================================
  // REST (The Source of Truth)
  // ================================================================

  Future<void> loadUnreadNotifications({bool silent = false}) async {
    if (!silent) {
      _isLoading = true;
      notifyListeners();
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final userId = prefs.getString('userId');
      final token = prefs.getString('jwt_token');
      if (userId == null || token == null) return;

      final response = await http.get(
        Uri.parse("${BASE_URL.Urls().baseURL}notifications/unread/$userId"),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        final fetched = data.map((e) => NotificationModel.fromJson(e)).toList();
        fetched.sort((a, b) => b.timeStamp.compareTo(a.timeStamp));

        final byId = {for (final n in fetched) n.id: n};
        for (final existing in _notifications) {
          byId.putIfAbsent(existing.id, () => existing);
        }
        final merged = byId.values.toList()
          ..sort((a, b) => b.timeStamp.compareTo(a.timeStamp));

        _notifications = merged;
        _unreadCount = merged.length;
      }
    } catch (e) {
      debugPrint('❌ loadUnreadNotifications: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> markAsRead(String notificationId) async {
    final removed = _notifications.where((n) => n.id == notificationId).toList();
    _notifications.removeWhere((n) => n.id == notificationId);
    _unreadCount = _notifications.length;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token');
      if (token == null) return;

      final response = await http.put(
        Uri.parse("${BASE_URL.Urls().baseURL}notifications/mark-read/$notificationId"),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) {
        _notifications = [...removed, ..._notifications]
          ..sort((a, b) => b.timeStamp.compareTo(a.timeStamp));
        _unreadCount = _notifications.length;
        notifyListeners();
      }
    } catch (e) {
      _notifications = [...removed, ..._notifications]
        ..sort((a, b) => b.timeStamp.compareTo(a.timeStamp));
      _unreadCount = _notifications.length;
      notifyListeners();
    }
  }

  Future<void> markAllAsRead() async {
    final ids = _notifications.map((n) => n.id).toList();
    for (final id in ids) {
      await markAsRead(id);
    }
  }

  Future<void> deleteNotification(String notificationId) async {
    final removed = _notifications.where((n) => n.id == notificationId).toList();
    _notifications.removeWhere((n) => n.id == notificationId);
    _unreadCount = _notifications.length;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token');
      if (token == null) return;

      final response = await http.delete(
        Uri.parse("${BASE_URL.Urls().baseURL}notifications/delete/$notificationId"),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) {
        _notifications = [...removed, ..._notifications]
          ..sort((a, b) => b.timeStamp.compareTo(a.timeStamp));
        _unreadCount = _notifications.length;
        notifyListeners();
      }
    } catch (e) {
      _notifications = [...removed, ..._notifications]
        ..sort((a, b) => b.timeStamp.compareTo(a.timeStamp));
      _unreadCount = _notifications.length;
      notifyListeners();
    }
  }

  // ================================================================
  // URL building & Helpers
  // ================================================================

  String _buildWsUrl(String token) {
    var base = BASE_URL.Urls().baseURL;
    base = base.replaceAll('/api/', '/').replaceAll('/api', '');
    if (base.endsWith('/')) base = base.substring(0, base.length - 1);

    if (!base.startsWith('http://') && !base.startsWith('https://')) {
      base = 'https://$base';
    }

    if (!_useSockJs) {
      base = base.replaceFirst('http://', 'ws://').replaceFirst('https://', 'wss://');
    }

    return '$base$_stompEndpointPath?token=$token';
  }

  String _redactToken(String url) {
    final idx = url.indexOf('token=');
    if (idx < 0) return url;
    return '${url.substring(0, idx + 6)}<redacted>';
  }

  // ================================================================
  // Lifecycle
  // ================================================================

  Future<bool> reconnect() => connectWebSocket(force: true);

  void disconnectWebSocket() {
    _reconnectTimer?.cancel();
    _heartbeatWatchdog?.cancel();
    _restPollingTimer?.cancel();
    _teardownClient();
    _isConnected = false;
    _isConnecting = false;
    _subscribedUserId = null;
    notifyListeners();
  }

  @override
  void dispose() {
    disconnectWebSocket();
    _audioPlayer?.dispose();
    super.dispose();
  }
}