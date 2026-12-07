import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_config.dart';

class AuthApi {
  static const baseUrl = ApiConfig.apiBaseUrl;
  static const _requestTimeout = Duration(seconds: 90);

  static String _normalizePhone(String input) {
    final phone = input.trim().replaceAll(RegExp(r'[\s()-]'), '');
    if (phone.startsWith('03')) return '+92${phone.substring(1)}';
    if (phone.startsWith('923')) return '+$phone';
    return phone;
  }

  static Future<Map<String, dynamic>> requestOtp(String input) async {
    final phone = _normalizePhone(input);

    if (baseUrl.isEmpty) {
      throw Exception('API_BASE_URL is missing');
    }

    final response = await http
        .post(
          Uri.parse(
            '${baseUrl.replaceAll(RegExp(r'/$'), '')}/auth/request-otp',
          ),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'phone': phone}),
        )
        .timeout(_requestTimeout);

    final data = jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        data is Map ? data['detail'].toString() : 'Request failed',
      );
    }
    return Map<String, dynamic>.from(data as Map);
  }

  static Future<Map<String, dynamic>> verifyOtp(
    String input,
    String code,
    String role,
  ) async {
    final phone = _normalizePhone(input);
    if (baseUrl.isEmpty) {
      throw Exception('API_BASE_URL is missing');
    }

    final response = await http
        .post(
          Uri.parse('${baseUrl.replaceAll(RegExp(r'/$'), '')}/auth/verify-otp'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'phone': phone,
            'code': code.trim(),
            'role': role.trim().toLowerCase(),
          }),
        )
        .timeout(_requestTimeout);

    final data = jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        data is Map ? data['detail'].toString() : 'Verification failed',
      );
    }
    return Map<String, dynamic>.from(data as Map);
  }
}
