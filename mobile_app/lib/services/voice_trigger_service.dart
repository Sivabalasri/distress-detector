import 'dart:async';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import '../utils/logger.dart';

class VoiceTriggerService {
  static final VoiceTriggerService _instance = VoiceTriggerService._internal();
  factory VoiceTriggerService() => _instance;
  VoiceTriggerService._internal();

  final SpeechToText _speech = SpeechToText();
  bool _isInitialized = false;
  bool _isListening = false;

  // Configurable settings
  String _triggerWord = 'help';
  int _triggerThreshold = 4;
  Duration _triggerWindow = const Duration(seconds: 30);

  // Tracking detections
  final List<DateTime> _detectionTimestamps = [];
  Timer? _restartTimer;

  // Callback when trigger word threshold is reached
  void Function()? onTriggerActivated;

  // Getters
  bool get isListening => _isListening;
  bool get isInitialized => _isInitialized;
  String get triggerWord => _triggerWord;
  int get triggerThreshold => _triggerThreshold;

  /// Configure the trigger word and threshold
  void configure({
    String? triggerWord,
    int? triggerThreshold,
    int? windowSeconds,
  }) {
    if (triggerWord != null && triggerWord.isNotEmpty) {
      _triggerWord = triggerWord.toLowerCase().trim();
    }
    if (triggerThreshold != null && triggerThreshold >= 2) {
      _triggerThreshold = triggerThreshold;
    }
    if (windowSeconds != null && windowSeconds >= 10) {
      _triggerWindow = Duration(seconds: windowSeconds);
    }
    Logger.info('VoiceTrigger configured: word="$_triggerWord", threshold=$_triggerThreshold, window=${_triggerWindow.inSeconds}s');
  }

  /// Initialize speech recognition
  Future<bool> initialize() async {
    if (_isInitialized) return true;

    try {
      _isInitialized = await _speech.initialize(
        onError: (error) {
          Logger.error('Speech recognition error: ${error.errorMsg}');
          // Restart listening after error
          if (_isListening) {
            _scheduleRestart();
          }
        },
        onStatus: (status) {
          Logger.info('Speech recognition status: $status');
          // Restart when recognition stops (platform timeout)
          if (status == 'done' || status == 'notListening') {
            if (_isListening) {
              _scheduleRestart();
            }
          }
        },
      );

      if (_isInitialized) {
        Logger.info('VoiceTriggerService initialized successfully');
      } else {
        Logger.error('Speech recognition not available on this device');
      }

      return _isInitialized;
    } catch (e) {
      Logger.error('Failed to initialize speech recognition: $e');
      return false;
    }
  }

  /// Start continuous listening for the trigger word
  Future<void> startListening() async {
    if (!_isInitialized) {
      final success = await initialize();
      if (!success) return;
    }

    if (_speech.isListening) return;

    _isListening = true;
    _detectionTimestamps.clear();
    await _startRecognition();
    Logger.info('Voice trigger listening started for word: "$_triggerWord"');
  }

  Future<void> _startRecognition() async {
    if (!_isListening || !_isInitialized) return;

    try {
      await _speech.listen(
        onResult: _onSpeechResult,
        listenFor: const Duration(seconds: 30),
        pauseFor: const Duration(seconds: 5),
        // ignore: deprecated_member_use
        partialResults: true,
        // ignore: deprecated_member_use
        listenMode: ListenMode.dictation,
      );
    } catch (e) {
      Logger.error('Failed to start speech recognition: $e');
      if (_isListening) {
        _scheduleRestart();
      }
    }
  }

  void _onSpeechResult(SpeechRecognitionResult result) {
    final recognizedWords = result.recognizedWords.toLowerCase();

    if (recognizedWords.isEmpty) return;

    // Count occurrences of trigger word in the recognized text
    final words = recognizedWords.split(RegExp(r'\s+'));
    for (final word in words) {
      // Fuzzy match — allow minor speech recognition errors
      if (_isMatchingWord(word, _triggerWord)) {
        _detectionTimestamps.add(DateTime.now());
        Logger.info('Trigger word detected! Count: ${_getRecentCount()} (word heard: "$word")');
      }
    }

    // Clean old detections outside the time window
    _cleanOldDetections();

    // Check if threshold reached
    final count = _getRecentCount();
    if (count >= _triggerThreshold) {
      Logger.info('VOICE TRIGGER ACTIVATED! "$_triggerWord" detected $count times in ${_triggerWindow.inSeconds}s');
      _detectionTimestamps.clear();
      onTriggerActivated?.call();
    }
  }

  /// Fuzzy matching for speech recognition inaccuracies
  bool _isMatchingWord(String heard, String target) {
    if (heard == target) return true;

    // Common speech recognition variants
    if (target == 'help') {
      return heard == 'help' ||
          heard == 'helps' ||
          heard == 'helped' ||
          heard == 'helping' ||
          heard == 'hell' || // common misrecognition
          heard == 'held' ||
          heard == 'yelp';
    }

    // For custom words: check if the heard word starts with or contains the target
    if (heard.contains(target) || target.contains(heard)) return true;

    // Levenshtein-like: allow 1 character difference for short words
    if (target.length <= 5 && _editDistance(heard, target) <= 1) return true;
    if (target.length > 5 && _editDistance(heard, target) <= 2) return true;

    return false;
  }

  int _editDistance(String a, String b) {
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    final matrix = List.generate(
      a.length + 1,
      (i) => List.generate(b.length + 1, (j) => 0),
    );

    for (var i = 0; i <= a.length; i++) matrix[i][0] = i;
    for (var j = 0; j <= b.length; j++) matrix[0][j] = j;

    for (var i = 1; i <= a.length; i++) {
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        matrix[i][j] = [
          matrix[i - 1][j] + 1,
          matrix[i][j - 1] + 1,
          matrix[i - 1][j - 1] + cost,
        ].reduce((a, b) => a < b ? a : b);
      }
    }

    return matrix[a.length][b.length];
  }

  void _cleanOldDetections() {
    final cutoff = DateTime.now().subtract(_triggerWindow);
    _detectionTimestamps.removeWhere((t) => t.isBefore(cutoff));
  }

  int _getRecentCount() {
    _cleanOldDetections();
    return _detectionTimestamps.length;
  }

  void _scheduleRestart() {
    _restartTimer?.cancel();
    _restartTimer = Timer(const Duration(milliseconds: 500), () {
      if (_isListening) {
        _startRecognition();
      }
    });
  }

  /// Stop listening
  Future<void> stopListening() async {
    _isListening = false;
    _restartTimer?.cancel();
    _restartTimer = null;
    _detectionTimestamps.clear();

    try {
      await _speech.stop();
    } catch (e) {
      Logger.error('Error stopping speech recognition: $e');
    }
    Logger.info('Voice trigger listening stopped');
  }

  /// Dispose resources
  void dispose() {
    stopListening();
    _speech.cancel();
  }
}
