/// Web-only audio manager using dart:html (proven, stable API).
/// Single shared getUserMedia stream with continuous circular buffer.
///
/// On emergency detection, the last ~10 seconds of audio are saved as a blob URL.
library;

// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:async';
import '../utils/logger.dart';

class WebAudioManager {
  static WebAudioManager? _instance;
  static WebAudioManager get instance => _instance ??= WebAudioManager._();
  WebAudioManager._();

  html.MediaStream? _sharedStream;
  html.MediaRecorder? _bufferRecorder;
  final List<html.Blob> _circularBuffer = [];
  bool _isBuffering = false;

  // Keep ~12 seconds of chunks (200ms each = 60 chunks)
  static const int _maxChunks = 60;
  static const int _chunkIntervalMs = 200;

  /// Initialize once — get the shared microphone stream
  Future<bool> initMicrophone() async {
    if (_sharedStream != null) {
      print('[WebAudioManager] Mic already initialized');
      return true;
    }

    try {
      print('[WebAudioManager] Requesting getUserMedia...');
      _sharedStream = await html.window.navigator.mediaDevices!
          .getUserMedia({'audio': true});
      print('[WebAudioManager] Shared mic stream acquired!');
      Logger.info('WebAudioManager: Shared mic stream acquired');
      return true;
    } catch (e) {
      print('[WebAudioManager] ERROR getting microphone: $e');
      Logger.error('WebAudioManager: Failed to get microphone: $e');
      return false;
    }
  }

  html.MediaStream? get sharedStream => _sharedStream;
  bool get isBuffering => _isBuffering;

  /// Start the continuous circular buffer.
  bool startBuffering() {
    print('[WebAudioManager] startBuffering called. stream=${_sharedStream != null}, isBuffering=$_isBuffering');
    if (_sharedStream == null || _isBuffering) return false;

    _circularBuffer.clear();

    try {
      // Try opus first, fall back to default
      String mimeType = 'audio/webm;codecs=opus';
      if (!html.MediaRecorder.isTypeSupported(mimeType)) {
        mimeType = 'audio/webm';
        if (!html.MediaRecorder.isTypeSupported(mimeType)) {
          mimeType = ''; // Let browser choose
        }
      }

      _bufferRecorder = mimeType.isNotEmpty
          ? html.MediaRecorder(_sharedStream!, {'mimeType': mimeType})
          : html.MediaRecorder(_sharedStream!);

      _bufferRecorder!.addEventListener('dataavailable', (html.Event event) {
        final blobEvent = event as html.BlobEvent;
        final blob = blobEvent.data;
        if (blob != null && blob.size > 0) {
          _circularBuffer.add(blob);
          while (_circularBuffer.length > _maxChunks) {
            _circularBuffer.removeAt(0);
          }
        }
      });

      _bufferRecorder!.start(_chunkIntervalMs);
      _isBuffering = true;
      print('[WebAudioManager] Circular buffer STARTED! (~${_maxChunks * _chunkIntervalMs / 1000}s window)');
      return true;
    } catch (e) {
      print('[WebAudioManager] ERROR starting buffer: $e');
      return false;
    }
  }

  /// Stop the circular buffer.
  Future<void> stopBuffering() async {
    if (!_isBuffering || _bufferRecorder == null) return;

    try {
      if (_bufferRecorder!.state == 'recording') {
        _bufferRecorder!.stop();
      }
    } catch (e) {
      Logger.error('WebAudioManager: Error stopping buffer: $e');
    }

    _isBuffering = false;
    _circularBuffer.clear();
    Logger.info('WebAudioManager: Buffer stopped');
  }

  /// Freeze current buffer and return a blob URL.
  /// Contains the last ~10 seconds including the trigger audio.
  String? saveBuffer() {
    print('[WebAudioManager] saveBuffer called. chunks=${_circularBuffer.length}, isBuffering=$_isBuffering');
    if (_circularBuffer.isEmpty) {
      print('[WebAudioManager] Buffer EMPTY — nothing to save!');
      return null;
    }

    try {
      final chunks = List<html.Blob>.from(_circularBuffer);
      final blob = html.Blob(chunks, 'audio/webm');
      final url = html.Url.createObjectUrlFromBlob(blob);
      final durationSec = (chunks.length * _chunkIntervalMs / 1000).toStringAsFixed(1);
      print('[WebAudioManager] Buffer SAVED! $durationSec s, ${chunks.length} chunks, url=$url');
      return url;
    } catch (e) {
      print('[WebAudioManager] ERROR saving buffer: $e');
      return null;
    }
  }

  /// Release the microphone.
  void dispose() {
    stopBuffering();
    _sharedStream?.getTracks().forEach((track) => track.stop());
    _sharedStream = null;
    Logger.info('WebAudioManager: Disposed');
  }
}
