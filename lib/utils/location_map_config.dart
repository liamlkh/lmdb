import '../services/places_service.dart';

/// Shared cloud map ID for location maps (tab + detail header).
class LocationMapStyleConfig {
  const LocationMapStyleConfig({this.mapId});

  final String? mapId;

  static LocationMapStyleConfig resolve() {
    return LocationMapStyleConfig(mapId: PlacesService.instance.googleMapId);
  }
}
