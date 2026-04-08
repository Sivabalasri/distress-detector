import 'package:flutter/foundation.dart';

class AppProvider extends ChangeNotifier {
  bool _isInitialized = false;
  bool _isLoading = false;
  String? _currentUser;

  bool get isInitialized => _isInitialized;
  bool get isLoading => _isLoading;
  String? get currentUser => _currentUser;
  String get userId => _currentUser ?? 'guest_user';

  void setInitialized(bool value) {
    _isInitialized = value;
    notifyListeners();
  }

  void setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }

  void setCurrentUser(String? userId) {
    _currentUser = userId;
    notifyListeners();
  }
}


