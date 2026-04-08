import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart';
import 'dart:async';
import '../utils/logger.dart';

class LocationService {
  static final LocationService _instance = LocationService._internal();
  static LocationService get instance => _instance;
  
  LocationService._internal();
  
  static Future<bool> initialize() async {
    try {
      // Check location service permissions
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          Logger.error('Location permissions denied');
          return false;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        Logger.error('Location permissions permanently denied');
        return false;
      }

      Logger.info('LocationService initialized successfully');
      return true;
    } catch (e) {
      Logger.error('Failed to initialize LocationService: $e');
      return false;
    }
  }

  Position? _currentPosition;
  DateTime? _lastLocationUpdate;
  StreamSubscription<Position>? _positionStream;
  bool _isTracking = false;

  Position? get currentPosition => _currentPosition;
  bool get isTracking => _isTracking;

  /// Get current location - always forces a fresh GPS reading for accuracy
  /// forceRefresh: If true, clears cache and forces fresh GPS reading (default: true for emergencies)
  Future<Position?> getCurrentLocation({bool forceFresh = true}) async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        Logger.error('Location services are disabled');
        throw 'Location services are disabled';
      }

      // For emergency alerts, clear cached position to force fresh GPS reading
      if (forceFresh) {
        Logger.info('Forcing fresh location read - clearing cache to ensure accurate current location');
        final oldLocation = _currentPosition;
        if (oldLocation != null) {
          Logger.info('Previous cached location was: lat=${oldLocation.latitude}, lng=${oldLocation.longitude}');
        }
        _currentPosition = null; // Clear cache to force fresh read
      }

      // Always call getCurrentPosition to get fresh GPS reading
      // This ensures we get the most recent location, not a cached one
      Position freshPosition = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 15), // 15 second timeout for fresh GPS
      );
      
      // Update cache with fresh position
      _currentPosition = freshPosition;
      _lastLocationUpdate = DateTime.now();
      
      Logger.info('Fresh location obtained: lat=${freshPosition.latitude}, lng=${freshPosition.longitude}');
      Logger.info('Location accuracy: ${freshPosition.accuracy}m, timestamp: ${freshPosition.timestamp}');
      
      // Log time since last update to help debug stale location issues
      if (_lastLocationUpdate != null) {
        final timeSinceUpdate = DateTime.now().difference(_lastLocationUpdate!);
        Logger.info('Location is fresh (just updated ${timeSinceUpdate.inMilliseconds}ms ago)');
      }
      
      return _currentPosition;
    } catch (e) {
      Logger.error('Failed to get current location: $e');
      // For emergency alerts, don't use stale cached location
      if (forceFresh && _currentPosition != null) {
        Logger.warning('Could not get fresh location, but have cached location from ${_lastLocationUpdate}');
        Logger.warning('Cached location: lat=${_currentPosition!.latitude}, lng=${_currentPosition!.longitude}');
        Logger.warning('NOT returning cached location for emergency to prevent sending stale data');
        return null; // Return null instead of stale cache
      }
      return null;
    }
  }

  Future<void> startLocationTracking({
    Duration interval = const Duration(seconds: 5),
    LocationAccuracy accuracy = LocationAccuracy.high,
    Function(Position)? onLocationUpdate,
  }) async {
    try {
      if (_isTracking) {
        Logger.warning('Location tracking already active');
        return;
      }

      // Check permissions
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.always) {
        permission = await Geolocator.requestPermission();
        if (permission != LocationPermission.always) {
          Logger.error('Location permission required for background tracking');
          return;
        }
      }

      _positionStream = Geolocator.getPositionStream(
        locationSettings: LocationSettings(
          accuracy: accuracy,
          distanceFilter: 10, // Update every 10 meters
        ),
      ).listen((Position position) {
        _currentPosition = position;
        Logger.info('Location updated: ${position.toString()}');
        onLocationUpdate?.call(position);
      });

      _isTracking = true;
      Logger.info('Location tracking started');

    } catch (e) {
      Logger.error('Failed to start location tracking: $e');
      _isTracking = false;
    }
  }

  Future<void> stopLocationTracking() async {
    try {
      await _positionStream?.cancel();
      _positionStream = null;
      _isTracking = false;
      
      Logger.info('Location tracking stopped');
    } catch (e) {
      Logger.error('Failed to stop location tracking: $e');
    }
  }

  // Emergency location tracking
  StreamSubscription<Position>? _emergencyPositionStream;
  bool _isEmergencyTracking = false;
  String? _currentIncidentId;

  bool get isEmergencyTracking => _isEmergencyTracking;
  String? get currentIncidentId => _currentIncidentId;

  Future<void> startEmergencyLocationTracking({
    required String incidentId,
    required Function(Position) onLocationUpdate,
    Duration interval = const Duration(seconds: 10),
  }) async {
    try {
      if (_isEmergencyTracking) {
        Logger.warning('Emergency location tracking already active');
        return;
      }

      _currentIncidentId = incidentId;
      _isEmergencyTracking = true;

      Logger.info('Starting emergency location tracking for incident $incidentId');
      Logger.info('Update interval: ${interval.inSeconds} seconds');

      // Start high-frequency GPS tracking for emergencies
      _emergencyPositionStream = Geolocator.getPositionStream(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.best, // Highest accuracy for emergencies
          distanceFilter: 5, // Update every 5 meters
          timeLimit: Duration(seconds: 15), // 15 second timeout
        ),
      ).listen(
        (Position position) {
          Logger.info('Emergency location update: lat=${position.latitude}, lng=${position.longitude}, accuracy=${position.accuracy}m');
          onLocationUpdate(position);
        },
        onError: (error) {
          Logger.error('Emergency location stream error: $error');
        },
      );

      Logger.info('Emergency location tracking started successfully');
    } catch (e) {
      Logger.error('Failed to start emergency location tracking: $e');
      _isEmergencyTracking = false;
      _currentIncidentId = null;
    }
  }

  Future<void> stopEmergencyLocationTracking() async {
    try {
      await _emergencyPositionStream?.cancel();
      _emergencyPositionStream = null;
      _isEmergencyTracking = false;
      
      Logger.info('Emergency location tracking stopped for incident $_currentIncidentId');
      _currentIncidentId = null;
    } catch (e) {
      Logger.error('Failed to stop emergency location tracking: $e');
    }
  }


  Future<Map<String, dynamic>?> getLocationAddress() async {
    try {
      if (_currentPosition == null) {
        await getCurrentLocation(forceFresh: false); // Allow cache for address lookup
      }

      if (_currentPosition == null) {
        Logger.error('No location available');
        return null;
      }

      List<Placemark> placemarks = await placemarkFromCoordinates(
        _currentPosition!.latitude,
        _currentPosition!.longitude,
      );

      if (placemarks.isNotEmpty) {
        Placemark place = placemarks[0];
        
        return {
          'latitude': _currentPosition!.latitude,
          'longitude': _currentPosition!.longitude,
          'address': _formatAddress(place),
          'street': place.street,
          'city': place.locality,
          'country': place.country,
          'postalCode': place.postalCode,
        };
      }

      return {
        'latitude': _currentPosition!.latitude,
        'longitude': _currentPosition!.longitude,
        'address': 'Unknown Address',
      };
    } catch (e) {
      Logger.error('Failed to get location address: $e');
      return null;
    }
  }

  String _formatAddress(Placemark place) {
    List<String> parts = [];
    
    if (place.street != null && place.street!.isNotEmpty) {
      parts.add(place.street!);
    }
    if (place.locality != null && place.locality!.isNotEmpty) {
      parts.add(place.locality!);
    }
    if (place.administrativeArea != null && place.administrativeArea!.isNotEmpty) {
      parts.add(place.administrativeArea!);
    }
    if (place.country != null && place.country!.isNotEmpty) {
      parts.add(place.country!);
    }
    
    return parts.join(', ');
  }

  Future<double?> getDistanceToEmergencyServices() async {
    try {
      // This would calculate distance to nearest emergency services
      // For demo purposes, return a mock distance
      // In production, you'd integrate with emergency service APIs
      return 2.5; // Mock distance in kilometers
    } catch (e) {
      Logger.error('Failed to calculate distance to emergency services: $e');
      return null;
    }
  }

  void dispose() {
    stopLocationTracking();
  }
}

// Helper function for static initialization
Future<void> initialize() async {
  await LocationService.initialize();
}

Future<void> startLocationTracking() async {
  await LocationService.instance.startLocationTracking();
}

Future<void> stopLocationTracking() async {
  await LocationService.instance.stopLocationTracking();
}

Future<Position?> getCurrentLocation({bool forceFresh = true}) async {
  return await LocationService.instance.getCurrentLocation(forceFresh: forceFresh);
}


