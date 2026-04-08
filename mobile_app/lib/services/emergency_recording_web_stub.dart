/// Web stub — dart:io is not available on web, so these are no-ops/fallbacks

/// On web, file existence is determined by non-empty path
bool checkFileExists(String filePath) {
  return filePath.isNotEmpty;
}

/// Not used on web — recording goes to blob
Future<String> getMobileRecordingPath(String incidentId) async {
  return 'web_recording_$incidentId';
}

/// Buffer chunk path not needed on web
Future<String> getBufferChunkPath() async {
  return '';
}

/// No file deletion on web — blob URLs are managed by browser
Future<void> deleteFileIfExists(String filePath) async {
  // No-op on web
}
