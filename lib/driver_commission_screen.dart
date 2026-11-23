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
  Map<String, dynamic>? _balance;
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
        _balance = page.balance;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _pkr(int paisa) => 'PKR ${(paisa / 100).toStringAsFixed(2)}';

  String _pakistanTime(BuildContext context, String value) {
    final date = DateTime.parse(value).toUtc().add(const Duration(hours: 5));
    final format = MaterialLocalizations.of(context);
    return '${format.formatMediumDate(date)}, '
        '${format.formatTimeOfDay(TimeOfDay.fromDateTime(date))} PKT';
  }

  String _paymentStatus(BuildContext context, Map<String, dynamic> entry) {
    if (entry['paid_at'] case final String paidAt) {
      return '\nPaid: ${_pakistanTime(context, paidAt)}';
    }
    if (entry['commission_paisa'] == 0) return '';
    if (entry['due_at'] case final String dueAt) {
      return '\nPayment due: ${_pakistanTime(context, dueAt)}';
    }
    return '';
  }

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
            if (_balance case final balance? when !_failed)
              Card(
                child: ListTile(
                  title: Text(
                    'Unpaid commission: ${_pkr(balance['unpaid_paisa'] as int)}',
                  ),
                  subtitle: Text(
                    [
                      if (balance['next_due_at'] case final String dueAt)
                        'Oldest payment deadline: ${_pakistanTime(context, dueAt)}',
                      if (balance['rides_locked'] == true) 'New rides are locked. Ask AMAN DRIVE to confirm your overdue payment.',
                    ].join('\n'),
                  ),
                ),
              ),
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
                    'Commission recorded: ${_pkr(entry['commission_paisa'] as int)}'
                    '${_paymentStatus(context, entry)}',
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
