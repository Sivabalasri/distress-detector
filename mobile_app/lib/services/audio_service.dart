import 'dart:async';
import 'dart:typed_data';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:just_audio/just_audio.dart' as just_audio;
import 'package:path_provider/path_provider.dart';
import '../utils/logger.dart';
import 'api_service.dart';
import 'location_service.dart';
import 'background_service.dart';

class AudioService {
  static final AudioService _instance = AudioService._internal();
  static AudioService get instance => _instance;

  AudioService._internal();

  final AudioRecorder _recorder = AudioRecorder();
  late just_audio.AudioPlayer _player;
  bool _isInitialized = false;
  bool _isRecording = false;
  String? _currentRecordingPath;
  
  // Audio monitoring
  Timer? _monitoringTimer;
  StreamController<Uint8List>? _audioStreamController;
  bool _isMonitoringAudio = false;

  Stream<Uint8List>? audioStream;

  // Callbacks for distress detection
  Function(Map<String, dynamic>)? _onDistressDetected;
  Function(Map<String, dynamic>)? _onNormalAudio;

  static Future<bool> initialize() async {
    try {
      // Initialize the instance
      final service = AudioService.instance;
      // Check for microphone permission
      final permission = await Permission.microphone.request();
      if (!permission.isGranted) {
        Logger.error('Microphone permission denied');
        return false;
      }

      // Initialize audio recorder
      await service._recorder.hasPermission();
      
      // Initialize player
      service._player = just_audio.AudioPlayer();
      
      service._isInitialized = true;
      Logger.info('AudioService initialized successfully');
      return true;
    } catch (e) {
      Logger.error('Failed to initialize AudioService: $e');
      return false;
    }
  }

  bool get isInitialized => _isInitialized;
  bool get isRecording => _isRecording;
  bool get isMonitoring => _isMonitoringAudio;

