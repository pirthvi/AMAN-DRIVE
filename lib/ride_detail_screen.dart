import 'package:flutter/material.dart';

import 'ride_api.dart';

class RideDetailScreen extends StatefulWidget {
  const RideDetailScreen({
    super.key,
    required this.api,
    required this.rideId,
    required this.driver,
  });

  final RideApi api;
  final int rideId;
  final bool driver;

  @override
  State<RideDetailScreen> createState() => _RideDetailScreenState();
}

class _RideDetailScreenState extends State<RideDetailScreen> {
  late Future<Map<String, dynamic>> _ride;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _ride = widget.api.getRide(widget.rideId);
  }

  void _refresh() {
    final ride = widget.api.getRide(widget.rideId);
    setState(() {
      _ride = ride;
    });
  }

  Future<void> _advance(Future<void> Function(int) action) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await action(widget.rideId);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        _refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ride details'),
        actions: [
          IconButton(
            onPressed: _saving ? null : _refresh,
            tooltip: 'Refresh status',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: FutureBuilder<Map<String, dynamic>>(
          future: _ride,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                child: Text('Could not load ride. ${snapshot.error}'),
              );
            }
            final ride = snapshot.requireData;
            final status = ride['status'] as String;
            final latitude = ride['pickup_latitude'] as num?;
            final longitude = ride['pickup_longitude'] as num?;
            return ListView(
              padding: const EdgeInsets.all(24),
              children: [
                ListTile(
                  title: const Text('Pickup'),
                  subtitle: Text(ride['pickup'] as String),
                ),
                if (latitude != null && longitude != null)
                  ListTile(
                    title: const Text('GPS pickup'),
                    subtitle: Text(
                      '${latitude.toStringAsFixed(5)}, '
                      '${longitude.toStringAsFixed(5)}',
                    ),
                  ),
                ListTile(
                  title: const Text('Drop-off'),
                  subtitle: Text(ride['dropoff'] as String),
                ),
                ListTile(
                  title: const Text('Status'),
                  subtitle: Text(status.replaceAll('_', ' ')),
                ),
                if (widget.driver && status == 'accepted')
                  FilledButton(
                    onPressed: _saving
                        ? null
                        : () => _advance(widget.api.start),
                    child: const Text('Start ride'),
                  ),
                if (widget.driver && status == 'in_progress')
                  FilledButton(
                    onPressed: _saving
                        ? null
                        : () => _advance(widget.api.complete),
                    child: const Text('Complete ride'),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
