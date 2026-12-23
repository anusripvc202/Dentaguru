import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';

/// Centralized OpenStreetMap configuration.
/// Production deployments can override tiles via:
/// `--dart-define=OSM_TILE_URL=https://api.maptiler.com/maps/streets-v2/{z}/{x}/{y}.png?key=YOUR_KEY`
class OsmMapConfig {
  static const String defaultTileUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

  static const String tileUrlTemplate = String.fromEnvironment(
    'OSM_TILE_URL',
    defaultValue: defaultTileUrl,
  );

  static const String userAgentPackageName = 'in.gshealth.app';

  /// Neutral country-level framing when no clinic pin has been selected yet (never saved as clinic coords).
  static const LatLng defaultViewportCenter = LatLng(20.5937, 78.9629);
  static const double defaultViewportZoom = 4.8;
  static const double selectedPinZoom = 15.0;

  /// Optional test hook to avoid live HTTP tile requests during headless widget tests.
  @visibleForTesting
  static TileProvider? debugTileProviderOverride;

  /// Optional test hook to simulate OpenStreetMap tile/network failure gracefully.
  @visibleForTesting
  static bool debugSimulateNetworkError = false;

  static bool get shouldSimulateNetworkError => debugSimulateNetworkError;

  static TileProvider resolveTileProvider() {
    if (debugTileProviderOverride != null) {
      return debugTileProviderOverride!;
    }
    return NetworkTileProvider();
  }
}

/// Deterministic 1x1 transparent PNG tile provider usable in tests or offline fallback.
class OfflinePlaceholderTileProvider extends TileProvider {
  static final Uint8List _transparentPng = Uint8List.fromList(const <int>[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
    0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
    0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  ]);

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MemoryImage(_transparentPng);
  }
}

class ClinicDirectionsHelper {
  /// Optional test override to capture launched direction URIs without invoking OS channels.
  @visibleForTesting
  static Future<bool> Function(Uri uri)? debugLaunchUriOverride;

  static bool hasValidCoordinates(double? latitude, double? longitude) {
    if (latitude == null || longitude == null) return false;
    if (!latitude.isFinite || !longitude.isFinite) return false;
    return latitude >= -90 && latitude <= 90 && longitude >= -180 && longitude <= 180;
  }

  static bool isValidPincode(String? pincode) {
    if (pincode == null) return false;
    return RegExp(r'^\d{6}$').hasMatch(pincode.trim());
  }

  static const Set<String> _allowedGoogleMapsHosts = {
    'google.com',
    'www.google.com',
    'maps.google.com',
    'google.co.in',
    'www.google.co.in',
    'maps.google.co.in',
    'maps.app.goo.gl',
    'goo.gl',
    'g.page',
    'share.google',
  };

  /// Normalizes a user-pasted Google Business Profile (GMB) / Google Maps URL.
  /// Returns `null` if empty, malformed, or not from an allowlisted Google Maps host.
  static String? normalizeGoogleMapsUrl(String? raw) {
    if (raw == null) return null;
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (!trimmed.contains('://')) {
      final lower = trimmed.toLowerCase();
      if (lower.startsWith('www.google.') ||
          lower.startsWith('google.') ||
          lower.startsWith('maps.google.') ||
          lower.startsWith('maps.app.goo.gl/') ||
          lower.startsWith('goo.gl/maps') ||
          lower.startsWith('g.page/') ||
          lower.startsWith('share.google/')) {
        trimmed = 'https://$trimmed';
      } else {
        return null;
      }
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasAuthority) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') return null;
    final host = uri.host.toLowerCase();
    if (!_allowedGoogleMapsHosts.contains(host)) return null;
    if (host == 'goo.gl' && !uri.path.toLowerCase().startsWith('/maps')) {
      return null;
    }
    if ((host == 'google.com' ||
            host == 'www.google.com' ||
            host == 'google.co.in' ||
            host == 'www.google.co.in') &&
        !uri.path.toLowerCase().startsWith('/maps')) {
      return null;
    }
    return uri.replace(scheme: 'https').toString();
  }

  static bool isGoogleMapsUrl(String? raw) => normalizeGoogleMapsUrl(raw) != null;

  /// Returns a saved Google Maps / GMB URL from either [mapsUrl] or [placeId].
  static String? extractSavedMapsUrl({String? mapsUrl, String? placeId}) {
    final fromUrl = normalizeGoogleMapsUrl(mapsUrl);
    if (fromUrl != null) return fromUrl;
    return normalizeGoogleMapsUrl(placeId);
  }

