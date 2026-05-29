import '../services/places_service.dart';
import 'google_map_style.dart';

/// Shared map ID / JSON style for location maps (tab + detail header).
class LocationMapStyleConfig {
  const LocationMapStyleConfig({this.mapId, this.style});

  final String? mapId;
  final String? style;

  static LocationMapStyleConfig resolve() {
    final places = PlacesService.instance;
    final useCloud = places.useCloudMapStyle;
    final mapId = useCloud ? places.googleMapId : null;
    return LocationMapStyleConfig(
      mapId: mapId,
      style: useCloud ? null : GoogleMapStyle.darkJson,
    );
  }
}
