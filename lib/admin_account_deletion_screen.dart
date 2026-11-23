import 'package:flutter/material.dart';

import 'admin_driver_api.dart';

class AdminAccountDeletionScreen extends StatefulWidget {
  const AdminAccountDeletionScreen({super.key, required this.api});

  final AdminDriverApi api;

  @override
  State<AdminAccountDeletionScreen> createState() =>
      _AdminAccountDeletionScreenState();
}

class _AdminAccountDeletionScreenState
    extends State<AdminAccountDeletionScreen> {
  late Future<List<Map<String, dynamic>>> _requests = widget.api
      .listDeletionRequests();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Account deletion requests'),
        actions: [
          IconButton(
            tooltip: 'Refresh requests',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              setState(() => _requests = widget.api.listDeletionRequests());
            },
          ),
        ],
      ),
      body: SafeArea(
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _requests,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return const Center(child: Text('Could not load requests.'));
            }
            final requests = snapshot.requireData;
            if (requests.isEmpty) {
              return const Center(child: Text('No pending deletion requests.'));
            }
            final localizations = MaterialLocalizations.of(context);
            return ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: requests.length,
              itemBuilder: (context, index) {
                final request = requests[index];
                final requestedAt = DateTime.parse(
                  request['requested_at'] as String,
                ).toLocal();
                final date = localizations.formatShortDate(requestedAt);
                final time = localizations.formatTimeOfDay(
                  TimeOfDay.fromDateTime(requestedAt),
                );
                final activeRide = request['has_active_ride'] as bool?;
                final rideStatus = switch (activeRide) {
                  true => 'Active ride',
                  false => 'No active rides',
                  null => 'Ride status unavailable',
                };
                return ListTile(
                  title: Text('Account #${request['user_id']}'),
                  subtitle: Text('$date · $time\n$rideStatus'),
                  isThreeLine: true,
                  trailing: const Text('Pending'),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
