import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';

class AuthProvider extends ChangeNotifier {
  bool _isLoggedIn = false;
  String? _userEmail;
  String? _userId;
  String? _error;

  bool get isLoggedIn => _isLoggedIn;
  String? get userEmail => _userEmail;
  String? get userId => _userId;
  String? get error => _error;

  void setLoggedIn(bool loggedIn, {String? email, String? userId}) {
    _isLoggedIn = loggedIn;
    _userEmail = email;
    _userId = userId;
    notifyListeners();
  }

  void logout() {
    FirebaseAuth.instance.signOut();
    _isLoggedIn = false;
    _userEmail = null;
    _userId = null;
    notifyListeners();
  }

  Future<bool> signIn(String email, String password) async {
    try {
      final cred = await FirebaseAuth.instance.signInWithEmailAndPassword(email: email, password: password);
      final user = cred.user;
      _error = null;
      setLoggedIn(true, email: user?.email, userId: user?.uid);
      return true;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<bool> signUp(String email, String password) async {
    try {
      final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(email: email, password: password);
      final user = cred.user;
      _error = null;
      setLoggedIn(true, email: user?.email, userId: user?.uid);
      return true;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<void> signInAnonymously() async {
    try {
      final cred = await FirebaseAuth.instance.signInAnonymously();
      final user = cred.user;
      _error = null;
      setLoggedIn(true, email: null, userId: user?.uid);
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }
}


