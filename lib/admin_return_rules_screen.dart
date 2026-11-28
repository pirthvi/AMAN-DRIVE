import 'package:flutter/material.dart';

import 'booking_choices.dart';
import 'ride_api.dart';

class AdminReturnRulesScreen extends StatefulWidget {
  const AdminReturnRulesScreen({
    super.key,
    required this.api,
    required this.vehicle,
  });

  final RideApi api;
  final String vehicle;

  @override
  State<AdminReturnRulesScreen> createState() => _AdminReturnRulesScreenState();
}

class _AdminReturnRulesScreenState extends State<AdminReturnRulesScreen> {
  late var _rules = widget.api.returnRules(widget.vehicle);

  void _reload() {
    setState(() {
      _rules = widget.api.returnRules(widget.vehicle);
    });
  }

  Future<void> _edit([Map<String, dynamic>? rule]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _ReturnRuleEditor(
          api: widget.api,
          vehicle: widget.vehicle,
          rule: rule,
        ),
      ),
    );
    if (mounted && saved == true) _reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('Return costs · ${bookingVehicles[widget.vehicle]}'),
      actions: [
        IconButton(
          tooltip: 'Reload return rules',
          onPressed: _reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: _rules,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('${snapshot.error}'));
          }
          final rules = snapshot.requireData;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              OutlinedButton.icon(
                onPressed: () => _edit(),
                icon: const Icon(Icons.add),
                label: const Text('Add route rule'),
              ),
              if (rules.isEmpty)
                const Text('No return rules for this vehicle.'),
              for (final rule in rules)
                ListTile(
                  title: Text(rule['route_key'] as String),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _edit(rule),
                ),
            ],
          );
        },
      ),
    ),
  );
}

const _areas = {'origin': 'Pickup area', 'destination': 'Destination area'};
const _bounds = {
  'south': 'South latitude',
  'north': 'North latitude',
  'west': 'West longitude',
  'east': 'East longitude',
};

class _ReturnRuleEditor extends StatefulWidget {
  const _ReturnRuleEditor({
    required this.api,
    required this.vehicle,
    this.rule,
  });

  final RideApi api;
  final String vehicle;
  final Map<String, dynamic>? rule;

  @override
  State<_ReturnRuleEditor> createState() => _ReturnRuleEditorState();
}

class _ReturnRuleEditorState extends State<_ReturnRuleEditor> {
  final _form = GlobalKey<FormState>();
  late final _route = TextEditingController(
    text: widget.rule?['route_key'] as String?,
  );
  late final _meters = TextEditingController(
    text: widget.rule?['empty_return_meters']?.toString(),
  );
  late final _seconds = TextEditingController(
    text: widget.rule?['empty_return_seconds']?.toString(),
  );
  late final _probability = _percentController('return_passenger_probability');
  late final _factor = _percentController('return_cost_factor');
  late final _coordinates = {
    for (final area in _areas.keys)
      area: {
        for (final bound in _bounds.keys)
          bound: TextEditingController(
            text: _coordinateText((widget.rule?[area] as Map?)?[bound] as num?),
          ),
      },
  };
  bool _saving = false;
  String? _error;

  String? _coordinateText(num? value) {
    if (value == null) return null;
    final text = value.toString();
    return text.contains('e') ? value.toStringAsFixed(8) : text;
  }

  TextEditingController _percentController(String field) {
    final value = widget.rule?[field];
    return TextEditingController(
      text: value == null
          ? null
          : (double.parse(value.toString()) * 100).toStringAsFixed(2),
    );
  }

