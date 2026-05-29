import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/location.dart';
import '../providers/logs_provider.dart';
import '../services/places_service.dart';
import '../utils/location_map_config.dart';
import '../utils/map_marker_icons.dart';
import '../utils/watched_when.dart';

/// Fixed-height map panel for the locations tab (list scrolls below).
class LocationsMapPanel extends ConsumerStatefulWidget {
  const LocationsMapPanel({
    super.key,
    required this.locations,
    required this.headerPadding,
    required this.includeLocation,
    required this.onLocationSelected,
    this.onSelectionCleared,
    this.onInitialLocationFocused,
  });

  final List<Location> locations;
  final double headerPadding;
  final bool Function(Location location) includeLocation;
  final ValueChanged<String> onLocationSelected;
  final VoidCallback? onSelectionCleared;
  final ValueChanged<String>? onInitialLocationFocused;

  @override
  ConsumerState<LocationsMapPanel> createState() => LocationsMapPanelState();
}

class LocationsMapPanelState extends ConsumerState<LocationsMapPanel> {
  static const _initialZoom = 16.5;
  static const _focusZoom = 17.5;
  static const _defaultCameraTarget = LatLng(20, 0);

  GoogleMapController? _mapController;
  bool _mapReady = false;
  bool _mapCreated = false;
  bool _programmaticCameraMove = false;
  String? _resolvingLocationId;
  String? _pendingInitialFocusKey;
  bool _cameraMoveInFlight = false;
  bool _initialFocusNotified = false;
  bool _suppressSelectionClear = false;

