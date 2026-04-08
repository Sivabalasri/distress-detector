import 'dart:convert';
import 'package:dio/dio.dart';
import '../utils/logger.dart';
import 'package:firebase_auth/firebase_auth.dart';

class ApiService {
  static final ApiService _instance = ApiService._internal();
  static ApiService get instance => _instance;
  
  ApiService._internal();

  static const String baseUrl = 'http://localhost:5000/api';
  late final Dio _dio;
  bool _isInitialized = false;

  static Future<bool> initialize() async {
    try {
      _instance._dio = Dio(BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 30),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ));
      // Attach auth token interceptor
      _instance._dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) async {
          try {
            final user = FirebaseAuth.instance.currentUser;
            if (user != null) {
              // Ensure a fresh token on web if needed
              final token = await user.getIdToken(true);
              options.headers['Authorization'] = 'Bearer $token';
            }
          } catch (e) {
            // Non-fatal; proceed without auth header
            Logger.warning('Auth token unavailable: $e');
          }
          handler.next(options);
        },
      ));
      
      _instance._isInitialized = true;
      Logger.info('ApiService initialized successfully');
      return true;
    } catch (e) {
      Logger.error('Failed to initialize ApiService: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>?> processAudio(String audioBase64, {Map<String, dynamic>? location}) async {
    try {
      print('[ApiService] processAudio called with audio length: ${audioBase64.length}');
      
      final response = await _dio.post('/audio/process', data: {
        'audio_data': audioBase64,
        'location': location ?? {'lat': 0.0, 'lng': 0.0},
      });
      
      print('[ApiService] processAudio response: ${response.statusCode}');
      print('[ApiService] processAudio data: ${response.data}');
      
      return response.data as Map<String, dynamic>;
    } catch (e) {
      Logger.error('Failed to process audio: $e');
      print('[ApiService] processAudio error: $e');
      return null;
    }
  }

  Future<bool> updateLocation({
    required String userId,
    required double lat,
    required double lng,
  }) async {
    try {
      final response = await _dio.post('/location/update', data: {
        'user_id': userId,
        'lat': lat,
        'lng': lng,
      });
      
      return response.statusCode == 200;
    } catch (e) {
      Logger.error('Failed to update location: $e');
      return false;
    }
  }

  Future<List<Map<String, dynamic>>> getEmergencyContacts(String userId) async {
    try {
      final response = await _dio.get('/emergency/contacts', queryParameters: {
        'user_id': userId,
      });
      
      final contacts = response.data['contacts'] as List;
      return contacts.cast<Map<String, dynamic>>();
    } catch (e) {
      Logger.error('Failed to get emergency contacts: $e');
      return [];
    }
  }

  Future<bool> addEmergencyContact({
    required String userId,
    required Map<String, dynamic> contact,
  }) async {
    try {
      final response = await _dio.post('/emergency/contacts', data: {
        'user_id': userId,
        'contact': contact,
      });
      
      return response.statusCode == 200;
    } catch (e) {
      Logger.error('Failed to add emergency contact: $e');
      return false;
    }
  }

  Future<bool> updateEmergencyContact({
    required String userId,
    required Map<String, dynamic> contact,
  }) async {
    try {
      final response = await _dio.post('/emergency/contacts', data: {
        'user_id': userId,
        'action': 'update',
        'contact': contact,
      });
      return response.statusCode == 200;
    } catch (e) {
      Logger.error('Failed to update emergency contact: $e');
      return false;
    }
  }

  Future<bool> deleteEmergencyContact({
    required String userId,
    required String contactId,
  }) async {
    try {
      final response = await _dio.post('/emergency/contacts', data: {
        'user_id': userId,
        'action': 'delete',
        'contact_id': contactId,
      });
      return response.statusCode == 200;
    } catch (e) {
      Logger.error('Failed to delete emergency contact: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>> getUserSettings(String userId) async {
    try {
      final response = await _dio.get('/user/settings', queryParameters: {
        'user_id': userId,
      });
      
      final data = Map<String, dynamic>.from(response.data as Map);
      data.remove('user_id');
      return data;
    } catch (e) {
      Logger.error('Failed to get user settings: $e');
      return {};
    }
  }

  Future<Map<String, dynamic>?> updateUserSettings({
    required String userId,
    required Map<String, dynamic> settings,
    String? newPin,
    String? currentPin,
    bool removePin = false,
    bool forceReset = false,
  }) async {
    try {
      final payload = {
        'user_id': userId,
        'settings': settings,
        if (newPin != null) 'new_pin': newPin,
        if (currentPin != null) 'current_pin': currentPin,
        if (removePin) 'remove_pin': true,
        if (forceReset) 'force_reset': true,
      };

      final response = await _dio.post('/user/settings', data: payload);
      if (response.statusCode == 200) {
        final data = response.data as Map<String, dynamic>;
        final settingsData = Map<String, dynamic>.from(data['settings'] as Map);
        return settingsData;
      }
      return null;
    } on DioException catch (e) {
      final errorMsg = e.response?.data is Map
          ? (e.response!.data as Map)['error'] ?? 'Unknown error'
          : 'Unknown error';
      Logger.error('Failed to update user settings: $errorMsg');
      // Rethrow with the server error message so UI can show it
      throw Exception(errorMsg);
    } catch (e) {
      Logger.error('Failed to update user settings: $e');
      return null;
    }
  }

  Future<bool> startMonitoring({
    required String userId,
    double threshold = 0.5,
  }) async {
    try {
      final response = await _dio.post('/realtime/start', data: {
        'user_id': userId,
        'threshold': threshold,
      });
      
      return response.statusCode == 200;
    } catch (e) {
      Logger.error('Failed to start monitoring: $e');
      return false;
    }
  }

  Future<bool> stopMonitoring(String userId) async {
    try {
      final response = await _dio.post('/realtime/stop', data: {
        'user_id': userId,
      });
      
      return response.statusCode == 200;
    } catch (e) {
      Logger.error('Failed to stop monitoring: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>> getMonitoringStatus(String userId) async {
    try {
      final response = await _dio.get('/realtime/status', queryParameters: {
        'user_id': userId,
      });
      
      return response.data as Map<String, dynamic>;
    } catch (e) {
      Logger.error('Failed to get monitoring status: $e');
      return {'monitoring_active': false};
    }
  }

  /// Returns the response map with 'incident_id' on success, or null on failure.
  Future<Map<String, dynamic>?> sendEmergencyAlert({
    required List<Map<String, dynamic>> contacts,
    required Map<String, dynamic> location,
    String? customMessage,
  }) async {
    try {
      // Backend derives user_id from Firebase ID token
      final payload = <String, dynamic>{
        'location': location,
      };
      if (contacts.isNotEmpty) payload['contacts'] = contacts;
      if (customMessage != null) payload['message'] = customMessage;

      Logger.info('POST /emergency/send-alert payload=${payload.keys}');

      final response = await _dio.post('/emergency/send-alert', data: payload);

      Logger.info('send-alert status=${response.statusCode} data=${response.data}');

      if (response.statusCode == 200 && response.data is Map<String, dynamic>) {
        return response.data as Map<String, dynamic>;
      }
      return null;
    } catch (e) {
      Logger.error('Failed to send emergency alert: $e');
      return null;
    }
  }

  Future<bool> sendLocationUpdate({
    required String incidentId,
    required Map<String, dynamic> location,
  }) async {
    try {
      Logger.info('Sending location update for incident $incidentId: lat=${location['lat']}, lng=${location['lng']}');
      
      final response = await _dio.post('/emergency/location-update', data: {
        'incident_id': incidentId,
        'location': location,
      });
      
      Logger.info('Location update response: ${response.statusCode}');
      return response.statusCode == 200;
    } catch (e) {
      Logger.error('Failed to send location update: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>?> getLocationHistory(String incidentId) async {
    try {
      final response = await _dio.get('/emergency/location-history/$incidentId');
      
      if (response.statusCode == 200) {
        return response.data as Map<String, dynamic>;
      }
      return null;
    } catch (e) {
      Logger.error('Failed to get location history: $e');
      return null;
    }
  }

  Future<bool> startLocationTracking(String incidentId) async {
    try {
      final response = await _dio.post('/emergency/start-tracking', data: {
        'incident_id': incidentId,
      });
      
      return response.statusCode == 200;
    } catch (e) {
      Logger.error('Failed to start location tracking: $e');
      return false;
    }
  }

  Future<bool> stopLocationTracking(String incidentId) async {
    try {
      final response = await _dio.post('/emergency/stop-tracking', data: {
        'incident_id': incidentId,
      });
      
      return response.statusCode == 200;
    } catch (e) {
      Logger.error('Failed to stop location tracking: $e');
      return false;
    }
  }


  Future<bool> saveRecording({
    required String userId,
    required int duration,
    required Map<String, dynamic> location,
    String type = 'emergency',
    double sensitivity = 0.5,
  }) async {
    try {
      final response = await _dio.post('/audio/save', data: {
        'user_id': userId,
        'duration': duration,
        'location': location,
        'type': type,
        'sensitivity': sensitivity,
      });
      
      return response.statusCode == 200;
    } catch (e) {
      Logger.error('Failed to save recording: $e');
      return false;
    }
  }

  Future<List<Map<String, dynamic>>> getEmergencyHistory(String userId) async {
    try {
      final response = await _dio.get('/history', queryParameters: {
        'user_id': userId,
      });

      final incidents = response.data['incidents'] as List<dynamic>? ?? [];
      return incidents
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
    } catch (e) {
      Logger.error('Failed to load emergency history: $e');
      return [];
    }
  }

  Future<bool> logEmergencyIncident({
    required String userId,
    required String type,
    required String severity,
    Map<String, dynamic>? location,
    Map<String, dynamic>? audioData,
  }) async {
    try {
      final payload = {
        'user_id': userId,
        'type': type,
        'severity': severity,
        if (location != null) 'location': location,
        if (audioData != null) ...{
          'audio_recording_url': audioData['recording_url'],
          'audio_classification': audioData['classification'],
          'audio_confidence': audioData['confidence'],
        },
      };

      final response = await _dio.post('/history', data: payload);
      return response.statusCode == 200;
    } catch (e) {
      Logger.error('Failed to log emergency incident: $e');
      return false;
    }
  }

  /// Returns: 'success', 'invalid_pin', 'expired', or 'error'
  Future<String> confirmEmergencyCode({
    required String userId,
    required String incidentId,
    required String pinCode,
  }) async {
    try {
      final response = await _dio.post('/emergency/confirm', data: {
        'user_id': userId,
        'incident_id': incidentId,
        'pin_code': pinCode,
      });

      return response.statusCode == 200 ? 'success' : 'error';
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      if (statusCode == 401) {
        Logger.error('PIN verification failed: invalid code');
        return 'invalid_pin';
      } else if (statusCode == 409) {
        Logger.warning('Verification window expired');
        return 'expired';
      }
      Logger.error('Failed to confirm emergency code: $e');
      return 'error';
    } catch (e) {
      Logger.error('Failed to confirm emergency code: $e');
      return 'error';
    }
  }

  Future<bool> healthCheck() async {
    try {
      final response = await _dio.get('/health');
      return response.statusCode == 200;
    } catch (e) {
      Logger.error('Health check failed: $e');
      return false;
    }
  }
}
