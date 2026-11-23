import 'package:flutter/material.dart';

import 'admin_return_rules_screen.dart';
import 'booking_choices.dart';
import 'ride_api.dart';

enum _Unit { pkr, percent, whole, fuel }

const _commission = 'commission_bps';
const _waitingRate = 'waiting_paisa_per_minute';

const _fields = {
  'base_paisa': ('Base fare (PKR)', _Unit.pkr),
  'per_kilometer_paisa': ('Rate per kilometre (PKR)', _Unit.pkr),
  'minimum_paisa': ('Minimum fare (PKR)', _Unit.pkr),
  _commission: ('Platform commission (%)', _Unit.percent),
  _waitingRate: ('Waiting rate per minute (PKR)', _Unit.pkr),
  'fuel_liters_per_100_km': ('Fuel use (litres per 100 km)', _Unit.fuel),
  'fuel_paisa_per_liter': ('Fuel price per litre (PKR)', _Unit.pkr),
  'maintenance_paisa_per_km': ('Maintenance per kilometre (PKR)', _Unit.pkr),
  'tyres_paisa_per_km': ('Tyres per kilometre (PKR)', _Unit.pkr),
  'depreciation_paisa_per_km': ('Depreciation per kilometre (PKR)', _Unit.pkr),
  'earnings_paisa_per_hour': ('Driver earnings per hour (PKR)', _Unit.pkr),
  'pickup_allowance_meters': ('Pickup allowance (metres)', _Unit.whole),
  'pickup_allowance_seconds': ('Pickup allowance (seconds)', _Unit.whole),
};

Object? _parse(String key, String text) {
  final input = text.trim();
  switch (_fields[key]!.$2) {
    case _Unit.pkr:
    case _Unit.percent:
      if (!RegExp(r'^\d{1,8}(\.\d{1,2})?$').hasMatch(input)) return null;
      final parts = input.split('.');
      final paisa =
          int.parse(parts.first) * 100 +
          (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
      if (_fields[key]!.$2 == _Unit.percent) {
        return paisa <= 9999 ? paisa : null;
      }
      if (paisa > 2147483647 ||
          (key == 'earnings_paisa_per_hour' && paisa == 0)) {
        return null;
      }
      return paisa;
    case _Unit.whole:
      if (!RegExp(r'^\d{1,10}$').hasMatch(input)) return null;
      final value = int.parse(input);
      return value <= 2147483647 ? value : null;
    case _Unit.fuel:
      if (!RegExp(r'^\d{1,3}(\.\d{1,4})?$').hasMatch(input)) return null;
      return double.parse(input) <= 100 ? input : null;
  }
}

class AdminPricingScreen extends StatefulWidget {
  const AdminPricingScreen({super.key, required this.api});

  final RideApi api;

  @override
  State<AdminPricingScreen> createState() => _AdminPricingScreenState();
}

class _AdminPricingScreenState extends State<AdminPricingScreen> {
  final _form = GlobalKey<FormState>();
  final _inputs = {
    for (final field in _fields.keys) field: TextEditingController(),
  };
  String _mode = 'local_city';
  String _vehicle = 'bike';
  int? _ruleId;
  bool _busy = false;
  bool _loaded = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final input in _inputs.values) {
      input.dispose();
    }
    super.dispose();
  }

  void _readRule(Map<String, dynamic>? rule) {
    _ruleId = rule?['id'] as int?;
    for (final entry in _inputs.entries) {
      final value =
          rule?[entry.key] ?? (entry.key == _commission ? 1000 : null);
      entry.value.text = value == null
          ? ''
          : (_fields[entry.key]!.$2 == _Unit.pkr ||
                _fields[entry.key]!.$2 == _Unit.percent)
          ? ((value as int) / 100).toStringAsFixed(2)
          : value.toString();
    }
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _loaded = false;
      _error = null;
    });
    try {
      final rule = await widget.api.pricingRule(_mode, _vehicle);
      if (!mounted) return;
      setState(() {
        _readRule(rule);
        _loaded = true;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Apply these rates?'),
        content: Text(
          'New fare calculations for ${bookingVehicles[_vehicle]} in '
          '${bookingModes[_mode]} will use these rates immediately.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Apply rates'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await widget.api.pricingRule(
        _mode,
        _vehicle,
        update: {
          'expected_rule_id': _ruleId,
          for (final entry in _inputs.entries)
            entry.key: _parse(entry.key, entry.value.text),
        },
      );
      if (!mounted) return;
      setState(() => _readRule(saved));
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Rates saved.')));
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _choice(
    String label,
    Map<String, String> options,
    String selected,
    void Function(String) select,
  ) => InputDecorator(
    decoration: InputDecoration(labelText: label),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: selected,
        isExpanded: true,
        items: [
          for (final entry in options.entries)
            DropdownMenuItem(value: entry.key, child: Text(entry.value)),
        ],
        onChanged: _busy
            ? null
            : (value) {
                if (value == null || value == selected) return;
                select(value);
                _load();
              },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Manage fares'),
      actions: [
        IconButton(
          tooltip: 'Reload rates',
          onPressed: _busy ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _choice(
                'Booking mode',
                bookingModes,
                _mode,
                (mode) => _mode = mode,
              ),
              _choice(
                'Vehicle',
                bookingVehicles,
                _vehicle,
                (vehicle) => _vehicle = vehicle,
              ),
              if (_mode == 'city_to_city')
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => AdminReturnRulesScreen(
                              api: widget.api,
                              vehicle: _vehicle,
                            ),
                          ),
                        ),
                  child: const Text('Manage return costs'),
                ),
              if (_busy) const LinearProgressIndicator(),
              if (_error case final error?)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (_loaded) ...[
                if (_ruleId == null)
                  const Text('No rate is set for this choice.'),
                for (final entry in _fields.entries)
                  TextFormField(
                    controller: _inputs[entry.key],
                    enabled: !_busy,
                    keyboardType: TextInputType.numberWithOptions(
                      decimal: entry.value.$2 != _Unit.whole,
                    ),
                    decoration: InputDecoration(
                      labelText: entry.value.$1,
                      helperText: entry.key == _waitingRate
                          ? 'Leave blank if no waiting rate is set.'
                          : entry.key == _commission
                          ? 'Enter 0 to 99.99%.'
                          : null,
                    ),
                    validator: (value) {
                      final text = value?.trim() ?? '';
                      if (entry.key == _waitingRate && text.isEmpty) {
                        return null;
                      }
                      return _parse(entry.key, text) == null
                          ? 'Enter a valid value.'
                          : null;
                    },
                  ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : _save,
                  child: const Text('Review changes'),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