  String _fraction(String percentage) {
    final parts = percentage.trim().split('.');
    final hundredths =
        int.parse(parts.first) * 100 +
        (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
    return '${hundredths ~/ 10000}.${(hundredths % 10000).toString().padLeft(4, '0')}';
  }

  @override
  void dispose() {
    for (final controller in [
      _route,
      _meters,
      _seconds,
      _probability,
      _factor,
      for (final area in _coordinates.values) ...area.values,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Apply return rule?'),
        content: const Text(
          'This rule will apply to new fare calculations for this route and vehicle.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Apply rule'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.saveReturnRule(widget.vehicle, {
        'expected_rule_id': widget.rule?['id'],
        'route_key': _route.text.trim(),
        'empty_return_meters': int.parse(_meters.text.trim()),
        'empty_return_seconds': int.parse(_seconds.text.trim()),
        'return_passenger_probability': _fraction(_probability.text),
        'return_cost_factor': _fraction(_factor.text),
        for (final area in _coordinates.entries)
          area.key: {
            for (final bound in area.value.entries)
              bound.key: bound.value.text.trim(),
          },
      });
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _saving = false;
        });
      }
    }
  }

  Widget _field(
    TextEditingController controller,
    String label,
    String? Function(String) validator, {
    TextInputType? keyboard,
    bool readOnly = false,
  }) => TextFormField(
    controller: controller,
    decoration: InputDecoration(labelText: label),
    keyboardType: keyboard,
    enabled: !_saving,
    readOnly: readOnly,
    validator: (value) => validator(value?.trim() ?? ''),
  );

  String? _wholeNumber(String value) {
    final number = int.tryParse(value);
    return RegExp(r'^\d{1,10}$').hasMatch(value) &&
            number != null &&
            number <= 2147483647
        ? null
        : 'Enter a whole number.';
  }

  String? _percentage(String value) =>
      RegExp(r'^\d{1,3}(\.\d{1,2})?$').hasMatch(value) &&
          double.parse(value) <= 100
      ? null
      : 'Enter a percentage from 0 to 100.';

  String? _coordinate(
    String value,
    Map<String, TextEditingController> area,
    String bound,
  ) {
    final limit = bound == 'south' || bound == 'north' ? 90 : 180;
    if (!RegExp(r'^-?\d{1,3}(\.\d{1,8})?$').hasMatch(value) ||
        double.parse(value).abs() > limit) {
      return 'Enter a coordinate between -$limit and $limit.';
    }
    final opposite = switch (bound) {
      'north' => 'south',
      'east' => 'west',
      _ => null,
    };
    if (opposite != null) {
      final other = double.tryParse(area[opposite]!.text.trim());
      if (other != null && double.parse(value) <= other) {
        return 'Must be greater than ${_bounds[opposite]!.toLowerCase()}.';
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.rule == null ? 'Add route rule' : 'Edit route rule'),
    ),
    body: SafeArea(
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _field(
                _route,
                'Route key (e.g. town-a-to-town-b)',
                (value) =>
                    value.length <= 80 &&
                        RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$').hasMatch(value)
                    ? null
                    : 'Use lowercase letters, numbers and hyphens.',
                readOnly: widget.rule != null,
              ),
              for (final area in _coordinates.entries) ...[
                const SizedBox(height: 20),
                Text(
                  _areas[area.key]!,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                for (final bound in area.value.entries)
                  _field(
                    bound.value,
                    _bounds[bound.key]!,
                    (value) => _coordinate(value, area.value, bound.key),
                    keyboard: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                  ),
              ],
              const SizedBox(height: 20),
              _field(
                _meters,
                'Empty return distance (metres)',
                _wholeNumber,
                keyboard: TextInputType.number,
              ),
              _field(
                _seconds,
                'Empty return time (seconds)',
                _wholeNumber,
                keyboard: TextInputType.number,
              ),
              _field(
                _probability,
                'Chance of finding a return passenger (%)',
                _percentage,
                keyboard: const TextInputType.numberWithOptions(decimal: true),
              ),
              _field(
                _factor,
                'Share of expected empty return cost to include (%)',
                _percentage,
                keyboard: const TextInputType.numberWithOptions(decimal: true),
              ),
              if (_saving) const LinearProgressIndicator(),
              if (_error case final error?)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: const Text('Review rule'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