  /// Best-effort extracts latitude/longitude from a Google Maps URL when embedded
  /// (e.g. `@17.4501,78.3891`, `!3d17.4501!4d78.3891`, `q=17.4501,78.3891`, `ll=...`).
  static ({double latitude, double longitude})? extractCoordinatesFromGoogleMapsUrl(String? raw) {
    final normalized = normalizeGoogleMapsUrl(raw);
    if (normalized == null) return null;

    ({double latitude, double longitude})? fromMatch(String? latStr, String? lngStr) {
      final lat = double.tryParse((latStr ?? '').trim());
      final lng = double.tryParse((lngStr ?? '').trim());
      if (hasValidCoordinates(lat, lng)) {
        return (latitude: double.parse(lat!.toStringAsFixed(6)), longitude: double.parse(lng!.toStringAsFixed(6)));
      }
      return null;
    }

    // Exact pin format inside Google Maps URLs: !3d<lat>!4d<lng>
    final pinMatch = RegExp(r'!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)').firstMatch(normalized);
    if (pinMatch != null) {
      final parsed = fromMatch(pinMatch.group(1), pinMatch.group(2));
      if (parsed != null) return parsed;
    }

    // Viewport format: @<lat>,<lng>,15z
    final atMatch = RegExp(r'@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)').firstMatch(normalized);
    if (atMatch != null) {
      final parsed = fromMatch(atMatch.group(1), atMatch.group(2));
      if (parsed != null) return parsed;
    }

    // Query parameter format: q=, query=, ll=, destination=
    final uri = Uri.tryParse(normalized);
    if (uri != null) {
      for (final key in const ['destination', 'query', 'q', 'll']) {
        final val = uri.queryParameters[key];
        if (val == null) continue;
        final pair = RegExp(r'^(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)$').firstMatch(val.trim());
        if (pair != null) {
          final parsed = fromMatch(pair.group(1), pair.group(2));
          if (parsed != null) return parsed;
        }
      }
    }
    return null;
  }

  static String composeAddressQuery({
    String clinicName = '',
    String clinicAddress = '',
    String city = '',
    String state = '',
    String pincode = '',
  }) {
    final parts = <String>[];
    void addUnique(String raw) {
      final clean = raw.trim();
      if (clean.isEmpty) return;
      final lower = clean.toLowerCase();
      if (!parts.any((p) => p.toLowerCase() == lower || p.toLowerCase().contains(lower))) {
        parts.add(clean);
      }
    }

    addUnique(clinicName);
    addUnique(clinicAddress);
    addUnique(city);
    addUnique(state);
    addUnique(pincode);
    return parts.join(', ');
  }

  /// Builds the primary Google Maps directions URI.
  /// - Uses the saved Google Maps / GMB link directly when available.
  /// - Falls back to exact coordinates when valid latitude & longitude are saved.
  /// - Falls back to the saved clinic address when coordinates are unavailable for an existing doctor.
  /// - Returns `null` when none exist (never fabricates fake coords).
  static Uri? buildDirectionsUri({
    double? latitude,
    double? longitude,
    String? mapsUrl,
    String? placeId,
    String clinicName = '',
    String clinicAddress = '',
    String city = '',
    String state = '',
    String pincode = '',
  }) {
    final savedUrl = extractSavedMapsUrl(mapsUrl: mapsUrl, placeId: placeId);
    if (savedUrl != null) {
      return Uri.parse(savedUrl);
    }

    if (hasValidCoordinates(latitude, longitude)) {
      final latStr = latitude!.toStringAsFixed(6);
      final lngStr = longitude!.toStringAsFixed(6);
      return Uri.parse(
        'https://www.google.com/maps/dir/?api=1&destination=${Uri.encodeComponent('$latStr,$lngStr')}',
      );
    }

    final query = composeAddressQuery(
      clinicName: clinicName,
      clinicAddress: clinicAddress,
      city: city,
      state: state,
      pincode: pincode,
    );
    if (query.isEmpty) return null;

    return Uri.parse(
      'https://www.google.com/maps/dir/?api=1&destination=${Uri.encodeComponent(query)}',
    );
  }

