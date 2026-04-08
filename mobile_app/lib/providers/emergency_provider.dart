import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../services/audio_service.dart';
import '../services/location_service.dart';
import '../services/network_service.dart';
import '../services/api_service.dart';
import '../services/voice_trigger_service.dart';
import '../services/emergency_recording_service.dart';
import '../utils/logger.dart';

class EmergencyProvider extends ChangeNotifier {
  final AudioService _audioService = AudioService.instance;
  final LocationService _locationService = LocationService.instance;
  final NetworkService _networkService = NetworkService.instance;
  final ApiService _apiService = ApiService.instance;
  final VoiceTriggerService _voiceTriggerService = VoiceTriggerService();
  final EmergencyRecordingService _recordingService = EmergencyRecordingService();

  Map<String, dynamic>? _currentEmergency;
  bool _isMonitoring = false;
  bool _isVoiceTriggerActive = false;
  List<Map<String, dynamic>> _emergencyHistory = [];
  List<Map<String, dynamic>> _emergencyContacts = [];
  String? _pendingIncidentId;
  DateTime? _verificationDeadline;
  Timer? _verificationTimer;
  int _verificationSecondsRemaining = 0;

  // Voice trigger getters
  bool get isVoiceTriggerActive => _isVoiceTriggerActive;
  String get voiceTriggerWord => _voiceTriggerService.triggerWord;

  // Recording getters
  bool get isEmergencyRecording => _recordingService.isRecording;
  EmergencyRecordingService get recordingService => _recordingService;

  EmergencyProvider() {
    NetworkService.initialize().then((_) {
      _networkService.setEmergencyDetectedListener(_handleEmergencyDetectedEvent);
    });

    // Set up voice trigger callback
    _voiceTriggerService.onTriggerActivated = _onVoiceTriggerActivated;
  }

  Map<String, dynamic>? get currentEmergency => _currentEmergency;
  bool get isMonitoring => _isMonitoring;
  List<Map<String, dynamic>> get emergencyHistory => List.unmodifiable(_emergencyHistory);
  List<Map<String, dynamic>> get emergencyContacts => List.unmodifiable(_emergencyContacts);
  bool get isVerificationPending => _pendingIncidentId != null;
  int get verificationSecondsRemaining => _verificationSecondsRemaining;

  Future<void> startRealtimeMonitoring({
    double threshold = 0.5,
  }) async {
    try {
      Logger.info('Starting real-time monitoring...');

      // On web: init shared mic stream + start circular buffer
      print('[EmergencyProvider] kIsWeb=$kIsWeb');
      if (kIsWeb) {
        print('[EmergencyProvider] Initializing web microphone...');
        final micOk = await _recordingService.initWebMicrophone();
        print('[EmergencyProvider] Mic init result: $micOk');
        final bufOk = _recordingService.startWebBuffer();
        print('[EmergencyProvider] Buffer start result: $bufOk');
      }

      // Initialize audio monitoring with callbacks
      await _audioService.startAudioMonitoring(
        onDistressDetected: _handleDistressDetected,
        onNormalAudio: _handleNormalAudio,
      );

      // Start location tracking
      await _locationService.startLocationTracking(
        onLocationUpdate: _handleLocationUpdate,
      );

      _isMonitoring = true;
      notifyListeners();

      // Send API request to backend
      await _apiService.startMonitoring(userId: 'guest_user', threshold: threshold);

      Logger.info('Real-time monitoring started successfully');
    } catch (e) {
      Logger.error('Failed to start monitoring: $e');
      rethrow;
    }
  }

  Future<void> stopRealtimeMonitoring() async {
    try {
      Logger.info('Stopping real-time monitoring...');

      await _audioService.stopAudioMonitoring();
      await _locationService.stopLocationTracking();

      // Stop any active recording when monitoring stops
      if (_recordingService.isRecording) {
        await _recordingService.stopEmergencyRecording();
        Logger.info('Emergency recording stopped with monitoring');
      }

      // Stop web circular buffer
      if (kIsWeb) {
        await _recordingService.stopWebBuffer();
        Logger.info('Web circular audio buffer stopped');
      }

      _isMonitoring = false;
      notifyListeners();

      // Send API request to backend
      await _apiService.stopMonitoring('guest_user');

      Logger.info('Real-time monitoring stopped');
    } catch (e) {
      Logger.error('Failed to stop monitoring: $e');
    }
  }

