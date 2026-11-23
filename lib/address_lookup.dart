import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart';

class AddressLookup {
  static bool get available =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static final _geocoder = Geocoding();
  static const _timeout = Duration(seconds: 8);

  static Future<String?> pickupAddress(
    double latitude,
    double longitude,
  ) async {
    final places = await _geocoder
        .placemarkFromCoordinates(latitude, longitude)
        .timeout(_timeout);
    for (final place in places) {
      final address = _format(place);
      if (address.isNotEmpty && address.length <= 500) return address;
    }
    return null;
  }

  static Future<List<String>> destinations(String query) async {
    final places = await _geocoder
        .placemarkFromAddress('$query, Pakistan')
        .timeout(_timeout);
    final addresses = <String>{};
    for (final place in places) {
      final address = _format(place);
      if (address.isNotEmpty && address.length <= 500) addresses.add(address);
      if (addresses.length == 5) break;
    }
    return addresses.toList();
  }

  static Future<Location?> destinationPoint(String address) async {
    final matches = await _geocoder
        .locationFromAddress(address)
        .timeout(_timeout);
    return matches.length == 1 ? matches.single : null;
  }

  static String _format(Placemark place) => {
    for (final value in [
      place.street,
      place.subLocality,
      place.locality,
      place.administrativeArea,
      place.country,
    ])
      if (value != null && value.trim().isNotEmpty) value.trim(),
  }.join(', ');
}
