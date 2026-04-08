import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/emergency_provider.dart';
import '../providers/app_provider.dart';
import '../widgets/emergency_button.dart';
import '../widgets/audio_visualizer.dart';
import '../widgets/status_indicator.dart';
import '../services/audio_service.dart';
import '../services/location_service.dart';
import '../services/api_service.dart';
import '../services/background_service.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  late AnimationController _animationController;
  late Animation<double> _scaleAnimation;
  bool _isRecording = false;
  bool _isMonitoring = false;
  bool _isBackgroundActive = false;
  final TextEditingController _verificationCodeController = TextEditingController();
  bool _isVerificationDialogShowing = false;
  StreamSubscription<Map<String, dynamic>>? _backgroundStatusSubscription;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 1000),
      vsync: this,
    );
    _scaleAnimation = Tween<double>(
      begin: 1.0,
      end: 1.2,
    ).animate(
      CurvedAnimation(
        parent: _animationController,
        curve: Curves.easeInOut,
      ),
    );
    
    // Listen for verification state changes
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final emergencyProvider = Provider.of<EmergencyProvider>(context, listen: false);
      emergencyProvider.addListener(_checkVerificationState);
      
      // Listen for background service status
      _backgroundStatusSubscription = BackgroundService.instance.statusStream?.listen((status) {
        if (mounted) {
          setState(() {
            _isBackgroundActive = status['status'] == 'monitoring';
          });
        }
      });
      
      // Check if background service is already running
      _isBackgroundActive = BackgroundService.instance.isRunning;

      // Recording auto-stops after 10 seconds — no PIN prompt needed
    });
  }

  @override
  void dispose() {
    _backgroundStatusSubscription?.cancel();
    _verificationCodeController.dispose();
    _animationController.dispose();
    final emergencyProvider = Provider.of<EmergencyProvider>(context, listen: false);
    emergencyProvider.removeListener(_checkVerificationState);
    super.dispose();
  }

  void _showRecordingPinPrompt() {
    if (!mounted) return;
    final pinController = TextEditingController();
    final emergencyProvider = Provider.of<EmergencyProvider>(context, listen: false);
    final appProvider = Provider.of<AppProvider>(context, listen: false);

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.fiber_manual_record, color: Colors.red, size: 20),
            SizedBox(width: 8),
            Expanded(child: Text('Recording in Progress')),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Emergency audio is being recorded. Enter your security PIN to stop recording.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: pinController,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Security PIN',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.lock),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Continue Recording'),
          ),
          ElevatedButton(
            onPressed: () async {
              final result = await emergencyProvider.confirmEmergencyCode(
                pinCode: pinController.text,
                userId: appProvider.userId,
              );
              if ((result == 'success' || result == 'expired') && context.mounted) {
                Navigator.of(context).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Recording stopped and saved')),
                );
              } else if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Invalid PIN')),
                );
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Stop Recording'),
          ),
        ],
      ),
    );
  }

  void _checkVerificationState() {
    if (!mounted) return;
    
    final emergencyProvider = Provider.of<EmergencyProvider>(context, listen: false);
    
    // Show dialog if verification is pending and dialog not already showing
    if (emergencyProvider.isVerificationPending && !_isVerificationDialogShowing) {
      _isVerificationDialogShowing = true;
      _showVerificationDialog(emergencyProvider);
    } else if (!emergencyProvider.isVerificationPending && _isVerificationDialogShowing) {
      // Close dialog if verification is no longer pending
      _isVerificationDialogShowing = false;
      if (Navigator.canPop(context)) {
        Navigator.of(context).pop();
      }
    }
  }
  
  void _showVerificationDialog(EmergencyProvider provider) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.warning, color: Colors.red, size: 32),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                'DISTRESS DETECTED',
                style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'ML model detected a potential distress signal!',
              style: TextStyle(fontSize: 16),
            ),
            SizedBox(height: 16),
            Text(
              'Enter your 4-digit safety code within ${provider.verificationSecondsRemaining}s to cancel alerts.',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
            SizedBox(height: 20),
            TextField(
              controller: _verificationCodeController,
              keyboardType: TextInputType.number,
              maxLength: 4,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Safety Code',
                hintText: '****',
                border: OutlineInputBorder(),
                counterText: '',
              ),
            ),
            SizedBox(height: 12),
            Consumer<EmergencyProvider>(
              builder: (context, ep, _) => Text(
                'Time remaining: ${ep.verificationSecondsRemaining}s',
                style: TextStyle(
                  color: ep.verificationSecondsRemaining <= 30 ? Colors.red : Colors.orange,
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              _isVerificationDialogShowing = false;
              Navigator.of(context).pop();
            },
            child: Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              final code = _verificationCodeController.text;
              if (code.length == 4) {
                final appProvider = Provider.of<AppProvider>(context, listen: false);
                final result = await provider.confirmEmergencyCode(
                  pinCode: code,
                  userId: appProvider.userId,
                );
                if (mounted) {
                  if (result == 'success') {
                    _isVerificationDialogShowing = false;
                    Navigator.of(context).pop();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Verification successful! Alerts cancelled.'),
                        backgroundColor: Colors.green,
                      ),
                    );
                  } else if (result == 'expired') {
                    _isVerificationDialogShowing = false;
                    Navigator.of(context).pop();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Verification window expired. Emergency resolved.'),
                        backgroundColor: Colors.orange,
                      ),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Invalid code. Try again.'),
                        backgroundColor: Colors.red,
                      ),
                    );
                  }
                }
                _verificationCodeController.clear();
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: Text('Verify Code'),
          ),
        ],
      ),
    ).then((_) {
      _isVerificationDialogShowing = false;
      _verificationCodeController.clear();
    });
  }

  void _toggleMonitoring() async {
    final emergencyProvider = Provider.of<EmergencyProvider>(context, listen: false);
    
    if (!_isMonitoring) {
      // Start monitoring
      setState(() {
        _isMonitoring = true;
      });
      _animationController.repeat(reverse: true);
      
      // Start real-time monitoring
      await emergencyProvider.startRealtimeMonitoring();

      // Enable location tracking
      await LocationService.instance.startLocationTracking();

      // Start voice trigger if enabled
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      final settings = await ApiService.instance.getUserSettings(appProvider.userId);
      if (settings['voice_activation'] == true) {
        emergencyProvider.configureVoiceTrigger(
          triggerWord: settings['voice_trigger_word'] ?? 'help',
          triggerThreshold: settings['voice_trigger_count'] ?? 4,
        );
        await emergencyProvider.startVoiceTrigger();
      }
      
    } else {
      // Stop monitoring
      setState(() {
        _isMonitoring = false;
      });
      _animationController.stop();
      _animationController.reset();
      
      // Stop monitoring
      await emergencyProvider.stopRealtimeMonitoring();
      await LocationService.instance.stopLocationTracking();
      await emergencyProvider.stopVoiceTrigger();
    }
  }

  void _handleManualEmergency() async {
    print('[HomeScreen] Emergency button clicked');
    
    // Show confirmation dialog FIRST
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Send emergency alert?'),
        content: const Text(
          'This will notify your saved emergency contacts immediately with your current location.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Yes, send alert'),
          ),
        ],
      ),
    );
    
    if (confirmed != true) {
      print('[HomeScreen] Emergency alert cancelled by user');
      return;
    }
    
    print('[HomeScreen] User confirmed, sending alert...');
    
    // Now send the actual alert
    await _sendEmergencyAlert();
  }

  Future<void> _sendEmergencyAlert() async {
    try {
      // Show loading indicator
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sending emergency alert...')),
        );
      }
      
      print('[HomeScreen] Getting FRESH location for emergency alert...');
      // Force fresh location read - don't use cache for emergency alerts
      final position = await LocationService.instance.getCurrentLocation(forceFresh: true);
      final location = {
        'lat': position?.latitude ?? 0.0,
        'lng': position?.longitude ?? 0.0,
      };
      print('[HomeScreen] Fresh location obtained: lat=${location['lat']}, lng=${location['lng']}');
      if (position == null) {
        print('[HomeScreen] WARNING: Could not get fresh location! Alert will be sent with default (0,0)');
      }
      
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      
      print('[HomeScreen] Fetching contacts...');
      final contacts = await ApiService.instance.getEmergencyContacts(appProvider.userId);
      print('[HomeScreen] contacts count=${contacts.length}');
      
      print('[HomeScreen] Calling sendEmergencyAlert API...');
      final result = await ApiService.instance.sendEmergencyAlert(
        contacts: contacts,
        location: location,
        customMessage: 'EMERGENCY: Manual panic button activated from home screen!',
      );
      print('[HomeScreen] sendEmergencyAlert result=$result');

      if (result != null && mounted) {
        // Update emergency provider state
        final emergencyProvider = Provider.of<EmergencyProvider>(context, listen: false);
        emergencyProvider.triggerEmergency();
        
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Emergency alert sent to all contacts'),
            backgroundColor: Colors.green,
          ),
        );
        
        // Show success dialog
        _showEmergencySuccessDialog();
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to send emergency alert'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      print('[HomeScreen] Error sending alert: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    }
  }

  void _showEmergencySuccessDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.check_circle, color: Colors.green),
              SizedBox(width: 8),
              Text('Emergency Alert Sent'),
            ],
          ),
          content: const Text(
            'Emergency alert has been sent to your emergency contacts with your current location.',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
              },
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.background,
      appBar: AppBar(
        title: const Text(
          'Critical Situation Detection',
          style: TextStyle(
            fontWeight: FontWeight.bold,
          ),
        ),
        centerTitle: true,
        elevation: 0,
        backgroundColor: Colors.transparent,
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () {
              Navigator.pushNamed(context, '/settings');
            },
          ),
        ],
      ),
      body: Consumer<EmergencyProvider>(
        builder: (context, emergencyProvider, child) {
          return Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Status Header
                StatusIndicator(
                  isMonitoring: _isMonitoring,
                  isEmergency: emergencyProvider.currentEmergency != null,
                ),
                
                // Background Status Indicator
                if (_isMonitoring && _isBackgroundActive)
                  Container(
                    margin: const EdgeInsets.symmetric(vertical: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.green.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.green, width: 1),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.battery_charging_full, color: Colors.green, size: 16),
                        const SizedBox(width: 8),
                        Text(
                          'Background monitoring active - works when screen locked',
                          style: TextStyle(
                            color: Colors.green.shade700,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                
                const SizedBox(height: 32),
                
                // Monitoring Control
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _toggleMonitoring,
                        icon: _isMonitoring
                            ? const Icon(Icons.stop)
                            : const Icon(Icons.play_arrow),
                        label: Text(_isMonitoring ? 'Stop Monitoring' : 'Start Monitoring'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _isMonitoring 
                              ? Colors.red
                              : Colors.green,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            vertical: 16,
                            horizontal: 24,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                
                const SizedBox(height: 24),
                
                // Audio Visualizer
                Expanded(
                  flex: 2,
                  child: AudioVisualizer(
                    isActive: _isMonitoring,
                    animationController: _animationController,
                  ),
                ),
                
                const SizedBox(height: 24),
                
                // Emergency Button
                AnimatedBuilder(
                  animation: _scaleAnimation,
                  builder: (context, child) {
                    return Transform.scale(
                      scale: _isMonitoring ? _scaleAnimation.value : 1.0,
                      child: EmergencyButton(
                        onPressed: _handleManualEmergency,
                        isActive: _isMonitoring,
                      ),
                    );
                  },
                ),
                
                const SizedBox(height: 16),
                
                // Status Text
                Consumer<EmergencyProvider>(
                  builder: (context, provider, child) {
                    if (provider.currentEmergency != null) {
                      return Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.red.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.red.withOpacity(0.3)),
                        ),
                        child: Column(
                          children: [
                            const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.warning, color: Colors.red),
                                SizedBox(width: 8),
                                Text(
                                  'EMERGENCY DETECTED',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.red,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Severity: ${provider.currentEmergency!['severity'] ?? 'Unknown'}',
                              style: const TextStyle(fontSize: 16),
                            ),
                            Text(
                              'Time: ${provider.currentEmergency!['timestamp'] ?? 'Unknown'}',
                              style: const TextStyle(fontSize: 14, color: Colors.grey),
                            ),
                          ],
                        ),
                      );
                    } else if (_isMonitoring) {
                      return Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.green.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.green.withOpacity(0.3)),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.hearing, color: Colors.green),
                            SizedBox(width: 8),
                            Text(
                              'Listening for emergency sounds...',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                                color: Colors.green,
                              ),
                            ),
                          ],
                        ),
                      );
                    } else {
                      return Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.grey.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey.withOpacity(0.3)),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.pause_circle_filled, color: Colors.grey),
                            SizedBox(width: 8),
                            Text(
                              'Monitoring paused',
                              style: TextStyle(
                                fontSize: 16,
                                color: Colors.grey,
                              ),
                            ),
                          ],
                        ),
                      );
                    }
                  },
                ),
                
                const SizedBox(height: 16),
                
                // Additional Actions
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    TextButton.icon(
                      onPressed: () {
                        Navigator.pushNamed(context, '/history');
                      },
                      icon: const Icon(Icons.history),
                      label: const Text('History'),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.pushNamed(context, '/settings');
                      },
                      icon: const Icon(Icons.settings),
                      label: const Text('Settings'),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
