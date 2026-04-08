import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart' as just_audio;
import '../services/emergency_recording_service.dart';
import '../utils/logger.dart';

class RecordingsScreen extends StatefulWidget {
  const RecordingsScreen({super.key});

  @override
  State<RecordingsScreen> createState() => _RecordingsScreenState();
}

class _RecordingsScreenState extends State<RecordingsScreen> {
  final EmergencyRecordingService _recordingService =
      EmergencyRecordingService();
  List<EmergencyRecording> _recordings = [];
  bool _isLoading = true;
  String? _currentlyPlayingPath;

  @override
  void initState() {
    super.initState();
    _loadRecordings();

    // Listen to player state changes
    _recordingService.playerStateStream.listen((state) {
      if (state.processingState == just_audio.ProcessingState.completed) {
        setState(() => _currentlyPlayingPath = null);
      }
    });
  }

  Future<void> _loadRecordings() async {
    final recordings = await _recordingService.getRecordings();
    setState(() {
      _recordings = recordings;
      _isLoading = false;
    });
  }

  Future<void> _playRecording(String filePath) async {
    if (_currentlyPlayingPath == filePath) {
      // Stop if already playing
      await _recordingService.stopPlayback();
      setState(() => _currentlyPlayingPath = null);
    } else {
      // Play new recording
      await _recordingService.playRecording(filePath);
      setState(() => _currentlyPlayingPath = filePath);
    }
  }

  Future<void> _deleteRecording(EmergencyRecording recording) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Recording'),
        content: const Text(
            'Are you sure you want to delete this emergency recording? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      if (_currentlyPlayingPath == recording.filePath) {
        await _recordingService.stopPlayback();
        _currentlyPlayingPath = null;
      }
      await _recordingService.deleteRecording(recording.filePath);
      await _loadRecordings();
    }
  }

  String _formatDate(DateTime date) {
    return '${date.day}/${date.month}/${date.year} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  IconData _getTriggerIcon(String triggerType) {
    switch (triggerType) {
      case 'audio_detection':
        return Icons.hearing;
      case 'voice_trigger':
        return Icons.record_voice_over;
      case 'manual':
        return Icons.touch_app;
      default:
        return Icons.emergency;
    }
  }

  String _getTriggerLabel(String triggerType) {
    switch (triggerType) {
      case 'audio_detection':
        return 'AI Detection';
      case 'voice_trigger':
        return 'Voice Trigger';
      case 'manual':
        return 'Manual Trigger';
      default:
        return 'Emergency';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Emergency Recordings'),
        actions: [
          if (_recordings.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: _loadRecordings,
            ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _recordings.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.mic_off,
                          size: 64, color: Colors.grey.shade400),
                      const SizedBox(height: 16),
                      Text(
                        'No emergency recordings',
                        style: TextStyle(
                            fontSize: 18, color: Colors.grey.shade600),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Recordings are automatically saved\nwhen emergencies are detected',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 14, color: Colors.grey.shade500),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _recordings.length,
                  itemBuilder: (context, index) {
                    final recording = _recordings[index];
                    final isPlaying =
                        _currentlyPlayingPath == recording.filePath;

                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  _getTriggerIcon(recording.triggerType),
                                  color: Colors.red,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  _getTriggerLabel(recording.triggerType),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                                const Spacer(),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline,
                                      color: Colors.grey),
                                  onPressed: () =>
                                      _deleteRecording(recording),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Icon(Icons.calendar_today,
                                    size: 14, color: Colors.grey.shade600),
                                const SizedBox(width: 4),
                                Text(
                                  _formatDate(recording.startedAt),
                                  style: TextStyle(
                                      color: Colors.grey.shade600,
                                      fontSize: 13),
                                ),
                                const SizedBox(width: 16),
                                Icon(Icons.timer,
                                    size: 14, color: Colors.grey.shade600),
                                const SizedBox(width: 4),
                                Text(
                                  recording.durationFormatted,
                                  style: TextStyle(
                                      color: Colors.grey.shade600,
                                      fontSize: 13),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Incident: ${recording.incidentId}',
                              style: TextStyle(
                                  color: Colors.grey.shade500, fontSize: 11),
                            ),
                            const SizedBox(height: 12),
                            // Player with progress bar
                            if (isPlaying) ...[
                              StreamBuilder<Duration>(
                                stream: _recordingService.positionStream,
                                builder: (context, snapshot) {
                                  final position = snapshot.data ?? Duration.zero;
                                  final total = _recordingService.playerDuration ?? recording.duration;
                                  final progress = total.inMilliseconds > 0
                                      ? (position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0)
                                      : 0.0;

                                  String formatDuration(Duration d) {
                                    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
                                    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
                                    return '$m:$s';
                                  }

                                  return Column(
                                    children: [
                                      LinearProgressIndicator(
                                        value: progress,
                                        backgroundColor: Colors.grey.shade300,
                                        valueColor: const AlwaysStoppedAnimation(Colors.blue),
                                        minHeight: 6,
                                      ),
                                      const SizedBox(height: 4),
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            formatDuration(position),
                                            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                          ),
                                          Text(
                                            formatDuration(total),
                                            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                          ),
                                        ],
                                      ),
                                    ],
                                  );
                                },
                              ),
                              const SizedBox(height: 8),
                            ],
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                onPressed: () =>
                                    _playRecording(recording.filePath),
                                icon: Icon(isPlaying
                                    ? Icons.stop
                                    : Icons.play_arrow),
                                label: Text(
                                    isPlaying ? 'Stop' : 'Play Recording'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: isPlaying
                                      ? Colors.red
                                      : Colors.blue,
                                  foregroundColor: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }

  @override
  void dispose() {
    _recordingService.stopPlayback();
    super.dispose();
  }
}
