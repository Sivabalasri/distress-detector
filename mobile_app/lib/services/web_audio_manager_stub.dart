/// Stub for non-web platforms — WebAudioManager is web-only.
/// All methods are no-ops or return safe defaults.

class WebAudioManager {
  static WebAudioManager? _instance;
  static WebAudioManager get instance => _instance ??= WebAudioManager._();
  WebAudioManager._();

  bool get isBuffering => false;

  Future<bool> initMicrophone() async => true;

  bool startBuffering() => false;

  Future<void> stopBuffering() async {}

  String? saveBuffer() => null;

  void dispose() {}
}
