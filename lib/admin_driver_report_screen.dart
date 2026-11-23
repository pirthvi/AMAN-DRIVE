import 'package:flutter/material.dart';

import 'ride_api.dart';

class AdminDriverReportScreen extends StatefulWidget {
  const AdminDriverReportScreen({super.key, required this.api});

  final RideApi api;

  @override
  State<AdminDriverReportScreen> createState() =>
      _AdminDriverReportScreenState();
}

class _AdminDriverReportScreenState extends State<AdminDriverReportScreen> {
  DateTime? _day;
  int? _driver;
  bool _overdue = false;
  late var _report = widget.api.dailyDriverReport();

  void _refresh({DateTime? day, bool? overdue}) {
    setState(() {
      if (day != null) {
        _day = day;
        _driver = null;
      }
      _overdue = overdue ?? _overdue;
      _report = _overdue
          ? widget.api.overdueDriverCommission()
          : widget.api.dailyDriverReport(day: _day);
    });
  }

  Future<void> _chooseDay(DateTime current) async {
    final now = DateTime.now().toUtc().add(const Duration(hours: 5));
    final today = DateTime(now.year, now.month, now.day);
    final day = await showDatePicker(
      context: context,
      initialDate: current.isAfter(today) ? today : current,
      currentDate: today,
      firstDate: DateTime(2000),
      lastDate: today,
    );
    if (mounted && day != null) _refresh(day: day);
  }

  String _name(Map<String, dynamic> driver) {
    final name = (driver['driver_name'] as String?)?.trim();
    final id = 'Driver #${driver['driver_user_id']}';
    return name == null || name.isEmpty ? id : '$name · $id';
  }

  String _pkr(int paisa) =>
      'PKR ${paisa ~/ 100}.${(paisa % 100).toString().padLeft(2, '0')}';

  Future<void> _showCommission(Map<String, dynamic> driver) async {
    final driverId = driver['driver_user_id'] as int;
    try {
      final entries = await widget.api.unpaidDriverCommission(driverId);
      if (!mounted) return;
      final entry = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('Unpaid commission · ${_name(driver)}'),
          children: [
            if (entries.isEmpty)
              const ListTile(title: Text('No unpaid commission.')),
            for (final row in entries)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, row),
                child: Text(
                  'Ride #${row['ride_id'] ?? '—'} · ${_pkr(row['commission_paisa'] as int)}',
                ),
              ),
          ],
        ),
      );
      if (!mounted || entry == null) return;
      final received = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Confirm payment received'),
          content: Text(
            'Record ${_pkr(entry['commission_paisa'] as int)} as received?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Record payment'),
            ),
          ],
        ),
      );
      if (received != true) return;
      await widget.api.recordDriverCommissionPayment(
        driverId,
        entry['id'] as int,
      );
      if (mounted) {
        if (_overdue) _refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Commission payment recorded.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not update commission. Try again.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_overdue ? 'Overdue commission' : 'Daily driver report'),
      actions: [
        IconButton(
          tooltip: _overdue ? 'Daily ride totals' : 'Overdue commission',
          onPressed: () => _refresh(overdue: !_overdue),
          icon: Icon(
            _overdue ? Icons.calendar_today_outlined : Icons.pending_actions,
          ),
        ),
        IconButton(
          tooltip: 'Refresh report',
          onPressed: () => _refresh(),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: FutureBuilder<Map<String, dynamic>>(
        future: _report,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return const Center(
              child: Text('Could not load the report. Refresh to retry.'),
            );
          }

          final report = snapshot.requireData;
          final drivers = (report['drivers'] as List)
              .cast<Map<String, dynamic>>();
          if (_overdue) {
            if (drivers.isEmpty) {
              return const Center(child: Text('No overdue driver commission.'));
            }
            return ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: drivers.length,
              itemBuilder: (context, index) {
                final driver = drivers[index];
                return Card(
                  child: ListTile(
                    title: Text(_name(driver)),
                    subtitle: Text(
                      'New rides locked · ${driver['overdue_entries']} overdue\n'
                      '${_pkr(driver['overdue_paisa'] as int)} overdue',
                    ),
                    trailing: IconButton(
                      tooltip: 'View unpaid commission',
                      onPressed: () => _showCommission(driver),
                      icon: const Icon(Icons.receipt_long_outlined),
                    ),
                  ),
                );
              },
            );
          }
          final day = DateTime.parse(report['day'] as String);
          final selected =
              drivers.any((row) => row['driver_user_id'] == _driver)
              ? _driver
              : null;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              OutlinedButton.icon(
                onPressed: () => _chooseDay(day),
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text(
                  '${MaterialLocalizations.of(context).formatMediumDate(day)} · Pakistan time',
                ),
              ),
              if (drivers.isEmpty)
                const Text('No driver activity for this date.')
              else
                DropdownButton<int?>(
                  hint: const Text('All drivers'),
                  isExpanded: true,
                  value: selected,
                  items: [
                    const DropdownMenuItem(child: Text('All drivers')),
                    for (final driver in drivers)
                      DropdownMenuItem(
                        value: driver['driver_user_id'] as int,
                        child: Text(
                          _name(driver),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (id) => setState(() => _driver = id),
                ),
              for (final driver in drivers)
                if (selected == null || selected == driver['driver_user_id'])
                  Card(
                    child: ListTile(
                      title: Text(_name(driver)),
                      trailing: IconButton(
                        tooltip: 'View unpaid commission',
                        onPressed: () => _showCommission(driver),
                        icon: const Icon(Icons.receipt_long_outlined),
                      ),
                      subtitle: Text(
                        '${driver['accepted_rides']} accepted · ${driver['completed_rides']} completed\n'
                        'Recorded fares · ${_pkr(driver['fare_paisa'] as int)}\n'
                        'Commission recorded · ${_pkr(driver['commission_paisa'] as int)}'
                        '${driver['recorded_rides'] != driver['completed_rides'] ? "\nSome completed rides have no recorded fare." : ""}',
                      ),
                    ),
                  ),
            ],
          );
        },
      ),
    ),
  );
}
