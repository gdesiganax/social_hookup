/// Countries, regions and localities served by `api/locations.php`.
///
/// The structure is country-agnostic: Nigeria uses State / Local government
/// area, other countries can use Province / City without app changes.
class LocationCatalog {
  const LocationCatalog(this.countries);

  final List<LocationCountry> countries;

  static const LocationCatalog empty = LocationCatalog(<LocationCountry>[]);

  bool get isEmpty => countries.isEmpty;

  factory LocationCatalog.fromJson(Map<String, dynamic> json) {
    final raw = json['countries'];
    if (raw is! List) {
      return empty;
    }
    return LocationCatalog(
      raw
          .whereType<Map>()
          .map((Map item) =>
              LocationCountry.fromJson(Map<String, dynamic>.from(item)))
          .where((LocationCountry country) => country.code.isNotEmpty)
          .toList(growable: false),
    );
  }

  LocationCountry? country(String? code) {
    if (code == null) {
      return null;
    }
    for (final country in countries) {
      if (country.code == code) {
        return country;
      }
    }
    return null;
  }

  /// "Ikeja, Lagos", "Lagos, Nigeria" or "Nigeria".
  String label(LocationSelection selection) {
    final countryName =
        country(selection.countryCode)?.name ?? selection.countryCode;
    final region = selection.region;
    final locality = selection.locality;
    if (locality != null && region != null) {
      return '$locality, $region';
    }
    if (region != null) {
      return '$region, $countryName';
    }
    return countryName;
  }
}

class LocationCountry {
  const LocationCountry({
    required this.code,
    required this.name,
    required this.regionLabel,
    required this.localityLabel,
    required this.regions,
  });

  final String code;
  final String name;
  final String regionLabel;
  final String localityLabel;
  final List<LocationRegion> regions;

  factory LocationCountry.fromJson(Map<String, dynamic> json) {
    final regions = json['regions'];
    return LocationCountry(
      code: (json['code'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      regionLabel: (json['region_label'] ?? 'Region').toString(),
      localityLabel: (json['locality_label'] ?? 'City').toString(),
      regions: regions is List
          ? regions
              .whereType<Map>()
              .map((Map item) =>
                  LocationRegion.fromJson(Map<String, dynamic>.from(item)))
              .toList(growable: false)
          : const <LocationRegion>[],
    );
  }

  LocationRegion? region(String? name) {
    if (name == null) {
      return null;
    }
    for (final region in regions) {
      if (region.name == name) {
        return region;
      }
    }
    return null;
  }
}

class LocationRegion {
  const LocationRegion({required this.name, required this.localities});

  final String name;
  final List<String> localities;

  factory LocationRegion.fromJson(Map<String, dynamic> json) {
    final localities = json['localities'];
    return LocationRegion(
      name: (json['name'] ?? '').toString(),
      localities: localities is List
          ? localities.map((dynamic value) => value.toString()).toList()
          : const <String>[],
    );
  }
}

/// A chosen location. A null [region] means the whole country and a null
/// [locality] means the whole region.
class LocationSelection {
  const LocationSelection({
    required this.countryCode,
    this.region,
    this.locality,
  });

  final String countryCode;
  final String? region;
  final String? locality;

  /// Reads `location_*`/`target_*`/plain keys from an API row.
  static LocationSelection? fromRow(
    Map<String, dynamic> row, {
    String countryKey = 'country_code',
    String regionKey = 'region',
    String localityKey = 'locality',
  }) {
    final country = _clean(row[countryKey]);
    if (country == null) {
      return null;
    }
    return LocationSelection(
      countryCode: country,
      region: _clean(row[regionKey]),
      locality: _clean(row[localityKey]),
    );
  }

  static String? _clean(dynamic value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  @override
  bool operator ==(Object other) =>
      other is LocationSelection &&
      other.countryCode == countryCode &&
      other.region == region &&
      other.locality == locality;

  @override
  int get hashCode => Object.hash(countryCode, region, locality);
}
