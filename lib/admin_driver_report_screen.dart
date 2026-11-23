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
  late var _report = widget.api.dailyDriverReport();

  void _refresh({DateTime? day}) {
    setState(() {
      if (day != null) {
        _day = day;
        _driver = null;
      }
      _report = widget.api.dailyDriverReport(day: _day);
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

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Daily driver report'),
      actions: [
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
          final day = DateTime.parse(report['day'] as String);
          final drivers = (report['drivers'] as List)
              .cast<Map<String, dynamic>>();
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
