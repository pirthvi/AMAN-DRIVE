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

  Future<void> request(String pickup, String dropoff) async {
    await _send('/rides', body: {'pickup': pickup, 'dropoff': dropoff});
  }

  Future<void> accept(int id) async {
    await _send('/rides/$id/accept', body: const {});
  }

  Future<bool> isApprovedDriver() async {
    final account = await _send('/auth/me') as Map<String, dynamic>;
    return account['driver_approval'] == 'approved';
  }

  Future<dynamic> _send(String path, {Map<String, String>? body}) async {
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