  final Map<String, PlaceCoordinates> _resolvedCoords = {};
  Set<Marker> _markers = const {};
  String? _markerSourceKey;
  CameraPosition? _initialCameraPosition;
  MapMarkerIcons? _markerIcons;
  int? _markerThemeKey;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _mapReady = true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final cs = Theme.of(context).colorScheme;
    final markerThemeKey = Object.hash(cs.surface, cs.primary);
    if (_markerThemeKey != markerThemeKey) {
      _markerThemeKey = markerThemeKey;
      _markerIcons = null;
      _markerSourceKey = null;
      _loadMarkerIcons();
    }
  }

  Future<void> _loadMarkerIcons() async {
    final cs = Theme.of(context).colorScheme;
    final icons = await MapMarkerIcons.create(cs);
    if (!mounted) return;
    setState(() {
      _markerIcons = icons;
      _markerSourceKey = null;
    });
  }

  @override
  void dispose() {
    _mapController = null;
    super.dispose();
  }

  List<Location> _filtered() =>
      widget.locations.where(widget.includeLocation).toList();

  LatLng? _latLngFor(Location location) {
    double? lat;
    double? lng;
    if (location.hasCoordinates) {
      lat = location.latitude;
      lng = location.longitude;
    } else {
      final resolved = _resolvedCoords[location.id];
      if (resolved == null) return null;
      lat = resolved.latitude;
      lng = resolved.longitude;
    }
    if (lat == null ||
        lng == null ||
        !lat.isFinite ||
        !lng.isFinite ||
        lat < -90 ||
        lat > 90 ||
        lng < -180 ||
        lng > 180) {
      return null;
    }
    return LatLng(lat, lng);
  }

  List<Location> _mappable() =>
      _filtered().where((location) => _latLngFor(location) != null).toList();

  String _markerSourceKeyFor(List<Location> mappable) =>
      mappable.map((location) => location.id).join(',');

  void _scheduleMarkerSync(List<Location> mappable) {
    if (_markerIcons == null) return;
    final sourceKey = _markerSourceKeyFor(mappable);
    if (sourceKey == _markerSourceKey) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _markerIcons == null) return;
      final latestKey = _markerSourceKeyFor(_mappable());
      if (latestKey != sourceKey) return;
      _applyMarkerSync(_mappable(), sourceKey);
    });
  }

  void _applyMarkerSync(List<Location> mappable, String sourceKey) {
    if (sourceKey == _markerSourceKey || _markerIcons == null) return;

    Set<Marker> nextMarkers = const {};
    if (mappable.isNotEmpty) {
      final icon = _markerIcons!.icon;
      nextMarkers = {
        for (final location in mappable)
          Marker(
            markerId: MarkerId(location.id),
            position: _latLngFor(location)!,
            icon: icon,
            anchor: MapMarkerIcons.anchor,
            consumeTapEvents: true,
            onTap: () => _onMarkerTapped(location),
          ),
      };
    }

    setState(() {
      _markerSourceKey = sourceKey;
      _markers = nextMarkers;
    });
    if (_mapCreated && mappable.isNotEmpty) {
      _scheduleInitialFocus(reason: 'markers_ready');
    }
  }

  Future<LatLng?> _ensureLatLng(Location location) async {
    final existing = _latLngFor(location);
    if (existing != null) return existing;
    if (location.googlePlaceId == null) return null;

    setState(() => _resolvingLocationId = location.id);
    try {
      final coords = await PlacesService.instance
          .coordinatesForPlaceId(location.googlePlaceId!);
      if (coords == null || !mounted) return null;
      setState(() {
        _resolvedCoords[location.id] = coords;
        _markerSourceKey = null;
      });
      _scheduleMarkerSync(_mappable());
      return _latLngFor(location);
    } finally {
      if (mounted && _resolvingLocationId == location.id) {
        setState(() => _resolvingLocationId = null);
      }
    }
  }

  void _onMarkerTapped(Location location) {
    widget.onLocationSelected(location.id);
  }

  void _onCameraMoveStarted() {
    if (_programmaticCameraMove || _suppressSelectionClear) return;
    widget.onSelectionCleared?.call();
  }

  Location? _initialFocusLocation(
    List<Location> candidates,
    Map<String, DateTime> latestByLocation,
  ) {
    if (candidates.isEmpty) return null;
    final sorted = [...candidates]..sort(
        (a, b) => compareByLastLogged(
          aLatest: latestByLocation[a.id],
          bLatest: latestByLocation[b.id],
          aName: a.name,
          bName: b.name,
        ),
      );
    return sorted.first;
  }

  Location? _initialFocusLocationFor(Map<String, DateTime> latestByLocation) {
    final mappable = _mappable();
    final focus = _initialFocusLocation(mappable, latestByLocation);
    if (focus != null) return focus;

    final withCoords = widget.locations
        .where((location) => _latLngFor(location) != null)
        .toList();
    return _initialFocusLocation(withCoords, latestByLocation);
  }

  LatLng _initialCameraTarget(Map<String, DateTime> latestByLocation) {
    final focus = _initialFocusLocationFor(latestByLocation);
    if (focus != null) {
      return _latLngFor(focus)!;
    }
    return _defaultCameraTarget;
  }

  CameraPosition _cameraPositionFor(Map<String, DateTime> latestByLocation) {
    return CameraPosition(
      target: _initialCameraTarget(latestByLocation),
      zoom: _initialZoom,
      tilt: 0,
      bearing: 0,
    );
  }

  String? _mapOverlayMessage({
    required List<Location> filtered,
    required List<Location> mappable,
  }) {
    if (filtered.isEmpty) return null;
    if (mappable.isNotEmpty) return null;
    final linkedCount = filtered.where((l) => l.googlePlaceId != null).length;
    if (linkedCount == 0) {
      return 'Link locations via Find on Google Maps to show pins.';
    }
    return 'Saved coordinates are needed before pins can appear on the map.';
  }

  Future<void> _moveCamera(LatLng target) async {
    final controller = _mapController;
    if (!mounted || controller == null || !_mapCreated || _cameraMoveInFlight) {
      return;
    }

    _cameraMoveInFlight = true;
    _programmaticCameraMove = true;
    try {
      await controller.animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(target: target, zoom: _focusZoom, tilt: 0, bearing: 0),
        ),
        duration: const Duration(milliseconds: 320),
      );
    } on StateError {
      // Platform map was disposed before the camera move finished.
    } finally {
      _cameraMoveInFlight = false;
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        _programmaticCameraMove = false;
      });
    }
  }

  Future<void> focusOnLocation(Location location) async {
    if (!_mapCreated) return;
    final position = await _ensureLatLng(location);
    if (position == null || !mounted) return;
    await _moveCamera(position);
  }

  Future<void> _notifyInitialFocusIfNeeded() async {
    if (_initialFocusNotified || !mounted || !_mapCreated) return;

    final logs = ref.read(logsProvider).value ?? const [];
    final latestByLocation = latestWatchByLocation(logs);
    final focus = _initialFocusLocationFor(latestByLocation);
    if (focus == null) return;

    _initialFocusNotified = true;
    _suppressSelectionClear = true;
    widget.onInitialLocationFocused?.call(focus.id);

    final target = _latLngFor(focus);
    if (target != null) {
      await _moveCamera(target);
    }

    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!mounted) return;
    _suppressSelectionClear = false;
  }

  void _scheduleInitialFocus({required String reason}) {
    if (_initialFocusNotified) return;
    final key = '${reason}_${_initialFocusLocationFor(
      latestWatchByLocation(ref.read(logsProvider).value ?? const []),
    )?.id ?? 'none'}';
    if (key == _pendingInitialFocusKey) return;
    _pendingInitialFocusKey = key;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_mapCreated || _initialFocusNotified) return;
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (!mounted || !_mapCreated || _initialFocusNotified) return;
      await _notifyInitialFocusIfNeeded();
    });
  }

  void _onMapCreated(GoogleMapController controller) {
    _mapController = controller;
    _mapCreated = true;
    _pendingInitialFocusKey = null;
    _suppressSelectionClear = true;
    _programmaticCameraMove = true;
    _scheduleInitialFocus(reason: 'map_created');
    // Debug: surface any cloud style error (e.g. no style linked to Map ID).
    controller.getStyleError().then((err) {
      if (err != null) {
        debugPrint('[MapStyle] error: $err');
      } else {
        debugPrint('[MapStyle] OK — mapId=${PlacesService.instance.googleMapId}');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!PlacesService.instance.isConfigured) {
      return const _MapPanelPlaceholder(
        icon: Icons.key_off_outlined,
        message:
            'Add GOOGLE_PLACES_API_KEY and enable Maps SDK for iOS/Android.',
      );
    }

    if (!_mapReady) {
      return const _MapPanelPlaceholder(
        icon: Icons.map_outlined,
        message: 'Loading map…',
      );
    }

    final logs = ref.read(logsProvider).value ?? const [];
    final latestByLocation = latestWatchByLocation(logs);

    final filtered = _filtered();
    final mappable = _mappable();
    _scheduleMarkerSync(mappable);

    _initialCameraPosition ??= _cameraPositionFor(latestByLocation);

    final overlayMessage = _mapOverlayMessage(
      filtered: filtered,
      mappable: mappable,
    );

    final mapStyle = LocationMapStyleConfig.resolve();
    if (PlacesService.instance.useCloudMapStyle && mapStyle.mapId == null) {
      return const _MapPanelPlaceholder(
        icon: Icons.map_outlined,
        message:
            'GOOGLE_MAP_STYLE=cloud needs GOOGLE_MAP_ID_IOS or GOOGLE_MAP_ID in .env',
      );
    }

    final mapLayerKey = mapStyle.mapId != null
        ? 'locations-map-cloud-${mapStyle.mapId}'
        : 'locations-map-embedded-dark';

    return Stack(
      fit: StackFit.expand,
      children: [
        _LocationsMapLayer(
          key: ValueKey(mapLayerKey),
          initialCameraPosition: _initialCameraPosition!,
          headerPadding: widget.headerPadding,
          markers: _markers,
          mapId: mapStyle.mapId,
          style: mapStyle.style,
          onMapCreated: _onMapCreated,
          onCameraMoveStarted: _onCameraMoveStarted,
        ),
        if (_resolvingLocationId != null)
          const Positioned(
            top: 8,
            right: 8,
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        if (overlayMessage != null)
          Positioned(
            left: 12,
            right: 12,
            top: widget.headerPadding + 12,
            child: _MapPanelBanner(message: overlayMessage),
          ),
      ],
    );
  }
}

/// Platform map view kept isolated so overlays can rebuild without touching it.
class _LocationsMapLayer extends StatefulWidget {
  const _LocationsMapLayer({
    super.key,
    required this.initialCameraPosition,
    required this.headerPadding,
    required this.markers,
    required this.onMapCreated,
    this.mapId,
    this.style,
    this.onCameraMoveStarted,
  });

  final CameraPosition initialCameraPosition;
  final double headerPadding;
  final Set<Marker> markers;
  final ValueChanged<GoogleMapController> onMapCreated;
  final String? mapId;
  final String? style;
  final VoidCallback? onCameraMoveStarted;

  @override
  State<_LocationsMapLayer> createState() => _LocationsMapLayerState();
}

class _LocationsMapLayerState extends State<_LocationsMapLayer> {
  @override
  Widget build(BuildContext context) {
    return GoogleMap(
      mapType: MapType.normal,
      buildingsEnabled: true,
      initialCameraPosition: widget.initialCameraPosition,
      padding: EdgeInsets.only(top: widget.headerPadding + 4),
      markers: widget.markers,
      mapId: widget.mapId,
      style: widget.style,
      myLocationButtonEnabled: false,
      zoomControlsEnabled: false,
      compassEnabled: false,
      onMapCreated: widget.onMapCreated,
      onCameraMoveStarted: widget.onCameraMoveStarted,
    );
  }
}

class _MapPanelBanner extends StatelessWidget {
  const _MapPanelBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface.withValues(alpha: 0.9),
      elevation: 2,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
        ),
      ),
    );
  }
}

class _MapPanelPlaceholder extends StatelessWidget {
  const _MapPanelPlaceholder({
    required this.icon,
    required this.message,
  });

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ColoredBox(
      color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 36, color: cs.onSurfaceVariant),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
