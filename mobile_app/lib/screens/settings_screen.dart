import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../providers/auth_provider.dart' as app_auth;
import '../providers/app_provider.dart';
import '../services/api_service.dart';
import '../utils/logger.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _autoReport = true;
  bool _notifyContacts = true;
  bool _voiceActivation = true;
  double _detectionThreshold = 0.7;  // Default 70% to reduce false positives
  String _emergencyNumber = '911';
  String _voiceTriggerWord = 'help';
  int _voiceTriggerCount = 4;
  List<Map<String, dynamic>> _emergencyContacts = [];
  bool _isLoading = true;
  bool _hasEmergencyPin = false;
  bool _isSavingPin = false;
  final TextEditingController _currentPinController = TextEditingController();
  final TextEditingController _newPinController = TextEditingController();
  final TextEditingController _confirmPinController = TextEditingController();
  final TextEditingController _triggerWordController = TextEditingController(text: 'help');
  String? _pinMessage;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _currentPinController.dispose();
    _newPinController.dispose();
    _confirmPinController.dispose();
    _triggerWordController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    try {
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      final settings = await ApiService.instance.getUserSettings(appProvider.userId);
      
      if (settings.isNotEmpty) {
        setState(() {
          _autoReport = settings['auto_report'] ?? true;
          _notifyContacts = settings['notify_contacts'] ?? true;
          _voiceActivation = settings['voice_activation'] ?? true;
          _detectionThreshold = (settings['detection_threshold'] ?? 0.7).toDouble();  // Default 70%
          _emergencyNumber = settings['emergency_number'] ?? '911';
          _voiceTriggerWord = settings['voice_trigger_word'] ?? 'help';
          _voiceTriggerCount = settings['voice_trigger_count'] ?? 4;
          _triggerWordController.text = _voiceTriggerWord;
          _hasEmergencyPin = settings['has_emergency_pin'] ?? false;
          _isLoading = false;
        });
      }

      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
      
      _loadEmergencyContacts();
    } catch (e) {
      Logger.error('Failed to load settings: $e');
      setState(() => _isLoading = false);
    }
  }

  Future<void> _loadEmergencyContacts() async {
    try {
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      final contacts = await ApiService.instance.getEmergencyContacts(appProvider.userId);
      
      setState(() {
        _emergencyContacts = contacts
            .map((contact) => Map<String, dynamic>.from(contact))
            .map((contact) {
              contact['id'] = contact['id'] ?? contact['phone'] ?? contact['email'] ?? DateTime.now().millisecondsSinceEpoch.toString();
              return contact;
            })
            .toList();
      });
    } catch (e) {
      Logger.error('Failed to load emergency contacts: $e');
    }
  }

  Future<void> _saveSettings() async {
    try {
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      
      final updated = await ApiService.instance.updateUserSettings(
        userId: appProvider.userId,
        settings: {
          'auto_report': _autoReport,
          'notify_contacts': _notifyContacts,
          'voice_activation': _voiceActivation,
          'detection_threshold': _detectionThreshold,
          'emergency_number': _emergencyNumber,
          'voice_trigger_word': _voiceTriggerWord,
          'voice_trigger_count': _voiceTriggerCount,
        },
      );
      
      if (updated != null && mounted) {
        setState(() {
          _autoReport = updated['auto_report'] ?? _autoReport;
          _notifyContacts = updated['notify_contacts'] ?? _notifyContacts;
          _voiceActivation = updated['voice_activation'] ?? _voiceActivation;
          _detectionThreshold = (updated['detection_threshold'] ?? _detectionThreshold).toDouble();
          _emergencyNumber = updated['emergency_number'] ?? _emergencyNumber;
          _hasEmergencyPin = updated['has_emergency_pin'] ?? _hasEmergencyPin;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Settings saved successfully')),
        );
      }
    } catch (e) {
      Logger.error('Failed to save settings: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to save settings')),
        );
      }
    }
  }

  Future<void> _saveSafetyCode() async {
    final newPin = _newPinController.text.trim();
    final confirmPin = _confirmPinController.text.trim();
    final currentPin = _currentPinController.text.trim();

    if (newPin.length != 4 || int.tryParse(newPin) == null) {
      setState(() {
        _pinMessage = 'Code must be exactly 4 digits.';
      });
      return;
    }

    if (newPin != confirmPin) {
      setState(() {
        _pinMessage = 'Confirmation code does not match.';
      });
      return;
    }

    setState(() {
      _isSavingPin = true;
      _pinMessage = null;
    });

    try {
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      final updated = await ApiService.instance.updateUserSettings(
        userId: appProvider.userId,
        settings: {},
        newPin: newPin,
        currentPin: _hasEmergencyPin ? currentPin : null,
      );

      if (mounted) {
        setState(() {
          _isSavingPin = false;
          if (updated != null) {
            _hasEmergencyPin = updated['has_emergency_pin'] ?? true;
            _pinMessage = 'Safety code saved successfully.';
            _currentPinController.clear();
            _newPinController.clear();
            _confirmPinController.clear();
          } else {
            _pinMessage = 'Failed to save safety code.';
          }
        });
      }
    } catch (e) {
      Logger.error('Failed to save safety code: $e');
      final errorStr = e.toString();
      if (errorStr.contains('Current code verification failed') && mounted) {
        // PIN exists on server but UI didn't know — offer force reset
        setState(() {
          _isSavingPin = false;
          _hasEmergencyPin = true; // Sync state
        });
        final shouldReset = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Safety Code Already Set'),
            content: const Text(
              'A safety code already exists. Enter your current code above, or reset to set a new one.\n\nResetting will replace the existing code.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.orange),
                child: const Text('Reset Code'),
              ),
            ],
          ),
        );
        if (shouldReset == true) {
          await _forceResetPin(newPin);
        }
      } else if (mounted) {
        setState(() {
          _isSavingPin = false;
          _pinMessage = 'Failed to save safety code: ${errorStr.replaceAll('Exception: ', '')}';
        });
      }
    }
  }

  Future<void> _forceResetPin(String newPin) async {
    try {
      setState(() {
        _isSavingPin = true;
        _pinMessage = null;
      });
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      final updated = await ApiService.instance.updateUserSettings(
        userId: appProvider.userId,
        settings: {},
        newPin: newPin,
        forceReset: true,
      );
      if (mounted) {
        setState(() {
          _isSavingPin = false;
          if (updated != null) {
            _hasEmergencyPin = updated['has_emergency_pin'] ?? true;
            _pinMessage = 'Safety code reset successfully.';
            _currentPinController.clear();
            _newPinController.clear();
            _confirmPinController.clear();
          } else {
            _pinMessage = 'Failed to reset safety code.';
          }
        });
      }
    } catch (e) {
      Logger.error('Failed to force reset safety code: $e');
      if (mounted) {
        setState(() {
          _isSavingPin = false;
          _pinMessage = 'Failed to reset safety code.';
        });
      }
    }
  }

  Future<void> _removeSafetyCode() async {
    setState(() {
      _isSavingPin = true;
      _pinMessage = null;
    });

    try {
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      final updated = await ApiService.instance.updateUserSettings(
        userId: appProvider.userId,
        settings: {},
        removePin: true,
      );

      if (mounted) {
        setState(() {
          _isSavingPin = false;
          if (updated != null) {
            _hasEmergencyPin = false;
            _pinMessage = 'Safety code removed.';
            _currentPinController.clear();
            _newPinController.clear();
            _confirmPinController.clear();
          } else {
            _pinMessage = 'Failed to remove safety code.';
          }
        });
      }
    } catch (e) {
      Logger.error('Failed to remove safety code: $e');
      if (mounted) {
        setState(() {
          _isSavingPin = false;
          _pinMessage = 'Failed to remove safety code.';
        });
      }
    }
  }

  Future<void> _addEmergencyContact() async {
    final nameController = TextEditingController();
    final phoneController = TextEditingController();
    final emailController = TextEditingController();
    
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add Emergency Contact'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: 'Name',
                hintText: 'Enter contact name',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: phoneController,
              decoration: const InputDecoration(
                labelText: 'Phone Number',
                hintText: 'Enter phone number',
              ),
              keyboardType: TextInputType.phone,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: emailController,
              decoration: const InputDecoration(
                labelText: 'Email (optional)',
                hintText: 'Enter email address',
              ),
              keyboardType: TextInputType.emailAddress,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    
    if (result == true && nameController.text.isNotEmpty &&
        (phoneController.text.isNotEmpty || emailController.text.isNotEmpty)) {
      try {
        final appProvider = Provider.of<AppProvider>(context, listen: false);
        final success = await ApiService.instance.addEmergencyContact(
          userId: appProvider.userId,
          contact: {
            'name': nameController.text,
            if (phoneController.text.isNotEmpty) 'phone': phoneController.text,
            if (emailController.text.isNotEmpty) 'email': emailController.text,
            'type': 'personal',
          },
        );
        
        if (success) {
          _loadEmergencyContacts();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Contact added successfully')),
            );
          }
        } else if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to add contact')),
          );
        }
      } catch (e) {
        Logger.error('Failed to add contact: $e');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to add contact')),
          );
        }
      }
    }
  }

  Future<void> _deleteEmergencyContact(String contactId) async {
    try {
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      final success = await ApiService.instance.deleteEmergencyContact(
        userId: appProvider.userId,
        contactId: contactId,
      );
      if (success) {
        await _loadEmergencyContacts();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Emergency contact removed')),
          );
        }
      }
    } catch (e) {
      Logger.error('Failed to delete contact: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to delete contact')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        actions: [
          IconButton(
            icon: const Icon(Icons.save),
            onPressed: _saveSettings,
            tooltip: 'Save Settings',
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Sign out',
            onPressed: () async {
              try {
                await FirebaseAuth.instance.signOut();
                // Clear app auth provider state
                if (mounted) {
                  Provider.of<app_auth.AuthProvider>(context, listen: false).logout();
                  Provider.of<AppProvider>(context, listen: false).setCurrentUser(null);
                  if (mounted) {
                    Navigator.pushNamedAndRemoveUntil(context, '/auth', (route) => false);
                  }
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Sign out failed: $e')),
                  );
                }
              }
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildSectionHeader('Detection Settings'),
          SwitchListTile(
            title: const Text('Auto Report'),
            subtitle: const Text('Automatically report detected emergencies'),
            value: _autoReport,
            onChanged: (value) => setState(() => _autoReport = value),
          ),
          SwitchListTile(
            title: const Text('Notify Contacts'),
            subtitle: const Text('Send alerts to emergency contacts'),
            value: _notifyContacts,
            onChanged: (value) => setState(() => _notifyContacts = value),
          ),
          SwitchListTile(
            title: const Text('Voice Activation'),
            subtitle: const Text('Enable voice keyword detection for emergency'),
            value: _voiceActivation,
            onChanged: (value) => setState(() => _voiceActivation = value),
          ),
          if (_voiceActivation) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: TextField(
                controller: _triggerWordController,
                decoration: const InputDecoration(
                  labelText: 'Trigger Word',
                  helperText: 'Say this word repeatedly to trigger an emergency alert',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.mic),
                ),
                onChanged: (value) {
                  setState(() => _voiceTriggerWord = value.trim().toLowerCase());
                },
              ),
            ),
            const SizedBox(height: 12),
            ListTile(
              title: Text('Repeat Count: $_voiceTriggerCount times'),
              subtitle: Text(
                'Say "$_voiceTriggerWord" $_voiceTriggerCount times within 30 seconds to trigger alert',
                style: const TextStyle(fontSize: 12),
              ),
              leading: const Icon(Icons.repeat),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Slider(
                value: _voiceTriggerCount.toDouble(),
                min: 2,
                max: 10,
                divisions: 8,
                label: '$_voiceTriggerCount times',
                onChanged: (value) {
                  setState(() => _voiceTriggerCount = value.toInt());
                },
              ),
            ),
          ],
          const Divider(height: 32),
          _buildSectionHeader('Detection Sensitivity'),
          ListTile(
            title: Text('Sensitivity: ${(_detectionThreshold * 100).toInt()}%'),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _detectionThreshold >= 0.8
                      ? 'Very Low (fewer false alarms, may miss some)'
                      : _detectionThreshold >= 0.7
                          ? 'Low (recommended - fewer false positives)'
                          : _detectionThreshold >= 0.6
                              ? 'Medium (balanced)'
                              : _detectionThreshold >= 0.5
                                  ? 'High (more sensitive, may trigger false alarms)'
                                  : 'Very High (many false alarms)',
                  style: TextStyle(
                    fontSize: 12,
                    color: _detectionThreshold >= 0.7 ? Colors.green : Colors.orange,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 8),
                Slider(
                  value: _detectionThreshold,
                  min: 0.5,
                  max: 0.95,
                  divisions: 9,
                  label: '${(_detectionThreshold * 100).toInt()}%',
                  onChanged: (value) => setState(() => _detectionThreshold = value),
                ),
                const SizedBox(height: 4),
                Text(
                  'Higher values = fewer false alarms but may miss some distress.\nRecommended: 70-80%',
                  style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                ),
              ],
            ),
          ),
          const Divider(height: 32),
          _buildSectionHeader('Safety Code'),
          const Text(
            'Add a 4-digit code to cancel emergency alerts within the verification window.',
            style: TextStyle(fontSize: 14, color: Colors.black54),
          ),
          const SizedBox(height: 12),
          if (_hasEmergencyPin)
            const Text(
              'Safety code enabled',
              style: TextStyle(color: Colors.green, fontWeight: FontWeight.w600),
            ),
          if (_hasEmergencyPin) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _currentPinController,
              decoration: const InputDecoration(
                labelText: 'Current Code',
                counterText: '',
              ),
              maxLength: 4,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            ),
          ],
          TextField(
            controller: _newPinController,
            decoration: const InputDecoration(
              labelText: 'New 4-digit Code',
              counterText: '',
            ),
            maxLength: 4,
            obscureText: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _confirmPinController,
            decoration: const InputDecoration(
              labelText: 'Confirm Code',
              counterText: '',
            ),
            maxLength: 4,
            obscureText: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          ),
          if (_pinMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              _pinMessage!,
              style: TextStyle(
                color: _pinMessage!.toLowerCase().contains('fail') ? Colors.red : Colors.green,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              ElevatedButton(
                onPressed: _isSavingPin ? null : _saveSafetyCode,
                child: _isSavingPin
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save Code'),
              ),
              const SizedBox(width: 12),
              if (_hasEmergencyPin)
                TextButton(
                  onPressed: _isSavingPin ? null : _removeSafetyCode,
                  child: const Text('Remove Code'),
                ),
            ],
          ),
          const Divider(height: 32),
          _buildSectionHeader('Emergency Contacts'),
          ..._emergencyContacts.map((contact) => ListTile(
            leading: const CircleAvatar(child: Icon(Icons.person)),
            title: Text(contact['name'] ?? 'Unknown'),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (contact['phone'] != null) Text('${contact['phone']}'),
                if (contact['email'] != null) Text('${contact['email']}'),
              ],
            ),
            trailing: IconButton(
              icon: const Icon(Icons.delete, color: Colors.red),
              onPressed: () {
                final contactId = contact['id'] as String?;
                if (contactId != null) {
                  _deleteEmergencyContact(contactId);
                }
              },
            ),
          )),
          ListTile(
            leading: const CircleAvatar(child: Icon(Icons.add)),
            title: const Text('Add Emergency Contact'),
            onTap: _addEmergencyContact,
          ),
          const Divider(height: 32),
          _buildSectionHeader('Emergency Services'),
          ListTile(
            leading: const Icon(Icons.phone),
            title: const Text('Emergency Number'),
            subtitle: Text(_emergencyNumber),
            trailing: const Icon(Icons.edit),
            onTap: () {
              // Edit emergency number
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.bold,
          color: Colors.blue,
        ),
      ),
    );
  }
}

