import 'package:flutter/material.dart';

import 'ride_api.dart';

class DriverCommissionScreen extends StatefulWidget {
  const DriverCommissionScreen({super.key, required this.api});

  final RideApi api;

  @override
  State<DriverCommissionScreen> createState() => _DriverCommissionScreenState();
}

class _DriverCommissionScreenState extends State<DriverCommissionScreen> {
  final _entries = <Map<String, dynamic>>[];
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
      final page = await widget.api.driverCommission(beforeId: beforeId);
      if (!mounted) return;
      setState(() {
        if (beforeId == null) _entries.clear();
        _entries.addAll(page.entries);
        _nextBeforeId = page.nextBeforeId;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _pkr(int paisa) => 'PKR ${(paisa / 100).toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    final dateFormat = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Commission history'),
        actions: [
          IconButton(
            tooltip: 'Refresh history',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : () => _load(),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final entry in _entries)
              Card(
                child: ListTile(
                  title: Text(
                    entry['ride_id'] is int
                        ? 'Ride #${entry['ride_id']}'
                        : 'Completed ride',
                  ),
                  subtitle: Text(
                    '${dateFormat.formatMediumDate(DateTime.parse(entry['recorded_at'] as String).toLocal())}\n'
                    'Agreed fare: ${_pkr(entry['transportation_fare_paisa'] as int)}\n'
                    'Commission recorded: ${_pkr(entry['commission_paisa'] as int)}',
                  ),
                ),
              ),
            if (_loading) const LinearProgressIndicator(),
            if (_failed)
              const Text(
                'Could not load commission history. Please try again.',
              ),
            if (!_loading && !_failed && _entries.isEmpty)
              const Text('No commission has been recorded yet.'),
            if (_nextBeforeId case final cursor?)
              TextButton(
                onPressed: _loading ? null : () => _load(beforeId: cursor),
                child: const Text('Load older entries'),
              ),
          ],
        ),
      ),
    );
  }
}
