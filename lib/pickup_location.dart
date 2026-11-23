import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'address_lookup.dart';
import 'pickup_map.dart';

typedef PickupPoint = ({double latitude, double longitude});

class PickupLocation extends StatefulWidget {
  const PickupLocation({
    super.key,
    required this.point,
    required this.onChanged,
    this.onUseAddress,
  });

  final PickupPoint? point;
  final ValueChanged<PickupPoint?>? onChanged;
  final ValueChanged<String>? onUseAddress;

  @override
  State<PickupLocation> createState() => _PickupLocationState();
}

class _PickupLocationState extends State<PickupLocation> {
  bool _busy = false;
  bool _lookingUp = false;
  String? _address;

  @override
  void didUpdateWidget(covariant PickupLocation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.point == widget.point) return;
    _address = null;
    final point = widget.point;
    _lookingUp = point != null && AddressLookup.available;
    if (point != null && _lookingUp) _resolveAddress(point);
  }

  Future<void> _resolveAddress(PickupPoint point) async {
    String? address;
    try {
      address = await AddressLookup.pickupAddress(
        point.latitude,
        point.longitude,
      );
    } catch (_) {
      // Manual pickup entry remains available when the device has no result.
    }
    if (!mounted || widget.point != point) return;
    setState(() {
      _lookingUp = false;
      _address = address;
    });
  }

  Future<void> _locate() async {
    setState(() => _busy = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _showMessage('Turn on location or enter your pickup address.');
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _showMessage('Location permission is off. You can enter an address.');
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (!mounted) return;
      widget.onChanged?.call((
        latitude: position.latitude,
        longitude: position.longitude,
      ));
    } catch (_) {
      _showMessage(
        'Could not get your GPS location. You can enter an address.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _adjust(PickupPoint initial) async {
    var point = initial;
    final updated = await showDialog<PickupPoint>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          void move(double latitude, double longitude) {
            update(() {
              point = (
                latitude: (point.latitude + latitude).clamp(-90.0, 90.0),
                longitude: (point.longitude + longitude).clamp(-180.0, 180.0),
              );
            });
          }

          return AlertDialog(
            title: const Text('Adjust pickup point'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (PickupMap.available)
                  PickupMap(
                    center: LatLng(initial.latitude, initial.longitude),
                    onMoved: (center) => update(() {
                      point = (
                        latitude: center.latitude.clamp(-90.0, 90.0),
                        longitude: ((center.longitude + 180) % 360) - 180,
                      );
                    }),
                  )
                else ...[
                  IconButton(
                    tooltip: 'Move north',
                    onPressed: () => move(0.0001, 0),
                    icon: const Icon(Icons.keyboard_arrow_up),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Move west',
                        onPressed: () => move(0, -0.0001),
                        icon: const Icon(Icons.keyboard_arrow_left),
                      ),
                      CircleAvatar(
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .secondaryContainer,
                        child: const Icon(Icons.location_on),
                      ),
                      IconButton(
                        tooltip: 'Move east',
                        onPressed: () => move(0, 0.0001),
                        icon: const Icon(Icons.keyboard_arrow_right),
                      ),
                    ],
                  ),
                  IconButton(
                    tooltip: 'Move south',
                    onPressed: () => move(-0.0001, 0),
                    icon: const Icon(Icons.keyboard_arrow_down),
                  ),
                ],
                Text(_coordinates(point)),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, point),
                child: const Text('Use this point'),
              ),
            ],
          );
        },
      ),
    );
    if (mounted && updated != null) widget.onChanged?.call(updated);
  }

  String _coordinates(PickupPoint point) =>
      '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}';

  @override
  Widget build(BuildContext context) {
    final enabled = !_busy && widget.onChanged != null;
    final point = widget.point;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: enabled ? _locate : null,
          icon: const Icon(Icons.my_location),
          label: Text(_busy ? 'Finding pickup…' : 'Use current GPS location'),
        ),
        if (point != null) ...[
          Text('GPS pickup · ${_coordinates(point)}'),
          if (_lookingUp)
            const Text('Finding pickup address…')
          else if (_address case final address?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(address),
              trailing: TextButton(
                onPressed: widget.onUseAddress == null
                    ? null
                    : () => widget.onUseAddress!(address),
                child: const Text('Use address'),
              ),
            )
          else if (AddressLookup.available)
            const Text('Address unavailable. Enter it above.'),
          Wrap(
            children: [
              TextButton(
                onPressed: enabled ? () => _adjust(point) : null,
                child: const Text('Adjust point'),
              ),
              TextButton(
                onPressed: enabled ? () => widget.onChanged?.call(null) : null,
                child: const Text('Remove point'),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
