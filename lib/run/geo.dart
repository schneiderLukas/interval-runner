import 'dart:math';

const _earthRadius = 6371000.0;

double _rad(double deg) => deg * pi / 180;

/// Great-circle distance in meters between two coordinates.
double haversineMeters(double lat1, double lon1, double lat2, double lon2) {
  final dLat = _rad(lat2 - lat1);
  final dLon = _rad(lon2 - lon1);
  final a = sin(dLat / 2) * sin(dLat / 2) +
      cos(_rad(lat1)) * cos(_rad(lat2)) * sin(dLon / 2) * sin(dLon / 2);
  return 2 * _earthRadius * asin(min(1.0, sqrt(a)));
}

/// Moves [meters] east from a point (good enough for short simulated tracks).
(double, double) moveEast(double lat, double lon, double meters) =>
    (lat, lon + meters / (_earthRadius * cos(_rad(lat))) * 180 / pi);

/// One GPS fix.
class LocationSample {
  const LocationSample({
    required this.time,
    required this.lat,
    required this.lon,
    this.accuracy = 5,
    this.altitude,
  });

  final DateTime time;
  final double lat;
  final double lon;

  /// Horizontal accuracy in meters (smaller is better).
  final double accuracy;
  final double? altitude;
}
