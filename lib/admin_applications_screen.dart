import 'package:flutter/material.dart';

import 'admin_account_deletion_screen.dart';
import 'admin_application_review_screen.dart';
import 'admin_driver_api.dart';

class AdminApplicationsScreen extends StatefulWidget {
  const AdminApplicationsScreen({super.key, required this.token});

  final String token;

  @override
  State<AdminApplicationsScreen> createState() =>
      _AdminApplicationsScreenState();
}

class _AdminApplicationsScreenState extends State<AdminApplicationsScreen> {
  late final _api = AdminDriverApi(widget.token);
  late Future<List<Map<String, dynamic>>> _applications;

  @override
  void initState() {
    super.initState();
    _applications = _api.listPending();
  }

  Future<void> _openApplication(int driverId) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            AdminApplicationReviewScreen(api: _api, driverId: driverId),
      ),
    );
    if (mounted) _refresh();
  }

  void _refresh() {
    final applications = _api.listPending();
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
            tooltip: 'Account deletion requests',
            icon: const Icon(Icons.manage_accounts_outlined),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => AdminAccountDeletionScreen(api: _api),
              ),
            ),
          ),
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
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        _openApplication(application['driver_user_id'] as int),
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
