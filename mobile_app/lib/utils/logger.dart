import 'dart:developer' as dev;
import 'package:flutter/foundation.dart';

class Logger {
  static void info(String message) {
    if (kDebugMode) {
      dev.log(message, name: 'INFO');
    }
  }

  static void warning(String message) {
    if (kDebugMode) {
      dev.log(message, name: 'WARNING');
    }
  }

  static void error(String message, [dynamic error, StackTrace? stackTrace]) {
    if (kDebugMode) {
      dev.log(message, name: 'ERROR', error: error, stackTrace: stackTrace);
    }
  }

  static void debug(String message) {
    if (kDebugMode) {
      dev.log(message, name: 'DEBUG');
    }
  }
}


