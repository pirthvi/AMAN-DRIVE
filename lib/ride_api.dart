import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth_api.dart';

class RideApi {
  const RideApi(this.token);

  final String token;

  Future<List<Map<String, dynamic>>> list({required bool driver}) async {
    final data = await _send(driver ? '/rides/available' : '/rides/mine');
    return (data as List).cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> listAssigned() async {
    final data = await _send('/rides/assigned');
    return (data as List).cast<Map<String, dynamic>>();
  }

  Future<
    ({
      List<Map<String, dynamic>> entries,
      int? nextBeforeId,
      Map<String, dynamic>? balance,
    })
  >
  driverCommission({int? beforeId}) async {
    final data = await _send(
      beforeId == null
          ? '/rides/driver-commission'
          : '/rides/driver-commission?before_id=$beforeId',
    ) as Map<String, dynamic>;
    return (
      entries: (data['entries'] as List).cast<Map<String, dynamic>>(),
      balance: data['balance'] as Map<String, dynamic>?,
      nextBeforeId: data['next_before_id'] as int?,
    );
  }

  Future<({List<Map<String, dynamic>> quotes, int? nextBeforeId})>
  driverQuotes({int? beforeId}) async {
    final data = await _send(
      beforeId == null
          ? '/rides/driver-quotes'
          : '/rides/driver-quotes?before_id=$beforeId',
    ) as Map<String, dynamic>;
    return (
      quotes: (data['quotes'] as List).cast<Map<String, dynamic>>(),
      nextBeforeId: data['next_before_id'] as int?,
    );
  }

  Future<Map<String, dynamic>> getRide(int id) async {
    return await _send('/rides/$id') as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> waitingCharge(int id) async =>
      await _send('/rides/$id/waiting') as Map<String, dynamic>;

  Future<void> requestWaitingCharge(int id, int minutes) async {
    await _send('/rides/$id/waiting', body: {'minutes': minutes});
  }

  Future<void> decideWaitingCharge(int id, {required bool approve}) async {
    await _send(
      '/rides/$id/waiting/decision',
      body: {'decision': approve ? 'approved' : 'declined'},
    );
  }

  Future<Map<String, dynamic>> destinationChange(int id) async =>
      await _send('/rides/$id/destination-change') as Map<String, dynamic>;

  Future<void> proposeDestination(
    int id,
    String address,
    double latitude,
    double longitude,
  ) async {
    await _send(
      '/rides/$id/destination-change',
      body: {
        'dropoff': address,
        'destination': {'latitude': latitude, 'longitude': longitude},
      },
    );
  }

  Future<void> decideDestination(int id, {required bool approve}) async {
    await _send(
      '/rides/$id/destination-change/decision',
      body: {'decision': approve ? 'approved' : 'declined'},
    );
  }

  Future<void> start(int id) async {
    await _send('/rides/$id/start', body: const {});
  }

  Future<void> complete(int id) async {
    await _send('/rides/$id/complete', body: const {});
  }

  Future<void> request(String pickup, String dropoff) async {
    await _send('/rides', body: {'pickup': pickup, 'dropoff': dropoff});
  }

  Future<({int id, bool negotiated})> bookRide({
    required String pickup,
    required String dropoff,
    required String mode,
    required String vehicle,
    double? pickupLatitude,
    double? pickupLongitude,
    int? offerPaisa,
    ({double latitude, double longitude})? destination,
  }) async {
    final ride = await _send(
      '/rides',
      body: {
        'pickup': pickup,
        'dropoff': dropoff,
        'booking_mode': mode,
        'vehicle_type': vehicle,
        'pickup_latitude': ?pickupLatitude,
        'pickup_longitude': ?pickupLongitude,
        'offer_paisa': ?offerPaisa,
        if (offerPaisa != null && destination != null && pickupLatitude != null)
          'multi_offer': true,
        if (destination != null)
          'destination_point': {
            'latitude': destination.latitude,
            'longitude': destination.longitude,
          },
      },
    ) as Map<String, dynamic>;
    return (id: ride['id'] as int, negotiated: ride['offer'] != null);
  }

  Future<Map<String, dynamic>> fareOffers(int id) async =>
      await _send('/rides/$id/offers') as Map<String, dynamic>;

  Future<void> counterFare(int id, int offerId, int amountPaisa) async {
    await _send(
      '/rides/$id/offers',
      body: {'previous_offer_id': offerId, 'amount_paisa': amountPaisa},
    );
  }

  Future<void> assentToFare(
    int id,
    int offerId,
    double latitude,
    double longitude, {
    int? expectedCommissionBps,
    int? quotePaisa,
  }) async {
    await _send(
      '/rides/$id/offers/driver-assent',
      body: {
        'offer_id': offerId,
        'expected_commission_bps': ?expectedCommissionBps,
        'quote_paisa': ?quotePaisa,
        'driver_location': {'latitude': latitude, 'longitude': longitude},
      },
    );
  }

  Future<void> selectDriverQuote(int id, int quoteId) async {
    await _send('/rides/$id/offers/select-driver', body: {'quote_id': quoteId});
  }

  Future<void> cancelFareBooking(int id) async {
    await _send('/rides/$id/offers/cancel', body: const {});
  }

  Future<void> skipFare(int id, int offerId) async {
    await _send('/rides/$id/offers/skip', body: {'offer_id': offerId});
  }

  Future<void> rejectFare(int id, int offerId) async {
    await _send('/rides/$id/offers/reject', body: {'offer_id': offerId});
  }

  Future<void> lockFare(int id, int offerId) async {
    await _send('/rides/$id/offers/lock', body: {'offer_id': offerId});
  }

  Future<void> accept(int id) async {
    await _send('/rides/$id/accept', body: const {});
  }

  Future<({num distanceMeters, int? amountPaisa})> routePreview({
    required double pickupLatitude,
    required double pickupLongitude,
    required double destinationLatitude,
    required double destinationLongitude,
    required String mode,
    required String? vehicle,
  }) async {
    final result = await _send(
      '/rides/route-preview',
      body: {
        'pickup': {'latitude': pickupLatitude, 'longitude': pickupLongitude},
        'destination': {
          'latitude': destinationLatitude,
          'longitude': destinationLongitude,
        },
        if (vehicle != null) 'booking_mode': mode,
        'vehicle_type': ?vehicle,
      },
    ) as Map<String, dynamic>;
    final fare = result['fare'] as Map<String, dynamic>?;
    return (
      distanceMeters: result['distance_meters'] as num,
      amountPaisa: fare?['amount_paisa'] as int?,
    );
  }

  Future<Map<String, dynamic>> dailyDriverReport({DateTime? day}) async {
    final query = day == null
        ? ''
        : '?day=${day.toIso8601String().split('T').first}';
    return await _send('/admin/pricing/daily-driver-report$query')
        as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> overdueDriverCommission() async =>
      await _send('/admin/pricing/overdue-driver-commission')
          as Map<String, dynamic>;

  Future<List<Map<String, dynamic>>> unpaidDriverCommission(
    int driverId,
  ) async {
    final result = await _send(
      '/admin/pricing/drivers/$driverId/unpaid-commission',
    ) as Map<String, dynamic>;
    return (result['entries'] as List).cast<Map<String, dynamic>>();
  }

  Future<void> recordDriverCommissionPayment(int driverId, int entryId) async {
    await _send(
      '/admin/pricing/drivers/$driverId/commission/$entryId/record-payment',
      body: const {},
    );
  }

  Future<Map<String, dynamic>?> pricingRule(
    String mode,
    String vehicle, {
    Map<String, Object?>? update,
  }) async {
    final result = await _send(
      '/admin/pricing/fare-rules/$mode/$vehicle',
      body: update,
    ) as Map<String, dynamic>;
    return result['rule'] as Map<String, dynamic>?;
  }

  Future<List<Map<String, dynamic>>> returnRules(String vehicle) async {
    final data = await _send(
      '/admin/pricing/return-rules/$vehicle',
    ) as Map<String, dynamic>;
    return (data['rules'] as List).cast<Map<String, dynamic>>();
  }

  Future<void> saveReturnRule(
    String vehicle,
    Map<String, Object?> update,
  ) async {
    await _send('/admin/pricing/return-rules/$vehicle', body: update);
  }

  Future<bool> isApprovedDriver() async {
    final account = await _send('/auth/me') as Map<String, dynamic>;
    return account['driver_approval'] == 'approved';
  }

  Future<void> requestAccountDeletion() async {
    await _send('/auth/account-deletion-request', body: const {});
  }

  Future<dynamic> _send(String path, {Map<String, Object?>? body}) async {
    final base = AuthApi.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) throw Exception('Server address missing.');
    final uri = Uri.parse('$base$path');
    final headers = {'Authorization': 'Bearer $token'};
    final response =
        await (body == null
                ? http.get(uri, headers: headers)
                : http.post(
                    uri,
                    headers: {...headers, 'Content-Type': 'application/json'},
                    body: jsonEncode(body),
                  ))
            .timeout(const Duration(seconds: 15));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      String? detail;
      try {
        final data = jsonDecode(response.body);
        if (data is Map && data['detail'] is String) {
          detail = data['detail'] as String;
        }
      } on FormatException {
        // The server may return a non-JSON error page.
      }
      throw Exception(
        detail ?? 'Request failed (HTTP ${response.statusCode}).',
      );
    }
    return jsonDecode(response.body);
  }
}
