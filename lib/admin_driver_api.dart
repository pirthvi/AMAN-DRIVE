import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth_api.dart';

class AdminDriverApi {
  const AdminDriverApi(this.token);

  final String token;

  Future<List<Map<String, dynamic>>> listPending() async {
    final response = await _send('/admin/drivers/applications');
    return (jsonDecode(response.body) as List).cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> listDeletionRequests() async {
    final response = await _send('/auth/admin/account-deletion-requests');
    return (jsonDecode(response.body) as List).cast<Map<String, dynamic>>();
  }

  Future<void> completeAccountDeletion(int userId) async {
    await _send(
      '/auth/admin/account-deletion-requests/$userId/complete',
      body: const {},
    );
  }

  Future<Map<String, dynamic>> application(int driverId) async {
    final response = await _send('/admin/drivers/$driverId/application');
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<http.Response> document(int driverId, String type) =>
      _send('/admin/drivers/$driverId/documents/${Uri.encodeComponent(type)}');

  Future<void> review(
    int driverId, {
    required String decision,
    required String reason,
    required bool documentsReviewed,
    required int revision,
  }) async {
    await _send(
      '/auth/admin/drivers/$driverId/review',
      body: {
        'decision': decision,
        'reason': reason,
        'documents_reviewed': documentsReviewed,
        'expected_revision': revision,
      },
    );
  }

  Future<http.Response> _send(String path, {Map<String, Object>? body}) async {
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
            .timeout(const Duration(seconds: 20));
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response;
    }
    String? detail;
    try {
      final data = jsonDecode(response.body);
      if (data is Map && data['detail'] is String) {
        detail = data['detail'] as String;
      }
    } on FormatException {
      // Non-JSON errors use the HTTP status.
    }
    throw Exception(detail ?? 'Request failed (HTTP ${response.statusCode}).');
  }
}