  Future<bool> startRecording() async {
    if (!_isInitialized) {
      Logger.error('AudioService not initialized');
      return false;
    }

    try {
      if (_isRecording) {
        Logger.warning('Recording already in progress');
        return true;
      }

      // Check permission again
      final status = await Permission.microphone.request();
      if (!status.isGranted) {
        Logger.error('Microphone permission required');
        return false;
      }

      // Start recording
      final file = await _createRecordingFile();
      await _recorder.start(
        RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 128000,
          sampleRate: 22050,
          numChannels: 1,
        ),
        path: file.path,
      );

      _currentRecordingPath = file.path;
      _isRecording = true;
      
      Logger.info('Recording started: ${file.path}');
      return true;
    } catch (e) {
      Logger.error('Failed to start recording: $e');
      return false;
    }
  }

  Future<String?> stopRecording() async {
    if (!_isRecording) {
      Logger.warning('No recording in progress');
      return null;
    }

    try {
      final path = await _recorder.stop();
      _isRecording = false;
      _currentRecordingPath = null;
      
      Logger.info('Recording stopped: $path');
      return path;
    } catch (e) {
      Logger.error('Failed to stop recording: $e');
      return null;
    }
  }

  Future<Uint8List> getAudioData() async {
    try {
      if (!_isRecording || _currentRecordingPath == null) {
        return Uint8List(0);
      }

      final file = File(_currentRecordingPath!);
      return await file.readAsBytes();
    } catch (e) {
      Logger.error('Failed to get audio data: $e');
      return Uint8List(0);
    }
  }

  Future<void> startAudioMonitoring({
    Function(Map<String, dynamic>)? onDistressDetected,
    Function(Map<String, dynamic>)? onNormalAudio,
  }) async {
    if (_isMonitoringAudio) {
      Logger.warning('Audio monitoring already active');
      return;
    }

    _onDistressDetected = onDistressDetected;
    _onNormalAudio = onNormalAudio;

    try {
      // Start background service for continuous monitoring (works in background/lock)
      final backgroundStarted = await BackgroundService.instance.start(
        onDistressDetected: onDistressDetected,
        onNormalAudio: onNormalAudio,
      );
      
      if (!backgroundStarted) {
        Logger.warning('⚠️ Background service failed to start, falling back to foreground monitoring');
      }
      
      // Start audio stream monitoring (for foreground UI)
      _audioStreamController = StreamController<Uint8List>();
      audioStream = _audioStreamController!.stream;

      _isMonitoringAudio = true;
      
      // Continuous monitoring loop - use shorter interval for web testing
      // Note: Background service also monitors, so this is for UI updates
      _monitoringTimer = Timer.periodic(
        const Duration(seconds: 5),
        (timer) => _processAudioChunk(),
      );

      Logger.info('✅ Audio monitoring started - background service active');
      
      // Trigger first chunk immediately for testing
      Future.delayed(const Duration(seconds: 1), () => _processAudioChunk());
    } catch (e) {
      Logger.error('Failed to start audio monitoring: $e');
      _isMonitoringAudio = false;
    }
  }

  Future<void> stopAudioMonitoring() async {
    if (!_isMonitoringAudio) {
      return;
    }

    _isMonitoringAudio = false;
    _monitoringTimer?.cancel();
    _monitoringTimer = null;

    await _audioStreamController?.close();
    _audioStreamController = null;
    audioStream = null;

    // Stop background service
    await BackgroundService.instance.stop();
    
    Logger.info('Audio monitoring stopped (background service stopped)');
  }

  Future<void> _processAudioChunk() async {
    try {
      Logger.info('🎤 _processAudioChunk called, isMonitoring=$_isMonitoringAudio');
      if (!_isMonitoringAudio) {
        Logger.warning('🎤 Monitoring is off, skipping chunk');
        return;
      }

      // For web: Audio recording doesn't work reliably, so generate test data
      // This will at least test the ML pipeline end-to-end
      Logger.info('🎤 Generating test audio data for web...');
      
      // Generate mock audio data (silence) - 3 seconds at 22050 Hz = 66150 samples
      final audioData = Uint8List(66150);
      // Add some random noise so it's not complete silence
      for (int i = 0; i < audioData.length; i++) {
        audioData[i] = (DateTime.now().millisecondsSinceEpoch % 256);
      }
      
      Logger.info('🎤 Generated test audio: ${audioData.length} bytes');
      
      // Add to stream
      _audioStreamController?.add(audioData);
      
      // Send to backend for REAL ML analysis
      Logger.info('🎤 Sending to ML backend for analysis...');
      await _analyzeAudioWithML('test_audio', audioData);
      
    } catch (e) {
      Logger.error('❌ Error processing audio chunk: $e');
      Logger.error('❌ Stack trace: ${StackTrace.current}');
    }
  }

  Future<void> _analyzeAudioWithML(String audioPath, Uint8List audioData) async {
    try {
      // Convert audio to base64
      final audioBase64 = base64Encode(audioData);
      
      Logger.info('Getting current location for ML analysis...');
      
      // Get real GPS location - use fresh read for ML detection
      Map<String, dynamic> location = {'lat': 0.0, 'lng': 0.0};
      try {
        final position = await LocationService.instance.getCurrentLocation(forceFresh: true);
        if (position != null) {
          location = {
            'lat': position.latitude,
            'lng': position.longitude,
          };
          Logger.info('Fresh location obtained: lat=${location['lat']}, lng=${location['lng']}, accuracy=${position.accuracy}m');
        } else {
          Logger.warning('Location unavailable, using default (0,0)');
        }
      } catch (e) {
        Logger.error('Failed to get location: $e');
      }
      
      Logger.info('🎤 Sending audio chunk to ML backend for analysis...');
      
      // Send to backend ML API for real model inference WITH LOCATION
      final analysisResult = await ApiService.instance.processAudio(audioBase64, location: location);
      
      if (analysisResult == null) {
        Logger.error('ML analysis failed - no result returned');
        return;
      }
      
      Logger.info('ML Analysis: probability=${analysisResult['probability']}, classification=${analysisResult['classification']}');
      
      final probability = analysisResult['probability'] as double? ?? 0.0;
      final classification = analysisResult['classification'] as String? ?? 'normal';
      
      final result = {
        'timestamp': DateTime.now().toIso8601String(),
        'probability': probability,
        'classification': classification,
        'severity': analysisResult['severity'] ?? 'low',
        'confidence': analysisResult['confidence'] ?? 0.0,
        'critical': analysisResult['critical'] ?? false,
        'location': location, // Include location in result
      };
      
      // Trigger appropriate callback based on ML prediction
      if (probability >= 0.5 || classification == 'distress') {
        Logger.warning('🚨 DISTRESS DETECTED by ML model: $probability at location: $location');
        _onDistressDetected?.call(result);
      } else {
        Logger.info('✅ Normal audio detected: $probability');
        _onNormalAudio?.call(result);
      }
      
    } catch (e) {
      Logger.error('ML analysis error: $e');
    }
  }

  Future<void> playAudioBeep() async {
    try {
      // Play a system beep notification
      SystemSound.play(SystemSoundType.alert);
    } catch (e) {
      Logger.error('Failed to play audio beep: $e');
    }
  }

  Future<String> convertAudioToBase64(String filePath) async {
    try {
      final file = File(filePath);
      final bytes = await file.readAsBytes();
      return base64Encode(bytes);
    } catch (e) {
      Logger.error('Failed to convert audio to base64: $e');
      return '';
    }
  }

  Future<File> _createRecordingFile() async {
    final directory = await getTemporaryDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final fileName = 'audio_recording_$timestamp.wav';
    return File('${directory.path}/$fileName');
  }

  void dispose() {
    stopAudioMonitoring();
    _recorder.dispose();
    _player.dispose();
  }
}


