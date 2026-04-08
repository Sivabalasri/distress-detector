import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'firebase_options.dart';
import 'screens/splash_screen.dart';
import 'screens/home_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/emergency_screen.dart';
import 'screens/history_screen.dart';
import 'screens/recordings_screen.dart';
import 'services/audio_service.dart';
import 'services/location_service.dart';
import 'services/api_service.dart';
import 'services/background_service.dart';
import 'providers/app_provider.dart';
import 'providers/auth_provider.dart' as app_auth;
import 'providers/emergency_provider.dart';
import 'theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  // Initialize services
  await _initializeServices();
  
  runApp(const CriticalSituationApp());
}

Future<void> _initializeServices() async {
  // Initialize Firebase with generated options
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await FirebaseAuth.instance.setLanguageCode('en');
  // Initialize services
  await AudioService.initialize();
  await LocationService.initialize();
  await ApiService.initialize();
}

class CriticalSituationApp extends StatefulWidget {
  const CriticalSituationApp({super.key});

  @override
  State<CriticalSituationApp> createState() => _CriticalSituationAppState();
}

class _CriticalSituationAppState extends State<CriticalSituationApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    
    // Restore background monitoring if it was active before app closed
    WidgetsBinding.instance.addPostFrameCallback((_) {
      BackgroundService.instance.restoreMonitoringState();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    
    // Handle app lifecycle changes
    switch (state) {
      case AppLifecycleState.resumed:
        // App resumed - background service continues
        break;
      case AppLifecycleState.paused:
        // App paused - background service continues
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        // Background service handles these states
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AppProvider()),
        ChangeNotifierProvider(create: (_) => app_auth.AuthProvider()),
        ChangeNotifierProvider(create: (_) => EmergencyProvider()),
      ],
      child: MaterialApp(
        title: 'Critical Situation Detection',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.system,
        home: const AuthScreen(),
        routes: {
          '/onboarding': (context) => const OnboardingScreen(),
          '/auth': (context) => const AuthScreen(),
          '/home': (context) => const HomeScreen(),
          '/settings': (context) => const SettingsScreen(),
          '/emergency': (context) => const EmergencyScreen(),
          '/history': (context) => const HistoryScreen(),
          '/recordings': (context) => const RecordingsScreen(),
        },
      ),
    );
  }
}

// Placeholder screens
class OnboardingScreen extends StatelessWidget {
  const OnboardingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Welcome')),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.security, size: 100, color: Colors.blue),
            const SizedBox(height: 24),
            const Text(
              'Critical Situation Detection',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                'Stay safe with real-time distress detection and emergency alerts',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, color: Colors.grey),
              ),
            ),
            const SizedBox(height: 48),
            ElevatedButton(
              onPressed: () => Navigator.pushReplacementNamed(context, '/home'),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 16),
              ),
              child: const Text('Get Started'),
            ),
          ],
        ),
      ),
    );
  }
}

class AuthScreen extends StatelessWidget {
  const AuthScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const _AuthForm();
  }
}

class _AuthForm extends StatefulWidget {
  const _AuthForm({super.key});

  @override
  State<_AuthForm> createState() => _AuthFormState();
}

class _AuthFormState extends State<_AuthForm> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLogin = true;
  bool _isSubmitting = false;
  bool _obscurePassword = true;
  String? _errorText;
  String? _statusText;

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSubmitting = true);
    final auth = Provider.of<app_auth.AuthProvider>(context, listen: false);
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    bool ok = false;
    if (_isLogin) {
      ok = await auth.signIn(email, password);
    } else {
      ok = await auth.signUp(email, password);
    }
    setState(() {
      _isSubmitting = false;
      _errorText = ok ? null : (auth.error ?? 'Authentication failed');
      _statusText = ok ? (_isLogin ? 'Welcome back!' : 'Account created!') : null;
    });
    if (ok && mounted) {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null) {
        Provider.of<AppProvider>(context, listen: false).setCurrentUser(uid);
      }
      Navigator.pushReplacementNamed(context, '/home');
    }
  }

  Future<void> _resetPassword() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _errorText = 'Enter a valid email to reset your password.');
      return;
    }
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      setState(() {
        _statusText = 'Password reset email sent to $email';
        _errorText = null;
      });
    } catch (e) {
      setState(() => _errorText = 'Could not send reset email: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_isLogin ? 'Sign in' : 'Create account')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              elevation: 4,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.all(20.0),
                child: Form(
                  key: _formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.security, size: 28),
                          const SizedBox(width: 8),
                          Text(
                            _isLogin ? 'Welcome back' : 'Let’s get started',
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: true, label: Text('Login'), icon: Icon(Icons.login_rounded)),
                          ButtonSegment(value: false, label: Text('Sign up'), icon: Icon(Icons.person_add_alt_1)),
                        ],
                        selected: {_isLogin},
                        onSelectionChanged: (s) => setState(() {
                          _isLogin = s.first;
                          _errorText = null;
                          _statusText = null;
                        }),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _emailController,
                        decoration: const InputDecoration(
                          labelText: 'Email address',
                          prefixIcon: Icon(Icons.alternate_email_rounded),
                        ),
                        keyboardType: TextInputType.emailAddress,
                        validator: (v) => (v == null || v.isEmpty || !v.contains('@')) ? 'Enter a valid email' : null,
                        autofillHints: const [AutofillHints.username],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _passwordController,
                        decoration: InputDecoration(
                          labelText: 'Password',
                          prefixIcon: const Icon(Icons.lock_rounded),
                          suffixIcon: IconButton(
                            icon: Icon(_obscurePassword ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                            onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                          ),
                        ),
                        obscureText: _obscurePassword,
                        validator: (v) => (v == null || v.length < 6) ? 'Minimum 6 characters' : null,
                        autofillHints: const [AutofillHints.password],
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _isSubmitting ? null : _resetPassword,
                          child: const Text('Forgot password?'),
                        ),
                      ),
                      if (_errorText != null) ...[
                        const SizedBox(height: 4),
                        Text(_errorText!, style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w500)),
                      ],
                      if (_statusText != null) ...[
                        const SizedBox(height: 4),
                        Text(_statusText!, style: const TextStyle(color: Colors.green, fontWeight: FontWeight.w500)),
                      ],
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 48,
                        child: ElevatedButton.icon(
                          onPressed: _isSubmitting ? null : _submit,
                          icon: _isSubmitting
                              ? const SizedBox(
                                  width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : Icon(_isLogin ? Icons.login_rounded : Icons.person_add_alt_1_rounded),
                          label: Text(_isLogin ? 'Sign in' : 'Create account'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: const [
                          Expanded(child: Divider()),
                          Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8.0),
                            child: Text('or'),
                          ),
                          Expanded(child: Divider()),
                        ],
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _isSubmitting
                            ? null
                            : () async {
                                await Provider.of<app_auth.AuthProvider>(context, listen: false).signInAnonymously();
                                if (mounted) {
                                  final uid = FirebaseAuth.instance.currentUser?.uid;
                                  if (uid != null) {
                                    Provider.of<AppProvider>(context, listen: false).setCurrentUser(uid);
                                  }
                                  Navigator.pushReplacementNamed(context, '/home');
                                }
                              },
                        icon: const Icon(Icons.visibility_off_rounded),
                        label: const Text('Continue as guest'),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _isSubmitting
                            ? null
                            : () => setState(() {
                                  _isLogin = !_isLogin;
                                  _errorText = null;
                                  _statusText = null;
                                }),
                        child: Text(_isLogin ? "Don't have an account? Sign up" : "Have an account? Sign in"),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}