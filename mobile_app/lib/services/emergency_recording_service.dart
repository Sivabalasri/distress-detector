import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:record/record.dart';
import 'package:just_audio/just_audio.dart' as just_audio;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import '../utils/logger.dart';

import 'emergency_recording_io.dart'
    if (dart.library.html) 'emergency_recording_web_stub.dart';

// Conditional import for web audio manager
import 'web_audio_manager_stub.dart'
    if (dart.library.html) 'web_audio_manager.dart';

class EmergencyRecording {
  final String filePath;
  final String incidentId;
  final DateTime startedAt;
  final DateTime? stoppedAt;
  final Duration duration;
  final String triggerType;

  EmergencyRecording({
    required this.filePath,
    required this.incidentId,
    required this.startedAt,
    this.stoppedAt,
    required this.duration,
    required this.triggerType,
  });

  Map<String, dynamic> toJson() => {
        'filePath': filePath,
        'incidentId': incidentId,
        'startedAt': startedAt.toIso8601String(),
        'stoppedAt': stoppedAt?.toIso8601String(),
        'durationSeconds': duration.inSeconds,
        'triggerType': triggerType,
      };

  factory EmergencyRecording.fromJson(Map<String, dynamic> json) {
    return EmergencyRecording(
      filePath: json['filePath'] as String,
      incidentId: json['incidentId'] as String,
      startedAt: DateTime.parse(json['startedAt'] as String),
      stoppedAt: json['stoppedAt'] != null
          ? DateTime.parse(json['stoppedAt'] as String)
          : null,
      duration: Duration(seconds: json['durationSeconds'] as int),
      triggerType: json['triggerType'] as String? ?? 'unknown',
    );
  }

  bool get fileExists {
    if (kIsWeb) return filePath.isNotEmpty;
    return checkFileExists(filePath);
  }

  String get durationFormatted {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '${minutes}m ${seconds}s';
  }
}

/// Records emergency audio.
///
/// **Web:** Uses WebAudioManager's circular buffer — the mic is shared with
/// monitoring, so the saved audio actually contains sound (including the
/// trigger audio from the last ~10 seconds).
///
/// **Mobile:** Uses the `record` package with exclusive mic access.
class EmergencyRecordingService {
  static final EmergencyRecordingService _instance =
      EmergencyRecordingService._internal();
  factory EmergencyRecordingService() => _instance;
  EmergencyRecordingService._internal();

  // Mobile-only recorder
  final AudioRecorder _recorder = AudioRecorder();
  final just_audio.AudioPlayer _player = just_audio.AudioPlayer();

  bool _isRecording = false;
  String? _currentFilePath;
  String? _currentIncidentId;
  DateTime? _recordingStartedAt;
  String _currentTriggerType = 'unknown';
  Timer? _autoStopTimer;

  // Callback when recording auto-completes
  void Function(EmergencyRecording recording)? onRecordingComplete;

  bool get isRecording => _isRecording;
  bool get isPlaying => _player.playing;

  static const String _storageKey = 'emergency_recordings';
  static const int _recordDurationSeconds = 10;

  // ============================================================
  // WEB: Buffer management (delegates to WebAudioManager)
  // ============================================================

  /// Initialize the shared mic stream on web. Call once at app startup.
  Future<bool> initWebMicrophone() async {
    if (!kIsWeb) return true; // no-op on mobile
    return WebAudioManager.instance.initMicrophone();
  }

  /// Start the circular buffer. Call when monitoring starts.
  bool startWebBuffer() {
    if (!kIsWeb) return false;
    return WebAudioManager.instance.startBuffering();
  }

  /// Stop the circular buffer. Call when monitoring stops.
  Future<void> stopWebBuffer() async {
    if (!kIsWeb) return;
    await WebAudioManager.instance.stopBuffering();
  }

  // ============================================================
  // RECORDING
  // ============================================================

  /// Start an emergency recording.
  ///
  /// On **web**: immediately saves the circular buffer (~10s of audio
  /// including the trigger sound). No new recording needed.
  ///
  /// On **mobile**: starts a fresh 10-second recording via the `record` package.
  Future<bool> startEmergencyRecording({
    required String incidentId,
    required String triggerType,
  }) async {
    if (_isRecording) {
      Logger.warning('Emergency recording already in progress');
      return true;
    }

    try {
      _currentIncidentId = incidentId;
      _recordingStartedAt = DateTime.now();
      _currentTriggerType = triggerType;

      if (kIsWeb) {
        // ── WEB: save circular buffer snapshot immediately ──
        final blobUrl = WebAudioManager.instance.saveBuffer();
        if (blobUrl == null) {
          Logger.error('Web buffer was empty — no audio to save');
          return false;
        }

        _currentFilePath = blobUrl;
        _isRecording = true;

        // Estimate duration from buffer size
        final duration = Duration(seconds: _recordDurationSeconds);

        final recording = EmergencyRecording(
          filePath: blobUrl,
          incidentId: incidentId,
          startedAt: _recordingStartedAt!,
          stoppedAt: DateTime.now(),
          duration: duration,
          triggerType: triggerType,
        );

        await _saveRecording(recording);
        _isRecording = false;

        Logger.info('Web emergency recording saved from buffer: $blobUrl');
        onRecordingComplete?.call(recording);
        return true;
      } else {
        // ── MOBILE: record via `record` package ──
        final hasPermission = await _recorder.hasPermission();
        if (!hasPermission) {
          Logger.error('Microphone permission not granted');
          return false;
        }

        _currentFilePath = await getMobileRecordingPath(incidentId);
        await _recorder.start(
          const RecordConfig(
            encoder: AudioEncoder.aacLc,
            bitRate: 128000,
            sampleRate: 22050,
            numChannels: 1,
          ),
          path: _currentFilePath!,
        );

        _isRecording = true;

        // Auto-stop after 10 seconds
        _autoStopTimer?.cancel();
        _autoStopTimer = Timer(
          const Duration(seconds: _recordDurationSeconds),
          () => _autoStop(),
        );

        Logger.info(
            'Mobile emergency recording started (${_recordDurationSeconds}s): incident=$incidentId');
        return true;
      }
    } catch (e) {
      Logger.error('Failed to start emergency recording: $e');
      return false;
    }
  }