  /// Builds an official "Open in Google Maps" search/place URI.
  /// - Returns the saved GMB / Google Maps link directly when present.
  /// - Uses `query=<lat>,<lng>` and includes `query_place_id=<placeId>` when a Google Place ID is present.
  /// - Falls back to the composed clinic address when coordinates are absent.
  static Uri? buildGoogleMapsPlaceUri({
    double? latitude,
    double? longitude,
    String? mapsUrl,
    String? placeId,
    String clinicName = '',
    String clinicAddress = '',
    String city = '',
    String district = '',
    String state = '',
    String pincode = '',
  }) {
    final savedUrl = extractSavedMapsUrl(mapsUrl: mapsUrl, placeId: placeId);
    if (savedUrl != null) {
      return Uri.parse(savedUrl);
    }

    final cleanPlaceId = (placeId ?? '').trim();
    final lowerPlaceId = cleanPlaceId.toLowerCase();
    final isGooglePlaceId = cleanPlaceId.isNotEmpty &&
        !lowerPlaceId.startsWith('osm:') &&
        !lowerPlaceId.startsWith('photon:') &&
        !RegExp(r'^\d+$').hasMatch(cleanPlaceId);

    if (hasValidCoordinates(latitude, longitude)) {
      final latStr = latitude!.toStringAsFixed(6);
      final lngStr = longitude!.toStringAsFixed(6);
      final queryValue = clinicName.trim().isNotEmpty && isGooglePlaceId
          ? clinicName.trim()
          : '$latStr,$lngStr';
      final params = <String, String>{
        'api': '1',
        'query': queryValue,
        if (isGooglePlaceId) 'query_place_id': cleanPlaceId,
      };
      return Uri.https('www.google.com', '/maps/search/', params);
    }

    final query = composeAddressQuery(
      clinicName: clinicName,
      clinicAddress: clinicAddress,
      city: city.isNotEmpty ? city : district,
      state: state,
      pincode: pincode,
    );
    if (query.isEmpty) return null;

    final params = <String, String>{
      'api': '1',
      'query': query,
      if (isGooglePlaceId) 'query_place_id': cleanPlaceId,
    };
    return Uri.https('www.google.com', '/maps/search/', params);
  }

  static Future<bool> launchGoogleMaps({
    required BuildContext context,
    double? latitude,
    double? longitude,
    String? mapsUrl,
    String? placeId,
    String clinicName = '',
    String clinicAddress = '',
    String city = '',
    String district = '',
    String state = '',
    String pincode = '',
  }) async {
    final uri = buildGoogleMapsPlaceUri(
      latitude: latitude,
      longitude: longitude,
      mapsUrl: mapsUrl,
      placeId: placeId,
      clinicName: clinicName,
      clinicAddress: clinicAddress,
      city: city,
      district: district,
      state: state,
      pincode: pincode,
    );
    if (uri == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Select or enter a clinic location first to open in Google Maps.'),
            backgroundColor: AppTheme.gsNavy,
          ),
        );
      }
      return false;
    }

    final testOverride = debugLaunchUriOverride;
    if (testOverride != null) {
      return testOverride(uri);
    }

    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        return true;
      }
    } catch (_) {}

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to open Google Maps on this device.'),
          backgroundColor: AppTheme.gsRed,
        ),
      );
    }
    return false;
  }

  /// OpenStreetMap web fallback URI when coordinates or address are available.
  static Uri? buildOsmFallbackUri({
    double? latitude,
    double? longitude,
    String clinicName = '',
    String clinicAddress = '',
    String city = '',
    String state = '',
    String pincode = '',
  }) {
    if (hasValidCoordinates(latitude, longitude)) {
      final latStr = latitude!.toStringAsFixed(6);
      final lngStr = longitude!.toStringAsFixed(6);
      return Uri.parse('https://www.openstreetmap.org/?mlat=$latStr&mlon=$lngStr#map=16/$latStr/$lngStr');
    }
    final query = composeAddressQuery(
      clinicName: clinicName,
      clinicAddress: clinicAddress,
      city: city,
      state: state,
      pincode: pincode,
    );
    if (query.isEmpty) return null;
    return Uri.parse('https://www.openstreetmap.org/search?query=${Uri.encodeComponent(query)}');
  }

  static Future<bool> launchDirections({
    required BuildContext context,
    double? latitude,
    double? longitude,
    String? mapsUrl,
    String? placeId,
    String clinicName = '',
    String clinicAddress = '',
    String city = '',
    String state = '',
    String pincode = '',
  }) async {
    final primaryUri = buildDirectionsUri(
      latitude: latitude,
      longitude: longitude,
      mapsUrl: mapsUrl,
      placeId: placeId,
      clinicName: clinicName,
      clinicAddress: clinicAddress,
      city: city,
      state: state,
      pincode: pincode,
    );
    if (primaryUri == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Clinic location is not available for directions.'),
            backgroundColor: AppTheme.gsNavy,
          ),
        );
      }
      return false;
    }

    final testOverride = debugLaunchUriOverride;
    if (testOverride != null) {
      return testOverride(primaryUri);
    }

    try {
      if (await launchUrl(primaryUri, mode: LaunchMode.externalApplication)) {
        return true;
      }
    } catch (_) {}

    final osmUri = buildOsmFallbackUri(
      latitude: latitude,
      longitude: longitude,
      clinicName: clinicName,
      clinicAddress: clinicAddress,
      city: city,
      state: state,
      pincode: pincode,
    );
    if (osmUri != null) {
      try {
        if (await launchUrl(osmUri, mode: LaunchMode.externalApplication)) {
          return true;
        }
      } catch (_) {}
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to open maps application on this device.'),
          backgroundColor: AppTheme.gsRed,
        ),
      );
    }
    return false;
  }
}

