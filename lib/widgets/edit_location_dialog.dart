import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/location.dart';
import '../providers/locations_provider.dart' show updateLocation, createLocation;
import '../services/places_service.dart';
import '../utils/scroll_insets.dart';
import 'frosted_circle_button.dart';
import 'places_picker_sheet.dart';

class EditLocationDialog extends StatefulWidget {
  /// Pass [location] to edit an existing one; leave null to create a new one.
  const EditLocationDialog({super.key, this.location, this.initialName});
  final Location? location;
  final String? initialName;

  @override
  State<EditLocationDialog> createState() => _EditLocationDialogState();
}

class _EditLocationDialogState extends State<EditLocationDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _notesCtrl;
  late LocationType _type;
  String? _placeId;
  double? _latitude;
  double? _longitude;
  bool _saving = false;

  bool get _isNew => widget.location == null;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(
      text: widget.location?.name ?? widget.initialName ?? '',
    );
    _notesCtrl = TextEditingController(text: widget.location?.notes ?? '');
    _type = widget.location?.type ?? LocationType.cinema;
    _placeId = widget.location?.googlePlaceId;
    _latitude = widget.location?.latitude;
    _longitude = widget.location?.longitude;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _searchGoogleMaps() async {
    final result = await showModalBottomSheet<PlaceResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PlacesPickerSheet(initialQuery: _nameCtrl.text.trim()),
    );
    if (result != null && mounted) {
      setState(() {
        _placeId = result.placeId;
        _latitude = result.latitude;
        _longitude = result.longitude;
      });
      if (_latitude == null || _longitude == null) {
        final coords =
            await PlacesService.instance.coordinatesForPlaceId(result.placeId);
        if (!mounted || coords == null) return;
        setState(() {
          _latitude = coords.latitude;
          _longitude = coords.longitude;
        });
      }
    }
  }

  Future<(double?, double?)> _resolveCoordinates() async {
    if (_type == LocationType.flight) return (null, null);
    if (_latitude != null && _longitude != null) {
      return (_latitude, _longitude);
    }
    if (_placeId == null) return (null, null);
    final coords = await PlacesService.instance.coordinatesForPlaceId(_placeId!);
    if (coords == null) return (null, null);
    return (coords.latitude, coords.longitude);
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Name is required.')));
      return;
    }
    setState(() => _saving = true);
    try {
      final db = Supabase.instance.client;
      final notes = _notesCtrl.text.trim();
      final (latitude, longitude) = await _resolveCoordinates();
      final Location result;
      if (_isNew) {
        result = await createLocation(
          db,
          name,
          _type,
          _type == LocationType.flight ? null : _placeId,
          notes: notes.isEmpty ? null : notes,
          latitude: latitude,
          longitude: longitude,
        );
      } else {
        result = await updateLocation(
          db,
          widget.location!.copyWith(
            name: name,
            type: _type,
            googlePlaceId:
                _type == LocationType.flight ? null : _placeId,
            latitude: _type == LocationType.flight ? null : latitude,
            longitude: _type == LocationType.flight ? null : longitude,
            notes: notes.isEmpty ? null : notes,
          ),
        );
      }
      if (!mounted) return;
      Navigator.pop(context, result);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not save: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final maxH = MediaQuery.sizeOf(context).height * 0.85;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _isNew ? 'NEW LOCATION' : 'EDIT LOCATION',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.2,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(labelText: 'Name *'),
                    textCapitalization: TextCapitalization.words,
                    autofocus: _isNew && !PlacesService.instance.isConfigured,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<LocationType>(
                    value: _type,
                    decoration:
                        const InputDecoration(labelText: 'Location type'),
                    items: LocationType.values
                        .map((t) =>
                            DropdownMenuItem(value: t, child: Text(t.label)))
                        .toList(),
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() {
                        _type = v;
                        if (v == LocationType.flight) {
                          _placeId = null;
                          _latitude = null;
                          _longitude = null;
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _notesCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Notes',
                      hintText: 'Optional',
                    ),
                    maxLines: 3,
                  ),
                  const SizedBox(height: 12),
                  if (_type != LocationType.flight &&
                      PlacesService.instance.isConfigured)
                    OutlinedButton.icon(
                      onPressed: _searchGoogleMaps,
                      icon: const Icon(Icons.search),
                      label: Text(_placeId == null
                          ? 'Find on Google Maps'
                          : 'Change Google Maps link'),
                    )
                  else if (_type != LocationType.flight &&
                      !PlacesService.instance.isConfigured)
                    Text(
                      'Add GOOGLE_PLACES_API_KEY to .env to enable Google Maps search.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  if (_type != LocationType.flight && _placeId != null) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(Icons.check_circle_outline,
                            size: 16, color: Colors.green),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Linked to Google Maps',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            _placeId = null;
                            _latitude = null;
                            _longitude = null;
                          }),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          child: const Text('Remove'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              scrollBottomInset(context),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                FrostedTextButton(
                  label: 'CANCEL',
                  onTap: _saving ? () {} : () => Navigator.pop(context),
                ),
                FrostedTextButton(
                  label: _saving ? 'SAVING…' : 'SAVE',
                  accent: true,
                  onTap: _saving ? () {} : _save,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
