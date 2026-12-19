import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'api_service.dart';

class TelemetryEvent {
  final String event;
  final dynamic data;
  final DateTime timestamp;

  TelemetryEvent({
    required this.event,
    required this.data,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();

  @override
  String toString() => 'TelemetryEvent(event: $event, data: $data)';
}

class SocketService {
  static SocketService? _instance;
  static SocketService get instance => _instance ??= SocketService._();

  SocketService._();

  io.Socket? _socket;
  final _eventController = StreamController<TelemetryEvent>.broadcast();
  Stream<TelemetryEvent> get events => _eventController.stream;

  final ValueNotifier<bool> isConnected = ValueNotifier<bool>(false);
  final ValueNotifier<String> connectionStatus = ValueNotifier<String>('Disconnected');

  static const List<String> telemetryEvents = [
    'admin_live_match_created',
    'admin_live_match_updated',
    'admin_live_match_ended',
    'admin_player_connected',
    'admin_player_disconnected',
    'admin_player_reconnected',
    'admin_queue_updated',
  ];

  String _deriveSocketUrl(String apiBaseUrl) {
    try {
      final uri = Uri.parse(apiBaseUrl.trim());
      // e.g. https://domain.com/api -> https://domain.com
      var origin = '${uri.scheme}://${uri.host}';
      if (uri.hasPort && uri.port != 80 && uri.port != 443) {
        origin += ':${uri.port}';
      }
      return origin;
    } catch (_) {
      return apiBaseUrl.replaceAll(RegExp(r'/api/?$'), '');
    }
  }

  void connect() {
    if (ApiService.demo) {
      connectionStatus.value = 'Demo Mode (Simulation)';
      isConnected.value = false;
      return;
    }

    final token = ApiService.token;
    if (token == null || token.isEmpty) {
      connectionStatus.value = 'Unauthenticated';
      isConnected.value = false;
      return;
    }

    if (_socket != null && _socket!.connected) {
      return;
    }

    // Clean any dead or disconnecting socket
    disconnect();

    final serverUrl = _deriveSocketUrl(ApiService.baseUrl);
    connectionStatus.value = 'Connecting...';

    final options = io.OptionBuilder()
        .setTransports(['websocket', 'polling'])
        .enableAutoConnect()
        .enableReconnection()
        .setReconnectionAttempts(999)
        .setReconnectionDelay(2000)
        .setReconnectionDelayMax(10000)
        .setAuth({'token': token})
        .setQuery({'token': token})
        .build();

    final socket = io.io(serverUrl, options);
    _socket = socket;

    socket.onConnect((_) {
      debugPrint('[SocketService] Connected to $serverUrl');
      isConnected.value = true;
      connectionStatus.value = 'Connected';

      // Join the admin telemetry room
      socket.emitWithAck('join_admin_telemetry', {}, ack: (response) {
        debugPrint('[SocketService] join_admin_telemetry ack: $response');
      });
    });

    socket.onConnectError((err) {
      debugPrint('[SocketService] Connection Error: $err');
      isConnected.value = false;
      connectionStatus.value = 'Connect Error';
    });

    socket.on('connect_timeout', (_) {
      debugPrint('[SocketService] Connection Timeout');
      isConnected.value = false;
      connectionStatus.value = 'Timeout';
    });

    socket.onError((err) {
      debugPrint('[SocketService] Socket Error: $err');
      connectionStatus.value = 'Error';
    });

    socket.onDisconnect((reason) {
      debugPrint('[SocketService] Disconnected: $reason');
      isConnected.value = false;
      connectionStatus.value = 'Disconnected';
    });

    socket.onReconnect((attempt) {
      debugPrint('[SocketService] Reconnected on attempt $attempt');
      isConnected.value = true;
      connectionStatus.value = 'Connected';
      socket.emitWithAck('join_admin_telemetry', {}, ack: (_) {});
    });

    socket.onReconnectAttempt((_) {
      connectionStatus.value = 'Reconnecting...';
    });

    // Attach listeners for telemetry events
    for (final eventName in telemetryEvents) {
      socket.on(eventName, (data) {
        if (!_eventController.isClosed) {
          _eventController.add(TelemetryEvent(event: eventName, data: data));
        }
      });
    }

    socket.connect();
  }

  void disconnect() {
    if (_socket != null) {
      try {
        _socket!.emit('leave_admin_telemetry', {});
        _socket!.clearListeners();
        _socket!.disconnect();
        _socket!.dispose();
      } catch (_) {}
      _socket = null;
    }
    isConnected.value = false;
    connectionStatus.value = 'Disconnected';
  }

  void dispose() {
    disconnect();
    if (!_eventController.isClosed) {
      _eventController.close();
    }
    _instance = null;
  }
}
