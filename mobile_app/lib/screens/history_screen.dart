import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_provider.dart';
import '../services/api_service.dart';
import '../utils/logger.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<Map<String, dynamic>> _historyItems = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    try {
      final userId = Provider.of<AppProvider>(context, listen: false).userId;
      final incidents = await ApiService.instance.getEmergencyHistory(userId);

      final historyItems = incidents.map(_mapIncidentToHistoryItem).toList();

      setState(() {
        _historyItems = historyItems;
        _isLoading = false;
      });
    } catch (e) {
      Logger.error('Failed to load history: $e');
      setState(() => _isLoading = false);
    }
  }

  Map<String, dynamic> _mapIncidentToHistoryItem(Map<String, dynamic> incident) {
    final audioData = (incident['audio_data'] as Map<String, dynamic>?) ?? {};
    final location = (incident['location'] as Map<String, dynamic>?) ?? {};

    final probabilityRaw = audioData['confidence'] ?? incident['probability'] ?? incident['confidence'] ?? 0.0;
    final probability = probabilityRaw is num
        ? probabilityRaw.toDouble()
        : double.tryParse(probabilityRaw.toString()) ?? 0.0;

    final timestampRaw = incident['timestamp'] ?? incident['created_at'];
    DateTime timestamp;
    if (timestampRaw is String) {
      timestamp = DateTime.tryParse(timestampRaw) ?? DateTime.now();
    } else if (timestampRaw is DateTime) {
      timestamp = timestampRaw;
    } else {
      timestamp = DateTime.now();
    }

    return {
      'id': incident['id'] ?? '',
      'type': incident['type'] ?? 'event',
      'timestamp': timestamp,
      'probability': probability,
      'location': {
        'lat': location['lat'] ?? 0.0,
        'lng': location['lng'] ?? 0.0,
      },
      'addressed': (incident['status'] ?? '').toString().toLowerCase() == 'resolved',
      'severity': incident['severity'] ?? 'unknown',
    };
  }

  IconData _getEventIcon(String type) {
    switch (type) {
      case 'distress_detected':
        return Icons.warning_amber_rounded;
      case 'manual_trigger':
        return Icons.touch_app;
      case 'voice_trigger':
        return Icons.mic;
      case 'audio_detection':
        return Icons.multitrack_audio;
      case 'false_alarm':
        return Icons.info_outline;
      default:
        return Icons.event;
    }
  }

  Color _getEventColor(String type) {
    switch (type) {
      case 'distress_detected':
        return Colors.red;
      case 'manual_trigger':
        return Colors.orange;
      case 'voice_trigger':
        return Colors.purple;
      case 'false_alarm':
        return Colors.blue;
      default:
        return Colors.grey;
    }
  }

  String _getEventTitle(String type) {
    switch (type) {
      case 'distress_detected':
        return 'Distress Detected';
      case 'manual_trigger':
        return 'Manual Emergency';
      case 'voice_trigger':
        return 'Voice Trigger';
      case 'audio_detection':
        return 'Audio Detection Alert';
      case 'false_alarm':
        return 'False Alarm';
      default:
        return 'Event';
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(title: const Text('History')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_historyItems.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('History')),
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.history, size: 80, color: Colors.grey[400]),
              const SizedBox(height: 16),
              Text(
                'No emergency events yet',
                style: TextStyle(fontSize: 18, color: Colors.grey[600]),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Emergency History'),
        actions: [
          IconButton(
            icon: const Icon(Icons.mic),
            tooltip: 'Emergency Recordings',
            onPressed: () => Navigator.pushNamed(context, '/recordings'),
          ),
          IconButton(
            icon: const Icon(Icons.filter_list),
            onPressed: () {
              // Filter options
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadHistory,
        child: ListView.builder(
          itemCount: _historyItems.length,
          padding: const EdgeInsets.all(8),
          itemBuilder: (context, index) {
            final item = _historyItems[index];
            final type = item['type'] as String;
            final timestamp = item['timestamp'] as DateTime;
            final probability = item['probability'] as double;
            final addressed = item['addressed'] as bool;
            
            return Card(
              margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: _getEventColor(type).withOpacity(0.2),
                  child: Icon(
                    _getEventIcon(type),
                    color: _getEventColor(type),
                  ),
                ),
                title: Text(
                  _getEventTitle(type),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 4),
                    Text(_formatTimestamp(timestamp)),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Text('Confidence: '),
                        Text(
                          '${(probability * 100).toInt()}%',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: probability > 0.7 ? Colors.red : Colors.orange,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                trailing: addressed
                    ? const Icon(Icons.check_circle, color: Colors.green)
                    : const Icon(Icons.pending, color: Colors.orange),
                onTap: () => _showEventDetails(item),
              ),
            );
          },
        ),
      ),
    );
  }

  String _formatTimestamp(DateTime timestamp) {
    final now = DateTime.now();
    final difference = now.difference(timestamp);
    
    if (difference.inMinutes < 60) {
      return '${difference.inMinutes} minutes ago';
    } else if (difference.inHours < 24) {
      return '${difference.inHours} hours ago';
    } else {
      return '${difference.inDays} days ago';
    }
  }

  void _showEventDetails(Map<String, dynamic> event) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_getEventTitle(event['type'] as String)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildDetailRow('Time', _formatTimestamp(event['timestamp'] as DateTime)),
            const SizedBox(height: 8),
            _buildDetailRow('Confidence', '${((event['probability'] as double) * 100).toInt()}%'),
            const SizedBox(height: 8),
            _buildDetailRow('Location', 
              'Lat: ${event['location']['lat']}, Lng: ${event['location']['lng']}'),
            const SizedBox(height: 8),
            _buildDetailRow('Status', event['addressed'] ? 'Addressed' : 'Pending'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          ElevatedButton(
            onPressed: () {
              // View on map
              Navigator.pop(context);
            },
            child: const Text('View on Map'),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 100,
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        Expanded(
          child: Text(value),
        ),
      ],
    );
  }
}

