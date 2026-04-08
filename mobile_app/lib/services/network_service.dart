import 'package:dio/dio.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../utils/logger.dart';

class NetworkService {
  static final NetworkService _instance = NetworkService._internal();
  static NetworkService get instance => _instance;
  
  NetworkService._internal();

  static const String baseUrl = 'http://localhost:5000/api';
  static const String socketUrl = 'http://localhost:5000';
  
  late final Dio _dio;
  io.Socket? _socket;
  bool _isInitialized = false;
  void Function(Map<String, dynamic>)? _onEmergencyDetected;

  static Future<bool> initialize() async {
    try {
      _instance._dio = Dio(BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        headers: {
          'Content-Type': 'application/json',
        },
      ));
      
      _instance._isInitialized = true;
      Logger.info('NetworkService initialized successfully');
      await _instance._initializeSocket();
      return true;
    } catch (e) {
      Logger.error('Failed to initialize NetworkService: $e');
      return false;
    }
  }

  Future<void> _initializeSocket() async {
    try {
      _socket = io.io(
        'http://localhost:5000', // WebSocket URL
        io.OptionBuilder()
          // Allow polling fallback so it works with the Flask dev server
          .setTransports(['websocket', 'polling'])
          .enableAutoConnect()
          .build(),
      );

      _socket!.onConnect((_) {
        Logger.info('WebSocket connected');
      });

      _socket!.onConnectError((err) {
        Logger.error('WebSocket connect error: $err');
      });

      _socket!.onError((err) {
        Logger.error('WebSocket error: $err');
      });

      _socket!.onDisconnect((_) {
        Logger.warning('WebSocket disconnected');
      });

      _socket!.on('emergency_detected', (data) {
        Logger.info('Emergency detection received: $data');
        if (data is Map && _onEmergencyDetected != null) {
          _onEmergencyDetected!.call(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('location_update', (data) {
        Logger.info('Location update received: $data');
      });

    } catch (e) {
      Logger.error('Failed to initialize WebSocket: $e');
    }
  }

  void setEmergencyDetectedListener(void Function(Map<String, dynamic>)? listener) {
    _onEmergencyDetected = listener;
  }

  Future<Response> sendAudioData(Map<String, dynamic> audioData) async {
    try {
      final response = await _dio.post('/audio/process', data: audioData);
      return response;
    } catch (e) {
      Logger.error('Failed to send audio data: $e');
      rethrow;
    }
  }

  Future<Response> updateLocation(Map<String, dynamic> locationData) async {
    try {
      final response = await _dio.post('/location/update', data: locationData);
      return response;
    } catch (e) {
      Logger.error('Failed to update location: $e');
      rethrow;
    }
  }

  Future<Response> getEmergencyContacts(String userId) async {
    try {
      final response = await _dio.get('/emergency/contacts', queryParameters: {
        'user_id': userId,
      });
      return response;
    } catch (e) {
      Logger.error('Failed to get emergency contacts: $e');
      rethrow;
    }
  }

  Future<Response> updateEmergencyContacts(Map<String, dynamic> contactData) async {
    try {
      final response = await _dio.post('/emergency/contacts', data: contactData);
      return response;
    } catch (e) {
      Logger.error('Failed to update emergency contacts: $e');
      rethrow;
    }
  }

  Future<Response> getUserSettings(String userId) async {
    try {
      final response = await _dio.get('/user/settings', queryParameters: {
        'user_id': userId,
      });
      return response;
    } catch (e) {
      Logger.error('Failed to get user settings: $e');
      rethrow;
    }
  }

  Future<Response> updateUserSettings(Map<String, dynamic> settings) async {
    try {
      final response = await _dio.post('/user/settings', data: settings);
      return response;
    } catch (e) {
      Logger.error('Failed to update user settings: $e');
      rethrow;
    }
  }

  Future<Response> startRealtimeMonitoring() async {
    try {
      // Mock successful monitoring start
      return Response(requestOptions: RequestOptions());
    } catch (e) {
      Logger.error('Failed to start realtime monitoring: $e');
      rethrow;
    }
  }

  Future<Response> stopRealtimeMonitoring() async {
    try {
      return Response(requestOptions: RequestOptions());
    } catch (e) {
      Logger.error('Failed to stop realtime monitoring: $e');
      rethrow;
    }
  }

  Future<Response> getMonitoringStatus() async {
    try {
      return Response(requestOptions: RequestOptions());
    } catch (e) {
      Logger.error('Failed to get monitoring status: $e');
      rethrow;
    }
  }

  Future<bool> sendEmergencyAlert(Map<String, dynamic> emergencyData) async {
    try {
      Logger.info('Emergency alert sent successfully (mock)');
      return true;
    } catch (e) {
      Logger.error('Failed to send emergency alert: $e');
      return false;
    }
  }

  Future<Response> saveRecording(Map<String, dynamic> recordingData) async {
    try {
      final response = Response(requestOptions: RequestOptions());
      return response;
    } catch (e) {
      Logger.error('Failed to save recording: $e');
      rethrow;
    }
  }

  void dispose() {
    _socket?.disconnect();
    _socket?.dispose();
  }
}