/// Compact location preview card.
/// - When a Google Maps / GMB link is configured (`mapsUrl`), displays a clean
///   Google Maps Directions Link card (no OSM tile loading).
/// - Otherwise falls back to the legacy OpenStreetMap preview for saved coordinates.
class OsmLocationPreviewCard extends StatefulWidget {
  final double? latitude;
  final double? longitude;
  final String mapsUrl;
  final String title;
  final String subtitle;
  final VoidCallback? onChangeLocation;
  final VoidCallback? onRemoveLocation;
  final VoidCallback? onOpenDirections;
  final VoidCallback? onOpenGoogleMaps;
  final double mapHeight;

  const OsmLocationPreviewCard({
    super.key,
    this.latitude,
    this.longitude,
    this.mapsUrl = '',
    this.title = 'Selected Clinic Location',
    this.subtitle = '',
    this.onChangeLocation,
    this.onRemoveLocation,
    this.onOpenDirections,
    this.onOpenGoogleMaps,
    this.mapHeight = 136,
  });

  @override
  State<OsmLocationPreviewCard> createState() => _OsmLocationPreviewCardState();
}

class _OsmLocationPreviewCardState extends State<OsmLocationPreviewCard> {
  bool _tileLoadError = false;

  @override
  void initState() {
    super.initState();
    _tileLoadError = OsmMapConfig.debugSimulateNetworkError;
  }