  Future<void> _autoStop() async {
    Logger.info('Auto-stopping recording after ${_recordDurationSeconds}s');
    final recording = await stopEmergencyRecording();
    if (recording != null) {
      onRecordingComplete?.call(recording);
    }
  }

  /// Stop recording. On web this is mostly a no-op since recording
  /// is instant (buffer snapshot). On mobile it stops the recorder.
  Future<EmergencyRecording?> stopEmergencyRecording() async {
    _autoStopTimer?.cancel();
    _autoStopTimer = null;

    if (!_isRecording) {
      return null;
    }

    try {
      String recordingPath;

      if (kIsWeb) {
        // Web recording was already saved instantly
        recordingPath = _currentFilePath ?? '';
      } else {
        final path = await _recorder.stop();
        recordingPath = path ?? _currentFilePath!;
      }

      final stoppedAt = DateTime.now();
      final duration = stoppedAt.difference(_recordingStartedAt!);

      final recording = EmergencyRecording(
        filePath: recordingPath,
        incidentId: _currentIncidentId!,
        startedAt: _recordingStartedAt!,
        stoppedAt: stoppedAt,
        duration: duration,
        triggerType: _currentTriggerType,
      );

      // Only save for mobile (web was already saved in startEmergencyRecording)
      if (!kIsWeb) {
        await _saveRecording(recording);
      }

      _isRecording = false;
      _currentFilePath = null;
      _currentIncidentId = null;
      _recordingStartedAt = null;

      Logger.info(
          'Emergency recording saved: ${recording.filePath} (${recording.durationFormatted})');
      return recording;
    } catch (e) {
      Logger.error('Failed to stop emergency recording: $e');
      _isRecording = false;
      return null;
    }
  }

  // ============================================================
  // PLAYBACK
  // ============================================================

  Future<void> playRecording(String filePath) async {
    try {
      if (_player.playing) {
        await _player.stop();
      }

      if (kIsWeb && (filePath.startsWith('blob:') || !filePath.contains('/'))) {
        await _player.setUrl(filePath);
      } else {
        await _player.setFilePath(filePath);
      }

      await _player.play();
      Logger.info('Playing recording: $filePath');
    } catch (e) {
      Logger.error('Failed to play recording: $e');
    }
  }

  Future<void> stopPlayback() async {
    try {
      await _player.stop();
    } catch (e) {
      Logger.error('Failed to stop playback: $e');
    }
  }

  Stream<Duration> get positionStream => _player.positionStream;
  Duration? get playerDuration => _player.duration;
  Stream<just_audio.PlayerState> get playerStateStream =>
      _player.playerStateStream;

  // ============================================================
  // STORAGE
  // ============================================================

  Future<List<EmergencyRecording>> getRecordings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonList = prefs.getStringList(_storageKey) ?? [];

      final recordings = jsonList
          .map((json) => EmergencyRecording.fromJson(
              jsonDecode(json) as Map<String, dynamic>))
          .where((r) => r.fileExists)
          .toList();

      recordings.sort((a, b) => b.startedAt.compareTo(a.startedAt));
      return recordings;
    } catch (e) {
      Logger.error('Failed to load recordings: $e');
      return [];
    }
  }

  Future<void> _saveRecording(EmergencyRecording recording) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonList = prefs.getStringList(_storageKey) ?? [];
      jsonList.add(jsonEncode(recording.toJson()));
      await prefs.setStringList(_storageKey, jsonList);
      Logger.info('Recording metadata saved');
    } catch (e) {
      Logger.error('Failed to save recording metadata: $e');
    }
  }

  Future<bool> deleteRecording(String filePath) async {
    try {
      if (!kIsWeb) {
        await deleteFileIfExists(filePath);
      }

      final prefs = await SharedPreferences.getInstance();
      final jsonList = prefs.getStringList(_storageKey) ?? [];
      jsonList.removeWhere((json) {
        final map = jsonDecode(json) as Map<String, dynamic>;
        return map['filePath'] == filePath;
      });
      await prefs.setStringList(_storageKey, jsonList);

      Logger.info('Recording deleted: $filePath');
      return true;
    } catch (e) {
      Logger.error('Failed to delete recording: $e');
      return false;
    }
  }

  void dispose() {
    _autoStopTimer?.cancel();
    _recorder.dispose();
    _player.dispose();
  }
}
