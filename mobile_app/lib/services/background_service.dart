import 'dart:async';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/logger.dart';
import 'location_service.dart';
import 'api_service.dart';
import 'dart:typed_data';
import 'dart:convert';

/// Background service for continuous audio monitoring
/// Works when app is in background or screen is locked
class BackgroundService {
  static final BackgroundService _instance = BackgroundService._internal();
  static BackgroundService get instance => _instance;

  BackgroundService._internal();

  bool _isRunning = false;
  Timer? _monitoringTimer;
  StreamController<Map<String, dynamic>>? _statusController;
  
  // Callbacks
  Function(Map<String, dynamic>)? _onDistressDetected;
  Function(Map<String, dynamic>)? _onNormalAudio;
  
  /// Start background monitoring service
  Future<bool> start({
    Function(Map<String, dynamic>)? onDistressDetected,
    Function(Map<String, dynamic>)? onNormalAudio,
  }) async {
    if (_isRunning) {
      Logger.warning('Background service already running');
      return true;
    }

    try {
      Logger.info('Starting background monitoring service...');
      
      _onDistressDetected = onDistressDetected;
      _onNormalAudio = onNormalAudio;
      
      // Enable wake lock to prevent screen lock from stopping monitoring
      await WakelockPlus.enable().catchError((e) {
        Logger.warning('Wake lock enable failed (may not be supported on this platform): $e');
      });
      Logger.info('Wake lock enabled - screen lock will not stop monitoring');
      
      // Save monitoring state
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('background_monitoring_active', true);
      
      // Start status stream
      _statusController = StreamController<Map<String, dynamic>>.broadcast();
      
      _isRunning = true;
      
      // Start monitoring loop
      _startMonitoringLoop();
      
      Logger.info('Background monitoring service started');
      return true;
    } catch (e) {
      Logger.error('Failed to start background service: $e');
      _isRunning = false;
      return false;
    }
  }

  /// Stop background monitoring service
  Future<void> stop() async {
    if (!_isRunning) {
      return;
    }

    try {
      Logger.info('Stopping background monitoring service...');
      
      _isRunning = false;
      _monitoringTimer?.cancel();
      _monitoringTimer = null;
      
      // Disable wake lock
      await WakelockPlus.disable().catchError((e) {
        Logger.warning('Wake lock disable failed: $e');
      });
      Logger.info('Wake lock disabled');
      
      // Save monitoring state
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('background_monitoring_active', false);
      
      // Close status stream
      await _statusController?.close();
      _statusController = null;
      
      Logger.info('Background monitoring service stopped');
    } catch (e) {
      Logger.error('Error stopping background service: $e');
    }
  }

  /// Start the monitoring loop
  void _startMonitoringLoop() {
    if (!_isRunning) return;
    
    // Process audio chunks every 5 seconds
    _monitoringTimer = Timer.periodic(
      const Duration(seconds: 5),
      (timer) => _processAudioChunk(),
    );
    
    // Process first chunk immediately
    Future.delayed(const Duration(seconds: 1), () => _processAudioChunk());
    
    Logger.info('Monitoring loop started (every 5 seconds)');
  }

  /// Process audio chunk in background
  Future<void> _processAudioChunk() async {
    if (!_isRunning) {
      Logger.warning('Monitoring stopped, skipping chunk');
      return;
    }

    try {
      Logger.info('[Background] Processing audio chunk...');
      
      // Generate test audio data (for web - replace with real recording on mobile)
      final audioData = Uint8List(66150); // 3 seconds at 22050 Hz
      for (int i = 0; i < audioData.length; i++) {
        audioData[i] = (DateTime.now().millisecondsSinceEpoch + i) % 256;
      }
      
      // Get current location - force fresh read for background monitoring
      Map<String, dynamic> location = {'lat': 0.0, 'lng': 0.0};
      try {
        final position = await LocationService.instance.getCurrentLocation(forceFresh: true);
        if (position != null) {
          location = {'lat': position.latitude, 'lng': position.longitude};
          Logger.info('[Background] Fresh location: lat=${location['lat']}, lng=${location['lng']}, accuracy=${position.accuracy}m');
        } else {
          Logger.warning('[Background] Location unavailable, using default (0,0)');
        }
      } catch (e) {
        Logger.error('[Background] Failed to get location: $e');
      }
      
      // Send to ML backend for analysis
      final audioBase64 = base64Encode(audioData);
      final analysisResult = await ApiService.instance.processAudio(
        audioBase64,
        location: location,
      );
      
      if (analysisResult == null) {
        Logger.warning('[Background] ML analysis returned null');
        return;
      }
      
      final probability = analysisResult['probability'] as double? ?? 0.0;
      final classification = analysisResult['classification'] as String? ?? 'normal';
      
      final result = {
        'timestamp': DateTime.now().toIso8601String(),
        'probability': probability,
        'classification': classification,
        'severity': analysisResult['severity'] ?? 'low',
        'confidence': analysisResult['confidence'] ?? 0.0,
        'critical': analysisResult['critical'] ?? false,
        'location': location,
      };
      
      // Update status stream
      _statusController?.add({
        'status': 'monitoring',
        'last_check': DateTime.now().toIso8601String(),
        'location': location,
        'last_probability': probability,
      });
      
      // Trigger callbacks based on ML prediction
      if (probability >= 0.5 || classification == 'distress') {
        Logger.warning('[Background] DISTRESS DETECTED: $probability');
        _onDistressDetected?.call(result);
      } else {
        Logger.info('[Background] Normal audio: $probability');
        _onNormalAudio?.call(result);
      }
      
    } catch (e) {
      Logger.error('[Background] Error processing audio chunk: $e');
      // Continue monitoring even on error
    }
  }

  /// Check if service is running
  bool get isRunning => _isRunning;
  
  /// Get status stream
  Stream<Map<String, dynamic>>? get statusStream => _statusController?.stream;
  
  /// Restore monitoring state after app restart
  Future<bool> restoreMonitoringState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final wasActive = prefs.getBool('background_monitoring_active') ?? false;
      
      if (wasActive) {
        Logger.info('Restoring background monitoring state...');
        // Note: You might want to require user confirmation here
        return await start();
      }
      
      return false;
    } catch (e) {
      Logger.error('Failed to restore monitoring state: $e');
      return false;
    }
  }
}


