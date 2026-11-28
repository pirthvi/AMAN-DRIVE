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
  bool _busy = false;

  Future<void> _complete(int userId) async {
    setState(() => _busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Delete account #$userId?'),
          content: const Text(
            'This permanently deletes the account and its driver documents. '
            'Completed rides kept for the other participant will have '
            'pickup and drop-off removed.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete account'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await widget.api.completeAccountDeletion(userId);
      if (!mounted) return;
      setState(() => _requests = widget.api.listDeletionRequests());
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Account deleted.')));
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() => _requests = widget.api.listDeletionRequests());
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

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
                  trailing: TextButton(
                    onPressed: _busy || activeRide != false
                        ? null
                        : () => _complete(request['user_id'] as int),
                    child: const Text('Review deletion'),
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
