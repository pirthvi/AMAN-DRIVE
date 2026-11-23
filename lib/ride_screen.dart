import 'package:flutter/material.dart';

import 'account_menu.dart';
import 'address_lookup.dart';
import 'booking_choices.dart';
import 'driver_commission_screen.dart';
import 'driver_quotes_screen.dart';
import 'fare_offers_screen.dart';
import 'pickup_location.dart';
import 'ride_api.dart';
import 'ride_detail_screen.dart';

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
  Future<List<Map<String, dynamic>>>? _assignedRides;
  bool _saving = false;
  String _mode = 'local_city';
  String? _vehicle;
  bool _showVehicleError = false;
  PickupPoint? _pickupPoint;
  int _pickupRevision = 0;
  bool _routing = false;
  String? _routeMessage;
  int _routeRevision = 0;
  PickupPoint? _fareDestination;
  int? _suggestedFare;
  final _fareOffer = TextEditingController();

  @override
  void initState() {
    super.initState();
    _dropoff.addListener(_clearRoute);
    _rides = widget.api.list(driver: widget.driver);
    if (widget.driver) _assignedRides = widget.api.listAssigned();
  }

  void _clearRoute() {
    setState(() {
      _routeRevision++;
      _routeMessage = null;
      _fareDestination = null;
      _suggestedFare = null;
      _fareOffer.clear();
    });
  }

  Future<void> _calculateDistance(PickupPoint pickup) async {
    final address = _dropoff.text.trim();
    if (address.isEmpty) {
      setState(() => _routeMessage = 'Enter the destination address first.');
      return;
    }
    _clearRoute();
    final revision = _routeRevision;
    setState(() {
      _routing = true;
      _routeMessage = null;
    });
    String message;
    try {
      final destination = await AddressLookup.destinationPoint(address);
      if (!mounted || revision != _routeRevision) return;
      if (destination == null) {
        message = 'Choose a more specific destination address.';
      } else {
        final route = await widget.api.routePreview(
          pickupLatitude: pickup.latitude,
          pickupLongitude: pickup.longitude,
          destinationLatitude: destination.latitude,
          destinationLongitude: destination.longitude,
          mode: _mode,
          vehicle: _vehicle,
        );
        if (!mounted || revision != _routeRevision) return;
        setState(() {
          _fareDestination = route.amountPaisa == null
              ? null
              : (
                  latitude: destination.latitude,
                  longitude: destination.longitude,
                );
          _suggestedFare = route.amountPaisa;
        });
        final kilometers = (route.distanceMeters / 1000).toStringAsFixed(1);
        final fare = switch (route.amountPaisa) {
          final amount? =>
            'Suggested fare: PKR ${(amount / 100).toStringAsFixed(2)}',
          null when _vehicle == null => 'Select a vehicle to check the fare.',
          null => 'Fare estimate is not available for this booking.',
        };
        message = 'Road distance: $kilometers km\n$fare';
      }
    } catch (_) {
      message = 'Road distance unavailable. You can still request a ride.';
    } finally {
      if (mounted) setState(() => _routing = false);
    }
    if (mounted && revision == _routeRevision) {
      setState(() => _routeMessage = message);
    }
  }

  @override
  void dispose() {
    _pickup.dispose();
    _dropoff.dispose();
    _fareOffer.dispose();
    super.dispose();
  }

  void _reload() {
    final rides = widget.api.list(driver: widget.driver);
    final assignedRides = widget.driver ? widget.api.listAssigned() : null;
    setState(() {
      _rides = rides;
      _assignedRides = assignedRides;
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

  Future<void> _request() async {
    if (!_form.currentState!.validate()) return;
    final vehicle = _vehicle;
    if (vehicle == null) {
      setState(() => _showVehicleError = true);
      return;
    }
    int? fareRideId;
    await _save(() async {
      final ride = await widget.api.bookRide(
        pickup: _pickup.text.trim(),
        dropoff: _dropoff.text.trim(),
        mode: _mode,
        vehicle: vehicle,
        pickupLatitude: _pickupPoint?.latitude,
        pickupLongitude: _pickupPoint?.longitude,
        destination: _fareDestination,
        offerPaisa: _fareDestination == null
            ? null
            : _fareOffer.text.trim().isEmpty
            ? _suggestedFare
            : parseFarePaisa(_fareOffer.text),
      );
      if (ride.negotiated) fareRideId = ride.id;
      if (mounted) {
        _pickup.clear();
        _dropoff.clear();
        _pickupPoint = null;
        _pickupRevision++;
      }
    }, 'Ride requested.');
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (fareRideId case final id?) await _openOffers(id);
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

  Future<void> _findDestination() async {
    final query = _dropoff.text.trim();
    if (query.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a destination or city first.')),
      );
      return;
    }

    final results = AddressLookup.destinations(query);
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Choose destination'),
        content: SizedBox(
          width: 360,
          child: FutureBuilder<List<String>>(
            future: results,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              final addresses = snapshot.data;
              if (addresses == null || addresses.isEmpty) {
                return const Text(
                  'No address found. You can keep the address you entered.',
                );
              }
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final address in addresses)
                      ListTile(
                        title: Text(address),
                        onTap: () => Navigator.pop(context, address),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep typed address'),
          ),
        ],
      ),
    );
    if (mounted && selected != null) _dropoff.text = selected;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.driver ? 'Driver rides' : 'My rides'),
        actions: [
          IconButton(
            onPressed: _saving ? null : _reload,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh rides',
          ),
          AccountMenu(api: widget.api),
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
                    SegmentedButton<String>(
                      segments: [
                        for (final mode in bookingModes.entries)
                          ButtonSegment(
                            value: mode.key,
                            label: Text(mode.value),
                          ),
                      ],
                      selected: {_mode},
                      onSelectionChanged: _saving
                          ? null
                          : (selection) => setState(() {
                              _mode = selection.single;
                              _vehicle = null;
                              _showVehicleError = false;
                              _form.currentState!.reset();
                              _pickup.clear();
                              _dropoff.clear();
                              _pickupPoint = null;
                              _pickupRevision++;
                            }),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Choose a vehicle',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    VehicleChoices(
                      selected: _vehicle,
                      onSelected: _saving
                          ? null
                          : (value) => setState(() {
                              _vehicle = value;
                              _showVehicleError = false;
                              _clearRoute();
                            }),
                    ),
                    if (_showVehicleError)
                      Text(
                        'Select a vehicle.',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    const SizedBox(height: 16),
                    _locationField(
                      _pickup,
                      _mode == 'local_city'
                          ? 'Pickup'
                          : 'Pickup address and city',
                    ),
                    _locationField(
                      _dropoff,
                      _mode == 'local_city'
                          ? 'Drop-off'
                          : 'Destination address and city',
                    ),
                    if (AddressLookup.available)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: _saving ? null : _findDestination,
                          icon: const Icon(Icons.search),
                          label: const Text('Find destination address'),
                        ),
                      ),
                    PickupLocation(
                      key: ValueKey(_pickupRevision),
                      point: _pickupPoint,
                      onChanged: _saving
                          ? null
                          : (point) {
                              setState(() => _pickupPoint = point);
                              _clearRoute();
                            },
                      onUseAddress: _saving
                          ? null
                          : (address) => _pickup.text = address,
                    ),
                    if (_pickupPoint case final pickup?
                        when AddressLookup.available)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: _routing || _saving
                              ? null
                              : () => _calculateDistance(pickup),
                          icon: const Icon(Icons.route_outlined),
                          label: Text(
                            _routing ? 'Finding route…' : 'Check road distance',
                          ),
                        ),
                      ),
                    if (_routeMessage case final routeMessage?)
                      Text(routeMessage),
                    if (_fareDestination != null)
                      TextFormField(
                        controller: _fareOffer,
                        enabled: !_saving,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Your offer (PKR, optional)',
                          helperText: 'You and the driver can agree on a different amount.',
                        ),
                        validator: (value) =>
                            (value ?? '').trim().isNotEmpty &&
                                parseFarePaisa(value!) == null
                            ? 'Enter a valid amount in rupees.'
                            : null,
                      ),
                    FilledButton(
                      onPressed: _saving || _routing ? null : _request,
                      child: Text(
                        _suggestedFare == null
                            ? 'Request ride'
                            : 'Request ride with offer',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],
            if (_assignedRides case final assignedRides?) ...[
              Text(
                'My assigned rides',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => DriverCommissionScreen(api: widget.api),
                    ),
                  ),
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: const Text('Commission history'),
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => DriverQuotesScreen(api: widget.api),
                      ),
                    );
                    if (mounted) _reload();
                  },
                  icon: const Icon(Icons.request_quote_outlined),
                  label: const Text('My fare offers'),
                ),
              ),
              _rideList(assignedRides, emptyMessage: 'No assigned rides yet.'),
              const SizedBox(height: 24),
              Text(
                'Available rides',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ],
            _rideList(
              _rides,
              emptyMessage: widget.driver
                  ? 'No available rides.'
                  : 'No rides yet.',
              canAccept: widget.driver,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openRide(int id) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RideDetailScreen(
          api: widget.api,
          rideId: id,
          driver: widget.driver,
        ),
      ),
    );
    if (mounted) _reload();
  }

  Future<void> _openOffers(int id) async {
    final locked = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FareOffersScreen(
          api: widget.api,
          rideId: id,
          driver: widget.driver,
        ),
      ),
    );
    if (!mounted) return;
    if (locked == true) {
      await _openRide(id);
    } else {
      _reload();
    }
  }

  String _rideStatus(Map<String, dynamic> ride) {
    return switch (ride['fare_state']) {
      'collecting' => 'Driver offers (${ride['driver_quote_count'] ?? 0}/5)',
      'negotiating' => 'Fare confirmation pending',
      'rejected' => 'Fare offer rejected',
      'cancelled' => 'Booking cancelled',
      'expired' => 'Fare offers expired',
      _ => (ride['status'] as String).replaceAll('_', ' '),
    };
  }

  Widget _rideList(
    Future<List<Map<String, dynamic>>> future, {
    required String emptyMessage,
    bool canAccept = false,
  }) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Text('Could not load rides. ${snapshot.error}');
        }
        final rides = snapshot.requireData;
        if (rides.isEmpty) return Text(emptyMessage);

        return Column(
          children: [
            for (final ride in rides)
              Card(
                child: ListTile(
                  title: Text('${ride['pickup']} → ${ride['dropoff']}'),
                  subtitle: Text(
                    [
                      ?bookingModes[ride['booking_mode']],
                      ?bookingVehicles[ride['vehicle_type']],
                      _rideStatus(ride),
                    ].join(' · '),
                  ),
                  trailing: ride['negotiated'] == true
                      ? TextButton(
                          onPressed: _saving
                              ? null
                              : () => _openOffers(ride['id'] as int),
                          child: const Text('Fare offers'),
                        )
                      : canAccept
                      ? TextButton(
                          onPressed: _saving
                              ? null
                              : () => _save(
                                  () => widget.api.accept(ride['id'] as int),
                                  'Ride accepted.',
                                ),
                          child: const Text('Accept'),
                        )
                      : IconButton(
                          tooltip: 'Ride details',
                          onPressed: () => _openRide(ride['id'] as int),
                          icon: const Icon(Icons.chevron_right),
                        ),
                ),
              ),
          ],
        );
      },
    );
  }
}
