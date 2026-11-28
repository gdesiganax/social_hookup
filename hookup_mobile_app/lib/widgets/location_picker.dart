import 'package:material_ui/material_ui.dart';

import '../models/location_catalog.dart';

/// Shows a country / region / locality picker.
///
/// With [requireRegion] false the member may stop at the country ("All of
/// Nigeria") or region ("All of Lagos") level, which is how post audiences are
/// chosen. Returns null when the dialog is dismissed.
Future<LocationSelection?> showLocationPicker({
  required BuildContext context,
  required LocationCatalog catalog,
  required String title,
  String? description,
  LocationSelection? initial,
  bool requireRegion = false,
  String confirmLabel = 'Save',
}) {
  return showDialog<LocationSelection>(
    context: context,
    builder: (BuildContext context) => _LocationPickerDialog(
      catalog: catalog,
      title: title,
      description: description,
      initial: initial,
      requireRegion: requireRegion,
      confirmLabel: confirmLabel,
    ),
  );
}

class _LocationPickerDialog extends StatefulWidget {
  const _LocationPickerDialog({
    required this.catalog,
    required this.title,
    required this.description,
    required this.initial,
    required this.requireRegion,
    required this.confirmLabel,
  });

  final LocationCatalog catalog;
  final String title;
  final String? description;
  final LocationSelection? initial;
  final bool requireRegion;
  final String confirmLabel;

  @override
  State<_LocationPickerDialog> createState() => _LocationPickerDialogState();
}

class _LocationPickerDialogState extends State<_LocationPickerDialog> {
  late String _countryCode;
  String? _region;
  String? _locality;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    final initialCountry = widget.catalog.country(initial?.countryCode);
    _countryCode = initialCountry?.code ?? widget.catalog.countries.first.code;
    final region = initialCountry?.region(initial?.region);
    _region = region?.name;
    _locality = region != null && region.localities.contains(initial?.locality)
        ? initial?.locality
        : null;
  }

  LocationCountry get _country => widget.catalog.country(_countryCode)!;

  @override
  Widget build(BuildContext context) {
    final country = _country;
    final region = country.region(_region);
    final canSave = !widget.requireRegion || _region != null;

    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (widget.description != null) ...<Widget>[
              Text(
                widget.description!,
                style: const TextStyle(color: Color(0xFF6B5961)),
              ),
              const SizedBox(height: 16),
            ],
            DropdownButtonFormField<String>(
              initialValue: _countryCode,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Country',
                border: OutlineInputBorder(),
              ),
              items: <DropdownMenuItem<String>>[
                for (final option in widget.catalog.countries)
                  DropdownMenuItem<String>(
                    value: option.code,
                    child: Text(option.name),
                  ),
              ],
              onChanged: widget.catalog.countries.length < 2
                  ? null
                  : (String? value) {
                      if (value == null || value == _countryCode) {
                        return;
                      }
                      setState(() {
                        _countryCode = value;
                        _region = null;
                        _locality = null;
                      });
                    },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              key: ValueKey<String>('region-$_countryCode'),
              initialValue: _region,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: country.regionLabel,
                border: const OutlineInputBorder(),
              ),
              hint: Text(widget.requireRegion
                  ? 'Choose ${country.regionLabel.toLowerCase()}'
                  : 'All of ${country.name}'),
              items: <DropdownMenuItem<String?>>[
                if (!widget.requireRegion)
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text('All of ${country.name}'),
                  ),
                for (final option in country.regions)
                  DropdownMenuItem<String?>(
                    value: option.name,
                    child: Text(option.name),
                  ),
              ],
              onChanged: (String? value) {
                setState(() {
                  _region = value;
                  _locality = null;
                });
              },
            ),
            if (region != null) ...<Widget>[
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                key: ValueKey<String>('locality-${region.name}'),
                initialValue: _locality,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: '${country.localityLabel} (optional)',
                  border: const OutlineInputBorder(),
                ),
                items: <DropdownMenuItem<String?>>[
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text('All of ${region.name}'),
                  ),
                  for (final option in region.localities)
                    DropdownMenuItem<String?>(
                      value: option,
                      child: Text(option),
                    ),
                ],
                onChanged: (String? value) {
                  setState(() => _locality = value);
                },
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: canSave
              ? () => Navigator.of(context).pop(
                    LocationSelection(
                      countryCode: _countryCode,
                      region: _region,
                      locality: _locality,
                    ),
                  )
              : null,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
