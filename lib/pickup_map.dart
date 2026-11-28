import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

class PickupMap extends StatelessWidget {
  const PickupMap({super.key, required this.center, required this.onMoved});

  static const _tiles = String.fromEnvironment('MAP_TILE_URL');
  static const _attribution = String.fromEnvironment('MAP_TILE_ATTRIBUTION');

  static bool get available {
    final uri = Uri.tryParse(_tiles);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        _tiles.contains('{z}') &&
        _tiles.contains('{x}') &&
        _tiles.contains('{y}') &&
        _attribution.trim().isNotEmpty;
  }

  final LatLng center;
  final ValueChanged<LatLng> onMoved;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Move the map to place the pin.'),
        const SizedBox(height: 8),
        SizedBox(
          width: 320,
          height: 200,
          child: Stack(
            fit: StackFit.expand,
            children: [
              FlutterMap(
                options: MapOptions(
                  initialCenter: center,
                  initialZoom: 16,
                  minZoom: 3,
                  maxZoom: 19,
                  interactionOptions: const InteractionOptions(
                    flags:
                        InteractiveFlag.drag |
                        InteractiveFlag.pinchZoom |
                        InteractiveFlag.doubleTapZoom,
                  ),
                  onPositionChanged: (camera, hasGesture) {
                    if (hasGesture) onMoved(camera.center);
                  },
                ),
                children: [
                  TileLayer(
                    urlTemplate: _tiles,
                    userAgentPackageName: 'com.amandrive.app',
                  ),
                  const SimpleAttributionWidget(source: Text(_attribution)),
                ],
              ),
              const IgnorePointer(
                child: Center(
                  child: CircleAvatar(child: Icon(Icons.location_on)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
