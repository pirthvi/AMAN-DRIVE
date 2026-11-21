import 'package:flutter/material.dart';

import 'ride_api.dart';

class RideScreen extends StatefulWidget {
  const RideScreen({super.key, required this.api, required this.driver});

  final RideApi api;
  final bool driver;

  @override
  State<RideScreen> createState() => _RideScreenState();
}

class _RideScreenState extends State<RideScreen> {
  final _form = GlobalKey<FormState>();
  final _pickup = TextEditingController();
  final _dropoff = TextEditingController();
  late Future<List<Map<String, dynamic>>> _rides;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _rides = widget.api.list(driver: widget.driver);
  }

  @override
  void dispose() {
    _pickup.dispose();
    _dropoff.dispose();
    super.dispose();
  }

  void _reload() {
    final rides = widget.api.list(driver: widget.driver);
    setState(() {
      _rides = rides;
    });
  }

  Future<void> _save(Future<void> Function() action, String success) async {
    if (_saving) return;
    setState(() => _saving = true);
    String message;
    try {
      await action();
      message = success;
    } catch (error) {
      message = error.toString();
    }
    if (!mounted) return;
    setState(() => _saving = false);
    _reload();
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _request() {
    if (!_form.currentState!.validate()) return;
    _save(() async {
      await widget.api.request(_pickup.text.trim(), _dropoff.text.trim());
      if (mounted) {
        _pickup.clear();
        _dropoff.clear();
      }
    }, 'Ride requested.');
  }

  Widget _locationField(TextEditingController controller, String label) {
    return TextFormField(
      controller: controller,
      enabled: !_saving,
      maxLength: 500,
      decoration: InputDecoration(labelText: label),
      validator: (value) =>
          (value ?? '').trim().isEmpty ? 'Enter $label.' : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.driver ? 'Available rides' : 'My rides'),
        actions: [
          IconButton(
            onPressed: _saving ? null : _reload,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh rides',
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (!widget.driver) ...[
              Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _locationField(_pickup, 'Pickup'),
                    _locationField(_dropoff, 'Drop-off'),
                    FilledButton(
                      onPressed: _saving ? null : _request,
                      child: const Text('Request ride'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _rides,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Text('Could not load rides. ${snapshot.error}');
                }
                final rides = snapshot.requireData;
                if (rides.isEmpty) {
                  return Text(
                    widget.driver ? 'No available rides.' : 'No rides yet.',
                  );
                }
                return Column(
                  children: [
                    for (final ride in rides)
                      Card(
                        child: ListTile(
                          title: Text('${ride['pickup']} → ${ride['dropoff']}'),
                          subtitle: Text(
                            (ride['status'] as String).replaceAll('_', ' '),
                          ),
                          trailing: widget.driver
                              ? TextButton(
                                  onPressed: _saving
                                      ? null
                                      : () => _save(
                                          () => widget.api.accept(
                                            ride['id'] as int,
                                          ),
                                          'Ride accepted.',
                                        ),
                                  child: const Text('Accept'),
                                )
                              : null,
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
