import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/location.dart';
import '../providers/locations_provider.dart' show updateLocation, createLocation;
import '../services/places_service.dart';
import 'places_picker_sheet.dart';

class EditLocationDialog extends StatefulWidget {
  /// Pass [location] to edit an existing one; leave null to create a new one.
  const EditLocationDialog({super.key, this.location});
  final Location? location;

  @override
  State<EditLocationDialog> createState() => _EditLocationDialogState();
}

class _EditLocationDialogState extends State<EditLocationDialog> {
  late final TextEditingController _nameCtrl;
  late LocationType _type;
  String? _placeId;
  bool _saving = false;

  bool get _isNew => widget.location == null;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.location?.name ?? '');
    _type = widget.location?.type ?? LocationType.cinema;
    _placeId = widget.location?.googlePlaceId;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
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
      setState(() => _placeId = result.placeId);
    }
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Name is required.')));
      return;
    }
    setState(() => _saving = true);
    try {
      final db = Supabase.instance.client;
      final Location result;
      if (_isNew) {
        result = await createLocation(db, name, _type, _placeId);
      } else {
        result = await updateLocation(
          db,
          widget.location!.copyWith(
            name: name,
            type: _type,
            googlePlaceId: _placeId,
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
    return AlertDialog(
      title: Text(_isNew ? 'New location' : 'Edit location'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Name *'),
              textCapitalization: TextCapitalization.words,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<LocationType>(
              value: _type,
              decoration: const InputDecoration(labelText: 'Location type'),
              items: LocationType.values
                  .map((t) => DropdownMenuItem(value: t, child: Text(t.label)))
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _type = v);
              },
            ),
            const SizedBox(height: 12),
            if (PlacesService.instance.isConfigured)
              OutlinedButton.icon(
                onPressed: _searchGoogleMaps,
                icon: const Icon(Icons.search),
                label: Text(_placeId == null
                    ? 'Find on Google Maps'
                    : 'Change Google Maps link'),
              ),
            if (_placeId != null) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  const Icon(Icons.check_circle_outline,
                      size: 16, color: Colors.green),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text('Linked to Google Maps',
                        style: Theme.of(context).textTheme.bodySmall),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _placeId = null),
                    style:
                        TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    child: const Text('Remove'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
      ],
    );
  }
}
