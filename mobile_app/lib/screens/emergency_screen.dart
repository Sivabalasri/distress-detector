import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/emergency_provider.dart';
import '../providers/app_provider.dart';
import '../services/api_service.dart';
import '../services/location_service.dart';
import '../utils/logger.dart';

class EmergencyScreen extends StatefulWidget {
  const EmergencyScreen({super.key});

  @override
  State<EmergencyScreen> createState() => _EmergencyScreenState();
}

class _EmergencyScreenState extends State<EmergencyScreen> with SingleTickerProviderStateMixin {
  bool _emergencyActive = false;
  late AnimationController _pulseController;
  final TextEditingController _codeController = TextEditingController();
  String? _codeMessage;
  bool _isSubmittingCode = false;
  
  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat(reverse: true);
  }

  Future<void> _confirmAndTriggerEmergency() async {
    if (!mounted) return;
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
            child: const Text('Yes, send'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _triggerEmergency();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _triggerEmergency() async {
    setState(() => _emergencyActive = true);
    
    try {
      // Quick visual feedback
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sending emergency alert...')),
        );
      }
      print('[EmergencyScreen] triggerEmergency: start');
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      final emergencyProvider = Provider.of<EmergencyProvider>(context, listen: false);
      
      // Get current location - FORCE FRESH read for emergency alerts
      print('[EmergencyScreen] Getting FRESH location for emergency alert...');
      final position = await LocationService.instance.getCurrentLocation(forceFresh: true);
      final location = {
        'lat': position?.latitude ?? 0.0,
        'lng': position?.longitude ?? 0.0,
      };
      print('[EmergencyScreen] Fresh location obtained: lat=${location['lat']}, lng=${location['lng']}');
      if (position == null) {
        print('[EmergencyScreen] WARNING: Could not get fresh location! Alert will be sent with default (0,0)');
      }
      
      // Get emergency contacts (optional; backend can fetch if omitted)
      final contacts = await ApiService.instance.getEmergencyContacts(appProvider.userId);
      print('[EmergencyScreen] fetched contacts count=${contacts.length}');
      
      // Send emergency alert (even if contacts list is empty; backend will fetch)
      print('[EmergencyScreen] calling sendEmergencyAlert...');
      final result = await ApiService.instance.sendEmergencyAlert(
        contacts: contacts,
        location: location,
        customMessage: 'EMERGENCY: Manual panic button activated!',
      );
      Logger.info('Emergency send result: $result');
      print('[EmergencyScreen] sendEmergencyAlert result=$result');

      if (result != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Emergency alert sent to all contacts'),
            backgroundColor: Colors.green,
          ),
        );
        
        // Update emergency provider
        emergencyProvider.triggerEmergency();
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to send emergency alert'),
            backgroundColor: Colors.red,
          ),
        );
      }
      
    } catch (e) {
      Logger.error('Emergency trigger failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) {
          setState(() => _emergencyActive = false);
        }
      });
    }
  }

  Future<void> _cancelEmergency() async {
    setState(() => _emergencyActive = false);
    final emergencyProvider = Provider.of<EmergencyProvider>(context, listen: false);
    emergencyProvider.cancelEmergency();
  }

  Future<void> _submitSafetyCode() async {
    final code = _codeController.text.trim();
    if (code.length != 4 || int.tryParse(code) == null) {
      setState(() {
        _codeMessage = 'Enter your 4-digit safety code.';
      });
      return;
    }

    setState(() {
      _isSubmittingCode = true;
      _codeMessage = null;
    });

    final appProvider = Provider.of<AppProvider>(context, listen: false);
    final emergencyProvider = Provider.of<EmergencyProvider>(context, listen: false);

    final result = await emergencyProvider.confirmEmergencyCode(
      pinCode: code,
      userId: appProvider.userId,
    );

    if (!mounted) return;

    setState(() {
      _isSubmittingCode = false;
      if (result == 'success') {
        _codeMessage = 'Code accepted. Alerts cancelled.';
        _codeController.clear();
      } else if (result == 'expired') {
        _codeMessage = 'Verification window expired. Emergency resolved.';
        _codeController.clear();
      } else {
        _codeMessage = 'Code verification failed. Try again.';
      }
    });

    if (result == 'success' || result == 'expired') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Emergency alerts cancelled.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final emergencyProvider = context.watch<EmergencyProvider>();
    final verificationPending = emergencyProvider.isVerificationPending;
    final secondsRemaining = emergencyProvider.verificationSecondsRemaining;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Emergency'),
        backgroundColor: _emergencyActive ? Colors.red : null,
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (verificationPending) ...[
              Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                elevation: 4,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Distress Detected',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.red),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        secondsRemaining > 0
                            ? 'Enter your safety code within ${secondsRemaining}s to cancel notifications.'
                            : 'Verification window expired.',
                        style: const TextStyle(color: Colors.black87),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _codeController,
                        decoration: const InputDecoration(
                          labelText: 'Safety Code',
                          counterText: '',
                        ),
                        maxLength: 4,
                        obscureText: true,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      ),
                      if (_codeMessage != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _codeMessage!,
                          style: TextStyle(
                            color: _codeMessage!.toLowerCase().contains('fail') ? Colors.red : Colors.green,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: secondsRemaining <= 0 || _isSubmittingCode ? null : _submitSafetyCode,
                        icon: _isSubmittingCode
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.check),
                        label: const Text('Confirm Safety Code'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green,
                          minimumSize: const Size(double.infinity, 48),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (_emergencyActive) ...[
              const Icon(
                Icons.warning_amber_rounded,
                size: 100,
                color: Colors.red,
              ),
              const SizedBox(height: 24),
              const Text(
                'EMERGENCY ACTIVATED',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Colors.red,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Alerts being sent to emergency contacts...',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16),
              ),
              const SizedBox(height: 32),
              ElevatedButton(
                onPressed: _cancelEmergency,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.orange,
                  padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
                ),
                child: const Text('Cancel Alert'),
              ),
            ] else ...[
              const Text(
                'Panic Button',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Press and hold the button below\nto send emergency alerts',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, color: Colors.grey),
              ),
              const SizedBox(height: 48),
              AnimatedBuilder(
                animation: _pulseController,
                builder: (context, child) {
                  return Container(
                    width: 200 + (_pulseController.value * 20),
                    height: 200 + (_pulseController.value * 20),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.red.withOpacity(0.1),
                    ),
                    child: child,
                  );
                },
                child: GestureDetector(
                  onLongPress: _confirmAndTriggerEmergency,
                  onTap: _confirmAndTriggerEmergency,
                  child: Container(
                    width: 200,
                    height: 200,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [Colors.red, Colors.deepOrange],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.red,
                          blurRadius: 20,
                          spreadRadius: 5,
                        ),
                      ],
                    ),
                    child: const Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.emergency,
                            size: 60,
                            color: Colors.white,
                          ),
                          SizedBox(height: 8),
                          Text(
                            'HOLD',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 48),
              const Text(
                'Long press to activate emergency mode',
                style: TextStyle(fontSize: 14, color: Colors.grey),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

