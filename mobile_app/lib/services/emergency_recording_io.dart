import 'dart:io';
import 'package:path_provider/path_provider.dart';

/// Check if a file exists (mobile/desktop only)
bool checkFileExists(String filePath) {
  return File(filePath).existsSync();
}

/// Get the recording file path for mobile platforms
Future<String> getMobileRecordingPath(String incidentId) async {
  final directory = await getApplicationDocumentsDirectory();
  final recordingsDir = Directory('${directory.path}/emergency_recordings');
  if (!await recordingsDir.exists()) {
    await recordingsDir.create(recursive: true);
  }
  final timestamp = DateTime.now().millisecondsSinceEpoch;
  return '${recordingsDir.path}/emergency_${incidentId}_$timestamp.m4a';
}

/// Get a temporary path for a buffer chunk
Future<String> getBufferChunkPath() async {
  final directory = await getApplicationDocumentsDirectory();
  final recordingsDir = Directory('${directory.path}/emergency_recordings');
  if (!await recordingsDir.exists()) {
    await recordingsDir.create(recursive: true);
  }
  final timestamp = DateTime.now().millisecondsSinceEpoch;
  return '${recordingsDir.path}/buffer_$timestamp.m4a';
}

/// Delete a file if it exists (mobile/desktop only)
Future<void> deleteFileIfExists(String filePath) async {
  final file = File(filePath);
  if (await file.exists()) {
    await file.delete();
  }
}
