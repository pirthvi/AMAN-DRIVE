import 'package:flutter/material.dart';

import 'address_lookup.dart';
import 'ride_api.dart';

typedef _ChargeResult = ({Map<String, dynamic>? data, bool failed});
typedef _RideDetails = ({
  Map<String, dynamic> ride,
  Future<_ChargeResult>? waiting,
  Future<_ChargeResult>? destination,
});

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
  late Future<_RideDetails> _ride;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _ride = _loadRide();
  }

  Future<_RideDetails> _loadRide() async {
    final ride = await widget.api.getRide(widget.rideId);
    final status = ride['status'];
    final showCharges =
        mounted && (status == 'in_progress' || status == 'completed');
    return (
      ride: ride,
      waiting: showCharges ? _loadCharge(widget.api.waitingCharge) : null,
      destination: showCharges
          ? _loadCharge(widget.api.destinationChange)
          : null,
    );
  }

  Future<_ChargeResult> _loadCharge(
    Future<Map<String, dynamic>> Function(int) action,
  ) async {
    try {
      return (data: await action(widget.rideId), failed: false);
    } catch (_) {
      return (data: null, failed: true);
    }
  }

  void _refresh() {
    final ride = _loadRide();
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

  Future<void> _requestWaiting() async {
    final form = GlobalKey<FormState>();
    var text = '';
    final minutes = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Request waiting charge'),
        content: Form(
          key: form,
          child: TextFormField(
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Waiting minutes'),
            onChanged: (value) => text = value.trim(),
            validator: (_) {
              final number = int.tryParse(text);
              return number == null || number < 1 || number > 1440
                  ? 'Enter a whole number from 1 to 1440.'
                  : null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, int.parse(text));
              }
            },
            child: const Text('Send request'),
          ),
        ],
      ),
    );
    if (!mounted || minutes == null) return;
    await _advance((id) => widget.api.requestWaitingCharge(id, minutes));
  }

  Future<void> _proposeDestination() async {
    final form = GlobalKey<FormState>();
    var address = '';
    final proposed = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Propose new destination'),
        content: Form(
          key: form,
          child: TextFormField(
            autofocus: true,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: 'Full address and city',
            ),
            onChanged: (value) => address = value.trim(),
            validator: (_) => address.isEmpty ? 'Enter the new address.' : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, address);
              }
            },
            child: const Text('Send proposal'),
          ),
        ],
      ),
    );
    if (!mounted || proposed == null) return;
    await _advance((id) async {
      final point = await AddressLookup.destinationPoint(proposed);
      if (!mounted) return;
      if (point == null) {
        throw Exception('Enter a more specific destination address.');
      }
      await widget.api.proposeDestination(
        id,
        proposed,
        point.latitude,
        point.longitude,
      );
    });
  }

  Widget _destinationDetails(
    Future<_ChargeResult> future,
    String rideStatus,
  ) => FutureBuilder(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      final result = snapshot.requireData;
      if (result.failed) {
        return const Text(
          'Could not load destination changes. Refresh status to retry.',
        );
      }
      final data = result.data!;
      final request = data['request'] as Map<String, dynamic>?;
      final address = request?['proposed_dropoff'] as String?;
      if (request == null || address == null) {
        if (!widget.driver || data['can_request'] != true) {
          return const SizedBox.shrink();
        }
        if (!AddressLookup.available) {
          return const Text(
            'Use the Android app to look up and propose a new destination.',
          );
        }
        return OutlinedButton(
          onPressed: _saving ? null : _proposeDestination,
          child: const Text('Propose new destination'),
        );
      }

      final status = request['status'] as String;
      final nextFare = _pkr(request['fare_paisa'] as int);
      final currentFare = _pkr(data['original_fare_paisa'] as int);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Text('New destination · $address'),
            subtitle: Text(
              'Original fare $currentFare · Revised fare $nextFare\n'
              '${switch (status) {
                'pending' => 'Awaiting customer approval',
                'approved' => 'Destination change approved',
                'declined' => 'Destination change declined',
                'expired' => 'Ride ended before approval',
                _ => status,
              }}',
            ),
          ),
          if (!widget.driver &&
              rideStatus == 'in_progress' &&
              status == 'pending')
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: _saving
                      ? null
                      : () => _advance(
                          (id) =>
                              widget.api.decideDestination(id, approve: true),
                        ),
                  child: Text('Approve destination · $nextFare'),
                ),
                OutlinedButton(
                  onPressed: _saving
                      ? null
                      : () => _advance(
                          (id) =>
                              widget.api.decideDestination(id, approve: false),
                        ),
                  child: const Text('Decline destination change'),
                ),
              ],
            ),
        ],
      );
    },
  );

  String _pkr(int paisa) => 'PKR ${(paisa / 100).toStringAsFixed(2)}';

  Widget _waitingDetails(Future<_ChargeResult> future, String rideStatus) =>
      FutureBuilder(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator();
          }
          final result = snapshot.requireData;
          if (result.failed) {
            return const Text(
              'Could not load waiting charges. Refresh status to retry.',
            );
          }
          final data = result.data!;
          final fare = data['fare_paisa'] as int?;
          if (fare == null) return const SizedBox.shrink();
          final request = data['request'] as Map<String, dynamic>?;
          final status = request?['status'] as String?;
          final amount = request?['amount_paisa'] as int?;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                title: const Text('Agreed fare'),
                trailing: Text(_pkr(fare)),
              ),
              if (request != null && amount != null)
                ListTile(
                  title: Text('Waiting charge · ${_pkr(amount)}'),
                  subtitle: Text(
                    '${request['minutes']} minutes · ${switch (status) {
                      'pending' => 'Awaiting customer approval',
                      'approved' => 'Approved by customer',
                      'declined' => 'Declined by customer',
                      'expired' => 'Ride ended before approval',
                      _ => status ?? '',
                    }}',
                  ),
                ),
              ListTile(
                title: const Text('Total payable'),
                trailing: Text(_pkr(data['total_paisa'] as int)),
              ),
              if (widget.driver && data['can_request'] == true)
                OutlinedButton(
                  onPressed: _saving ? null : _requestWaiting,
                  child: const Text('Request waiting charge'),
                ),
              if (!widget.driver &&
                  rideStatus == 'in_progress' &&
                  status == 'pending' &&
                  amount != null)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: _saving
                          ? null
                          : () => _advance(
                              (id) => widget.api.decideWaitingCharge(
                                id,
                                approve: true,
                              ),
                            ),
                      child: Text('Approve ${_pkr(amount)}'),
                    ),
                    OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () => _advance(
                              (id) => widget.api.decideWaitingCharge(
                                id,
                                approve: false,
                              ),
                            ),
                      child: const Text('Decline waiting charge'),
                    ),
                  ],
                ),
            ],
          );
        },
      );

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
        child: FutureBuilder<_RideDetails>(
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
            final details = snapshot.requireData;
            final ride = details.ride;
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
                if (details.destination case final destination?)
                  _destinationDetails(destination, status),
                if (details.waiting case final waiting?)
                  _waitingDetails(waiting, status),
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