  @override
  Widget build(BuildContext context) {
    final savedMapsUrl = ClinicDirectionsHelper.extractSavedMapsUrl(mapsUrl: widget.mapsUrl);
    final hasValidCoords = ClinicDirectionsHelper.hasValidCoordinates(widget.latitude, widget.longitude);
    final showGmbCard = savedMapsUrl != null || !hasValidCoords;

    if (showGmbCard) {
      return Container(
        key: const Key('gmb_location_preview_card'),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFBFDBFE)),
        ),
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: const Icon(Icons.directions_rounded, size: 20, color: Color(0xFF1D4ED8)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        savedMapsUrl != null
                            ? 'Google Maps directions link connected'
                            : 'No Google Maps link added yet',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: savedMapsUrl != null ? const Color(0xFF1D4ED8) : const Color(0xFF64748B),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (widget.subtitle.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                widget.subtitle.trim(),
                key: const Key('osm_preview_coords_text'),
                style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (savedMapsUrl != null) ...[
              const SizedBox(height: 6),
              Text(
                savedMapsUrl,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
              ),
            ],
            if (widget.onChangeLocation != null ||
                widget.onRemoveLocation != null ||
                widget.onOpenDirections != null ||
                widget.onOpenGoogleMaps != null) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (widget.onOpenDirections != null)
                    ElevatedButton.icon(
                      key: const Key('osm_preview_directions_btn'),
                      onPressed: widget.onOpenDirections,
                      icon: const Icon(Icons.directions_rounded, size: 15),
                      label: const Text(
                        'Get Directions',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.gsNavy,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        minimumSize: const Size(0, 34),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  if (widget.onOpenGoogleMaps != null)
                    OutlinedButton.icon(
                      key: const Key('osm_preview_open_google_maps_btn'),
                      onPressed: widget.onOpenGoogleMaps,
                      icon: const Icon(Icons.open_in_new_rounded, size: 14),
                      label: const Text(
                        'Open in Google Maps',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF1D4ED8),
                        side: const BorderSide(color: Color(0xFF93C5FD)),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        minimumSize: const Size(0, 34),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  if (widget.onChangeLocation != null)
                    OutlinedButton.icon(
                      key: const Key('osm_preview_change_location_btn'),
                      onPressed: widget.onChangeLocation,
                      icon: const Icon(Icons.edit_location_alt_outlined, size: 15),
                      label: const Text(
                        'Change Link',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.gsNavy,
                        side: const BorderSide(color: AppTheme.gsNavy),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        minimumSize: const Size(0, 34),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  if (widget.onRemoveLocation != null)
                    TextButton.icon(
                      key: const Key('osm_preview_remove_location_btn'),
                      onPressed: widget.onRemoveLocation,
                      icon: const Icon(Icons.link_off_rounded, size: 15),
                      label: const Text(
                        'Remove Link',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.gsRed,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        minimumSize: const Size(0, 34),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      );
    }

    final point = LatLng(widget.latitude!, widget.longitude!);
    final coordLabel =
        'Lat: ${widget.latitude!.toStringAsFixed(5)}, Lng: ${widget.longitude!.toStringAsFixed(5)}';

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: widget.mapHeight,
            child: Stack(
              children: [
                if (_tileLoadError)
                  Container(
                    key: const Key('osm_preview_network_fallback'),
                    color: const Color(0xFFE2E8F0),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(12),
                    child: const Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.wifi_off_rounded, size: 22, color: Color(0xFF475569)),
                        SizedBox(height: 4),
                        Text(
                          'Map preview unavailable offline. Coordinates saved.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                        ),
                      ],
                    ),
                  )
                else
                  IgnorePointer(
                    child: FlutterMap(
                      key: ValueKey('osm_preview_${widget.latitude}_${widget.longitude}'),
                      options: MapOptions(
                        initialCenter: point,
                        initialZoom: OsmMapConfig.selectedPinZoom,
                        interactionOptions: const InteractionOptions(
                          flags: InteractiveFlag.none,
                        ),
                      ),
                      children: [
                        TileLayer(
                          urlTemplate: OsmMapConfig.tileUrlTemplate,
                          userAgentPackageName: OsmMapConfig.userAgentPackageName,
                          tileProvider: OsmMapConfig.resolveTileProvider(),
                          errorTileCallback: (_, __, ___) {
                            if (mounted && !_tileLoadError) {
                              setState(() => _tileLoadError = true);
                            }
                          },
                        ),
                        MarkerLayer(
                          markers: [
                            Marker(
                              point: point,
                              width: 40,
                              height: 40,
                              alignment: Alignment.topCenter,
                              child: const Icon(
                                Icons.location_pin,
                                color: AppTheme.gsRed,
                                size: 36,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                Positioned(
                  right: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      '© OpenStreetMap contributors',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF334155),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.pin_drop_rounded, size: 16, color: AppTheme.gsRed),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        widget.title,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  widget.subtitle.trim().isNotEmpty ? '${widget.subtitle} • $coordLabel' : coordLabel,
                  key: const Key('osm_preview_coords_text'),
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFF64748B),
                    fontFeatures: [ui.FontFeature.tabularFigures()],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (widget.onChangeLocation != null ||
                    widget.onRemoveLocation != null ||
                    widget.onOpenDirections != null ||
                    widget.onOpenGoogleMaps != null) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (widget.onChangeLocation != null)
                        OutlinedButton.icon(
                          key: const Key('osm_preview_change_location_btn'),
                          onPressed: widget.onChangeLocation,
                          icon: const Icon(Icons.edit_location_alt_outlined, size: 15),
                          label: const Text(
                            'Change Location',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.gsNavy,
                            side: const BorderSide(color: AppTheme.gsNavy),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            minimumSize: const Size(0, 32),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      if (widget.onOpenGoogleMaps != null)
                        OutlinedButton.icon(
                          key: const Key('osm_preview_open_google_maps_btn'),
                          onPressed: widget.onOpenGoogleMaps,
                          icon: const Icon(Icons.open_in_new_rounded, size: 14),
                          label: const Text(
                            'Open in Google Maps',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF1D4ED8),
                            side: const BorderSide(color: Color(0xFF93C5FD)),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            minimumSize: const Size(0, 32),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      if (widget.onRemoveLocation != null)
                        TextButton.icon(
                          key: const Key('osm_preview_remove_location_btn'),
                          onPressed: widget.onRemoveLocation,
                          icon: const Icon(Icons.location_off_outlined, size: 15),
                          label: const Text(
                            'Remove Pin',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          style: TextButton.styleFrom(
                            foregroundColor: AppTheme.gsRed,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            minimumSize: const Size(0, 32),
                          ),
                        ),
                      if (widget.onOpenDirections != null)
                        ElevatedButton.icon(
                          key: const Key('osm_preview_directions_btn'),
                          onPressed: widget.onOpenDirections,
                          icon: const Icon(Icons.directions_rounded, size: 15),
                          label: const Text(
                            'Get Directions',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.gsNavy,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            minimumSize: const Size(0, 32),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
