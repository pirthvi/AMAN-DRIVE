import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'auth_api.dart';

class AdminApplicationsScreen extends StatefulWidget {
  const AdminApplicationsScreen({super.key, required this.token});

  final String token;

  @override
  State<AdminApplicationsScreen> createState() =>
      _AdminApplicationsScreenState();
}

class _AdminApplicationsScreenState extends State<AdminApplicationsScreen> {
  late Future<List<Map<String, dynamic>>> _applications;

  @override
  void initState() {
    super.initState();
    _applications = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final base = AuthApi.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) throw Exception('Server address missing.');
    final response = await http
        .get(
          Uri.parse('$base/admin/drivers/applications'),
          headers: {'Authorization': 'Bearer ${widget.token}'},
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode == 403) {
      throw Exception('Admin permission required.');
    }
    if (response.statusCode != 200) {
      throw Exception('Request failed (HTTP ${response.statusCode}).');
    }
    return (jsonDecode(response.body) as List).cast<Map<String, dynamic>>();
  }

  void _refresh() {
    final applications = _load();
    setState(() {
      _applications = applications;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pending driver applications'),
        actions: [
          IconButton(
            onPressed: _refresh,
            tooltip: 'Refresh applications',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _applications,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                child: Text('Could not load applications. ${snapshot.error}'),
              );
            }
            final applications = snapshot.requireData;
            if (applications.isEmpty) {
              return const Center(child: Text('No pending applications.'));
            }
            return ListView.builder(
              padding: const EdgeInsets.all(24),
              itemCount: applications.length,
              itemBuilder: (context, index) {
                final application = applications[index];
                final name = application['full_name'] as String?;
                final city = application['city'] as String?;
                return Card(
                  child: ListTile(
                    title: Text(
                      name ?? 'Driver #${application['driver_user_id']}',
                    ),
                    subtitle: Text(city ?? 'City unavailable'),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