  void _handleDistressDetected(Map<String, dynamic> audioData) {
    Logger.warning('Distress detected: ${audioData['classification']}');

    _currentEmergency = {
      'type': 'audio_analysis',
      'data': audioData,
      'timestamp': DateTime.now().toIso8601String(),
      'severity': _getSeverityLevel(audioData['probability']),
      'status': 'detected',
    };

    notifyListeners();

    // Show emergency notification
    // NotificationService.showEmergencyNotification(
    //   title: 'Emergency Detected',
    //   body: 'Critical situation detected. Emergency services have been notified.',
    // );
    Logger.info('Emergency notification would be shown here');

    // Trigger emergency response
    _triggerEmergencyResponse();
  }

  void _handleNormalAudio(Map<String, dynamic> audioData) {
    Logger.info('Normal audio detected');
    // Could implement confidence scoring here
  }

  void _handleLocationUpdate(dynamic position) {
    if (_currentEmergency != null) {
      _currentEmergency!['location'] = {
        'lat': position.latitude,
        'lng': position.longitude,
        'timestamp': DateTime.now().toIso8601String(),
      };

      notifyListeners();
    }
  }

  String _getSeverityLevel(double probability) {
    if (probability >= 0.8) return 'CRITICAL';
    if (probability >= 0.6) return 'HIGH';
    if (probability >= 0.4) return 'MEDIUM';
    return 'LOW';
  }

  Future<void> _triggerEmergencyResponse() async {
    try {
      // Get current location (don't block emergency if location fails)
      Map<String, dynamic>? location;
      try {
        location = await _locationService.getLocationAddress();
      } catch (e) {
        Logger.error('Location failed, continuing without location: $e');
      }
      if (location == null) {
        Logger.warning('Location unavailable - sending emergency without location');
        location = {'lat': 0.0, 'lng': 0.0, 'address': 'Location unavailable'};
      }

      // Prepare emergency data - safely extract audio evidence
      final emergencyContacts = await _getEmergencyContacts();
      final audioData = _currentEmergency?['data'] as Map<String, dynamic>?;
      final emergencyData = {
        'timestamp': DateTime.now().toIso8601String(),
        'location': location,
        'audio_evidence': {
          'available': audioData != null,
          'classification': audioData?['classification'] ?? _currentEmergency?['type'] ?? 'manual_trigger',
          'probability': audioData?['probability'] ?? 1.0,
        },
        'emergency_contacts': emergencyContacts,
      };

      // Send emergency alert via backend
      final response = await _apiService.sendEmergencyAlert(
        contacts: emergencyContacts,
        location: location,
      );

      if (response != null) {
        Logger.info('Emergency response triggered successfully');

        // Start live location tracking if we got an incident_id
        final incidentId = response['incident_id'] as String?;
        if (incidentId != null) {
          _pendingIncidentId = incidentId;
          _startLiveLocationTracking(incidentId);
          Logger.info('Live location tracking started for manual emergency: $incidentId');

          // Start emergency recording (10-second clip)
          // Note: mic is shared — recording runs alongside monitoring
          final triggerType = _currentEmergency?['type'] ?? 'manual';
          await _recordingService.startEmergencyRecording(
            incidentId: incidentId,
            triggerType: triggerType,
          );
        }

        // Add to emergency history
        _emergencyHistory.add({
          ..._currentEmergency!,
          'response_status': 'sent',
          'incident_id': incidentId,
          'location': location,
        });

        notifyListeners();
      } else {
        Logger.error('Failed to trigger emergency response');
      }

    } catch (e) {
      Logger.error('Error triggering emergency response: $e');
    }
  }

  Future<void> triggerManualEmergency() async {
    try {
      Logger.info('Manual emergency triggered');

      final location = await _locationService.getLocationAddress();
      
      final existingType = _currentEmergency?['type'];
      _currentEmergency = {
        'type': existingType ?? 'manual',
        'timestamp': DateTime.now().toIso8601String(),
        'location': location,
        'severity': 'CRITICAL',
        'status': existingType == 'voice_trigger' ? 'voice_triggered' : 'manual_trigger',
      };

      notifyListeners();

      // Play emergency sound
      await _audioService.playAudioBeep();

      // Show notification
      // NotificationService.showEmergencyNotification(
      //   title: 'Manual Emergency Triggered',
      //   body: 'Emergency alert activated manually.',
      // );
      Logger.info('Manual emergency notification would be shown here');

      // Trigger response
      await _triggerEmergencyResponse();

    } catch (e) {
      Logger.error('Failed to trigger manual emergency: $e');
    }
  }

  Future<void> resolveCurrentEmergency() async {
    try {
      if (_currentEmergency == null) return;

      _currentEmergency!['status'] = 'resolved';
      _currentEmergency!['resolved_at'] = DateTime.now().toIso8601String();

      // Stop live location tracking
      await _stopLiveLocationTracking();

      // Stop emergency recording
      await _recordingService.stopEmergencyRecording();

      // Add to history
      _emergencyHistory.add(Map.from(_currentEmergency!));

      // Clear current emergency
      _currentEmergency = null;
      _clearVerificationState();

      notifyListeners();

      Logger.info('Current emergency resolved');
    } catch (e) {
      Logger.error('Failed to resolve emergency: $e');
    }
  }

