import 'package:flutter/material.dart';

import 'fare_offers_screen.dart';
import 'ride_api.dart';
import 'ride_detail_screen.dart';

const _outcomes = {
  'pending': 'Waiting for customer selection',
  'selected': 'Selected · Fare confirmation pending',
  'not_selected': 'Customer chose another driver',
  'closed': 'Offers closed',
  'cancelled': 'Customer cancelled the booking',
  'accepted': 'Fare locked',
  'in_progress': 'Ride in progress',
  'completed': 'Ride completed',
};

class DriverQuotesScreen extends StatefulWidget {
  const DriverQuotesScreen({super.key, required this.api});

  final RideApi api;

  @override
  State<DriverQuotesScreen> createState() => _DriverQuotesScreenState();
}

class _DriverQuotesScreenState extends State<DriverQuotesScreen> {
  final _quotes = <Map<String, dynamic>>[];
  int? _nextBeforeId;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({int? beforeId}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.api.driverQuotes(beforeId: beforeId);
      if (!mounted) return;
      setState(() {
        if (beforeId == null) _quotes.clear();
        _quotes.addAll(page.quotes);
        _nextBeforeId = page.nextBeforeId;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(int rideId) async {
    final openRide = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            FareOffersScreen(api: widget.api, rideId: rideId, driver: true),
      ),
    );
    if (!mounted) return;
    if (openRide == true) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              RideDetailScreen(api: widget.api, rideId: rideId, driver: true),
        ),
      );
    }
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('My fare offers'),
      actions: [
        IconButton(
          tooltip: 'Refresh my fare offers',
          onPressed: _loading ? null : () => _load(),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_loading) const LinearProgressIndicator(),
          for (final quote in _quotes)
            Card(
              child: ListTile(
                title: Text(
                  'Ride #${quote['ride_id']} · PKR ${((quote['amount_paisa'] as int) / 100).toStringAsFixed(2)}',
                ),
                subtitle: Text(_outcomes[quote['outcome']] ?? 'Offer sent'),
                onTap: _loading ? null : () => _open(quote['ride_id'] as int),
                trailing: const Icon(Icons.chevron_right),
              ),
            ),
          if (_failed)
            const Text('Could not load your fare offers. Refresh to retry.'),
          if (!_loading && !_failed && _quotes.isEmpty)
            const Text('You have not sent any fare offers yet.'),
          if (_nextBeforeId case final cursor?)
            TextButton(
              onPressed: _loading ? null : () => _load(beforeId: cursor),
              child: const Text('Load older offers'),
            ),
        ],
      ),
    ),
  );
}
