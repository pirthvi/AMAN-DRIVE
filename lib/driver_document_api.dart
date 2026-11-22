import 'dart:convert';

import 'package:file_picker/file_picker.dart';

import 'dart:typed_data';

import 'package:http/http.dart' as http;

Future<void> uploadDriverDocument({
  required String token,
  required String type,
  required Uint8List bytes,
}) async {
  const base = String.fromEnvironment('API_BASE_URL');
  if (base.trim().isEmpty) {
    throw Exception('Server address missing.');
  }
  if (token.trim().isEmpty) {
    throw Exception('Please sign in again.');
  }
  if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
    throw Exception('Choose a non-empty file up to 5 MB.');
  }
  bool startsWith(List<int> signature) {
    if (bytes.length < signature.length) return false;
    for (var i = 0; i < signature.length; i++) {
      if (bytes[i] != signature[i]) return false;
    }
    return true;
  }

  final supported =
      startsWith([255, 216, 255]) ||
      startsWith([137, 80, 78, 71, 13, 10, 26, 10]) ||
      startsWith([37, 80, 68, 70, 45]);
  if (!supported) {
    throw Exception('Choose a JPG, PNG or PDF file.');
  }
  final url = Uri.parse(
    '${base.replaceAll(RegExp(r'/+$'), '')}/driver/documents/${Uri.encodeComponent(type)}',
  );
  final response = await http
      .put(
        url,
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': _uploadContentType(bytes),
        },
        body: bytes,
      )
      .timeout(const Duration(seconds: 30));
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw Exception('Upload failed (HTTP ${response.statusCode}).');
  }
}

const driverDocumentTypes = <String, String>{
  'CNIC front': 'cnic_front',
  'CNIC back': 'cnic_back',
  'Driving licence front': 'driving_license_front',
  'Vehicle registration': 'vehicle_registration',
  'Driver selfie': 'driver_selfie',
  'Vehicle front photo': 'vehicle_front',
  'Vehicle rear photo': 'vehicle_rear',
  'Driving licence back': 'driving_license_back',
  'Registration extra pages': 'registration_extra_pages',
  'Vehicle owner authorization': 'owner_authorization',
};

Future<Uint8List> readDriverDocument(PlatformFile file) async {
  final data = BytesBuilder(copy: false);
  await for (final chunk in file.readAsByteStream()) {
    if (data.length + chunk.length > 5 * 1024 * 1024) {
      throw Exception('Maximum file size is 5 MB.');
    }
    data.add(chunk);
  }
  return data.takeBytes();
}

typedef DriverApplicationStatus = ({
  String status,
  String? rejectionReason,
  Map<String, dynamic> details,
  Set<String> uploadedDocumentTypes,
});

Future<DriverApplicationStatus> fetchDriverApplicationStatus(
  String token,
) async {
  const base = String.fromEnvironment('API_BASE_URL');
  if (base.trim().isEmpty || token.trim().isEmpty) {
    throw Exception('Server address or login session missing.');
  }
  final url = Uri.parse(
    '${base.replaceAll(RegExp(r'/+$'), '')}/driver/application',
  );
  final response = await http
      .get(url, headers: {'Authorization': 'Bearer $token'})
      .timeout(const Duration(seconds: 15));
  if (response.statusCode != 200) {
    throw Exception('Status check failed (HTTP ${response.statusCode}).');
  }
  final data = jsonDecode(response.body);
  if (data is! Map<String, dynamic> || data['status'] is! String) {
    throw Exception('Unexpected application status response.');
  }
  final reason = data['rejection_reason'];
  final details = data['details'];
  final uploadedDocuments = data['uploaded_documents'];
  return (
    status: data['status'] as String,
    details: details is Map<String, dynamic>
        ? details
        : const <String, dynamic>{},
    uploadedDocumentTypes: uploadedDocuments is List
        ? uploadedDocuments.whereType<String>().toSet()
        : const <String>{},
    rejectionReason: reason is String && reason.trim().isNotEmpty
        ? reason
        : null,
  );
}

Future<Map<String, dynamic>> submitDriverApplication(
  String token,
  Map<String, dynamic> details,
) async {
  const base = String.fromEnvironment('API_BASE_URL');
  if (base.trim().isEmpty || token.trim().isEmpty) {
    throw Exception('Server address or login session missing.');
  }
  final url = Uri.parse(
    '${base.replaceAll(RegExp(r'/+$'), '')}/driver/application/submit',
  );
  final response = await http
      .post(
        url,
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(details),
      )
      .timeout(const Duration(seconds: 30));
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw Exception('Submission failed (HTTP ${response.statusCode}).');
  }
  final data = jsonDecode(response.body);
  if (data is! Map<String, dynamic> || data['status'] != 'pending') {
    throw Exception(
      'Unexpected submission response. Check application status.',
    );
  }
  return data;
}

String _uploadContentType(List<int> bytes) {
  bool startsWith(List<int> signature) {
    if (bytes.length < signature.length) return false;
    for (var i = 0; i < signature.length; i++) {
      if (bytes[i] != signature[i]) return false;
    }
    return true;
  }

  if (startsWith([0xff, 0xd8, 0xff])) return 'image/jpeg';
  if (startsWith([137, 80, 78, 71, 13, 10, 26, 10])) {
    return 'image/png';
  }
  if (startsWith([37, 80, 68, 70, 45])) return 'application/pdf';
  throw ArgumentError('Unsupported file: select JPEG, PNG or PDF.');
}