  Future<List<Map<String, dynamic>>> _getEmergencyContacts() async {
    // This would typically load from storage or database
    return _emergencyContacts.isEmpty 
        ? [
            {'name': 'Emergency Services', 'phone': '911', 'type': 'emergency'},
          ]
        : _emergencyContacts;
  }

  Future<void> addEmergencyContact(Map<String, dynamic> contact) async {
    try {
      _emergencyContacts.add(contact);
      notifyListeners();
      
      Logger.info('Emergency contact added: ${contact['name']}');
    } catch (e) {
      Logger.error('Failed to add emergency contact: $e');
    }
  }

  Future<void> removeEmergencyContact(String contactId) async {
    try {
      _emergencyContacts.removeWhere((contact) => contact['id'] == contactId);
      notifyListeners();
      
      Logger.info('Emergency contact removed: $contactId');
    } catch (e) {
      Logger.error('Failed to remove emergency contact: $e');
    }
  }

  Future<void> loadEmergencyHistory() async {
    try {
      // Load history from storage or backend
      // This is a placeholder implementation
      _emergencyHistory = [];
      notifyListeners();
    } catch (e) {
      Logger.error('Failed to load emergency history: $e');
    }
  }

  void triggerEmergency() {
    _currentEmergency = {
      'id': DateTime.now().millisecondsSinceEpoch.toString(),
      'timestamp': DateTime.now().toIso8601String(),
      'type': 'manual_trigger',
      'status': 'active',
    };
    notifyListeners();
    Logger.info('Emergency triggered manually');
  }

  void cancelEmergency() {
    _currentEmergency = null;
    notifyListeners();
    Logger.info('Emergency cancelled');
  }

  Map<String, dynamic> getEmergencyStatistics() {
    final now = DateTime.now();
    final last24Hours = _emergencyHistory.where(
      (emergency) => DateTime.parse(emergency['timestamp']).isAfter(
        now.subtract(const Duration(hours: 24)),
      ),
    ).length;

    return {
      'total_emergencies': _emergencyHistory.length,
      'emergencies_last_24_hours': last24Hours,
      'current_emergency': _currentEmergency != null,
      'monitoring_active': _isMonitoring,
      'verification_pending': isVerificationPending,
      'verification_seconds_remaining': _verificationSecondsRemaining,
    };
  }

  void _handleEmergencyDetectedEvent(Map<String, dynamic> data) {
    final incidentId = data['incident_id'] as String?;
    if (incidentId == null) {
      Logger.warning('Emergency event missing incident_id');
      return;
    }

    final requiresVerification = data['verification_required'] as bool? ?? false;
    if (!requiresVerification) {
      Logger.info('Emergency event does not require verification');
      return;
    }

    // final deadlineStr = data['verification_deadline'] as String?;
    final deadlineStr = data['verification_deadline'] as String?;                                                                                                                                                    
  DateTime? deadline;                                                                                                                                                                                              
  if (deadlineStr != null) {                                                                                                                                                                                       
    deadline = DateTime.tryParse(deadlineStr);
  }                                           
  deadline ??= DateTime.now().add(const Duration(seconds: 15));  // ← add this
  _pendingIncidentId = incidentId;                                            
  _verificationDeadline = deadline;                                                                                                                                                                                
  _startVerificationCountdown();

    // Start live location tracking for this incident
    _startLiveLocationTracking(incidentId);

    // Start emergency recording for AI detection
    _recordingService.startEmergencyRecording(
      incidentId: incidentId,
      triggerType: 'audio_detection',
    );

    notifyListeners();
  }

  // Live location tracking for emergencies
  Timer? _locationUpdateTimer;
  
  Future<void> _startLiveLocationTracking(String incidentId) async {
    try {
      Logger.info('Starting live location tracking for incident $incidentId');
      
      // Start emergency location tracking with high accuracy
      await _locationService.startEmergencyLocationTracking(
        incidentId: incidentId,
        onLocationUpdate: (position) async {
          // Send location update to backend
          final location = {
            'lat': position.latitude,
            'lng': position.longitude,
            'accuracy': position.accuracy,
            'timestamp': position.timestamp.toIso8601String(),
          };
          
          Logger.info('Sending location update: lat=${position.latitude}, lng=${position.longitude}');
          
          final success = await _apiService.sendLocationUpdate(
            incidentId: incidentId,
            location: location,
          );
          
          if (success) {
            Logger.info('Location update sent successfully');
          } else {
            Logger.error('Failed to send location update');
          }
        },
      );
      
      Logger.info('Live location tracking started successfully');
    } catch (e) {
      Logger.error('Failed to start live location tracking: $e');
    }
  }
  
