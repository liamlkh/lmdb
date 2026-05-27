import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/location.dart';

/// All locations ordered by name. Publicly readable per RLS.
final locationsProvider = FutureProvider<List<Location>>((ref) async {
  final rows = await Supabase.instance.client
      .from('locations')
      .select()
      .order('name');
  return rows.map(Location.fromJson).toList();
});

/// Updates an existing location row.
Future<Location> updateLocation(
  SupabaseClient db,
  Location location,
) async {
  final row = await db
      .from('locations')
      .update({
        'name': location.name,
        if (location.type != null) 'type': location.type!.dbValue,
        'google_place_id': location.googlePlaceId,
      })
      .eq('id', location.id)
      .select()
      .single();
  return Location.fromJson(row);
}

/// Deletes a location. Throws if any logs still reference it.
Future<void> deleteLocation(SupabaseClient db, String locationId) async {
  final count = await db
      .from('logs')
      .select()
      .eq('location_id', locationId)
      .count();
  if (count.count > 0) {
    throw Exception(
        '${count.count} log${count.count == 1 ? '' : 's'} at this location — remove them first.');
  }
  await db.from('locations').delete().eq('id', locationId);
}

/// Creates a new location row and returns it (with its server-assigned id).
Future<Location> createLocation(
  SupabaseClient db,
  String name,
  LocationType? type,
  String? googlePlaceId,
) async {
  final row = await db
      .from('locations')
      .insert(Location(
        id: '', // placeholder — server assigns the real id
        name: name,
        type: type,
        googlePlaceId: googlePlaceId,
      ).toInsertJson())
      .select()
      .single();
  return Location.fromJson(row);
}