  Future<void> _stopLiveLocationTracking() async {
    try {
      await _locationService.stopEmergencyLocationTracking();
      _locationUpdateTimer?.cancel();
      _locationUpdateTimer = null;
      Logger.info('Live location tracking stopped');
    } catch (e) {
      Logger.error('Failed to stop live location tracking: $e');
    }
  }

  // ========================
  // Voice Trigger Methods
  // ========================

  /// Configure voice trigger settings
  void configureVoiceTrigger({
    String? triggerWord,
    int? triggerThreshold,
    int? windowSeconds,
  }) {
    _voiceTriggerService.configure(
      triggerWord: triggerWord,
      triggerThreshold: triggerThreshold,
      windowSeconds: windowSeconds,
    );
    notifyListeners();
  }

  /// Start voice trigger listening
  Future<void> startVoiceTrigger() async {
    await _voiceTriggerService.startListening();
    _isVoiceTriggerActive = true;
    notifyListeners();
    Logger.info('Voice trigger activated: say "${_voiceTriggerService.triggerWord}" ${_voiceTriggerService.triggerThreshold} times');
  }

  /// Stop voice trigger listening
  Future<void> stopVoiceTrigger() async {
    await _voiceTriggerService.stopListening();
    _isVoiceTriggerActive = false;
    notifyListeners();
  }

  bool _voiceTriggerInProgress = false;

  /// Called when voice trigger threshold is reached
  void _onVoiceTriggerActivated() {
    // Prevent duplicate triggers — only one emergency per voice activation
    if (_voiceTriggerInProgress || _currentEmergency != null) {
      Logger.info('VOICE TRIGGER: Ignoring duplicate — emergency already in progress');
      return;
    }
    _voiceTriggerInProgress = true;

    Logger.info('VOICE TRIGGER: Emergency activated by voice keyword!');

    // Stop voice listening to prevent further triggers
    _voiceTriggerService.stopListening();

    _currentEmergency = {
      'type': 'voice_trigger',
      'timestamp': DateTime.now().toIso8601String(),
      'severity': 'CRITICAL',
      'status': 'voice_triggered',
      'trigger_word': _voiceTriggerService.triggerWord,
    };

    notifyListeners();

    // Trigger the same emergency response as manual button
    triggerManualEmergency().whenComplete(() {
      _voiceTriggerInProgress = false;
    });
  }

  void _startVerificationCountdown() {
    _verificationTimer?.cancel();

    if (_verificationDeadline == null) {
      _verificationSecondsRemaining = 0;
      return;
    }

    void updateRemaining() {
      final remaining = _verificationDeadline!.difference(DateTime.now()).inSeconds;
      if (remaining <= 0) {
        _verificationSecondsRemaining = 0;
        _verificationTimer?.cancel();
        _verificationTimer = null;
        _pendingIncidentId = null;
        _verificationDeadline = null;
      } else {
        _verificationSecondsRemaining = remaining;
      }
      notifyListeners();
    }

    updateRemaining();
    _verificationTimer = Timer.periodic(const Duration(seconds: 1), (_) => updateRemaining());
  }

  /// Returns: 'success', 'invalid_pin', 'expired', or 'error'
  Future<String> confirmEmergencyCode({
    required String pinCode,
    required String userId,
  }) async {
    if (_pendingIncidentId == null) {
      Logger.warning('No pending incident to confirm');
      return 'error';
    }

    final result = await _apiService.confirmEmergencyCode(
      userId: userId,
      incidentId: _pendingIncidentId!,
      pinCode: pinCode,
    );

    if (result == 'success' || result == 'expired') {
      // Both success and expired should resolve the emergency locally
      Logger.info('Emergency resolved (result: $result)');
      await _recordingService.stopEmergencyRecording();
      _clearVerificationState();
      _currentEmergency = null;
      notifyListeners();
    } else {
      Logger.error('Emergency verification failed: $result');
    }

    return result;
  }

  void _clearVerificationState() {
    _verificationTimer?.cancel();
    _verificationTimer = null;
    _pendingIncidentId = null;
    _verificationDeadline = null;
    _verificationSecondsRemaining = 0;
    
    // Stop live location tracking when verification is cleared
    _stopLiveLocationTracking();
  }

  @override
  void dispose() {
    _verificationTimer?.cancel();
    _locationUpdateTimer?.cancel();
    _stopLiveLocationTracking();
    super.dispose();
  }

}


