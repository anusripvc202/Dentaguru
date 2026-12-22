import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/clinic_directions_helper.dart';

/// Structured clinic location returned when a user confirms a location anywhere in India.
class MapLocationSelectionResult {
  final String address;
  final String city;
  final String district;
  final String state;
  final String pincode;
  final String country;
  final double latitude;
  final double longitude;
  final String placeId;
  final String locationName;

  const MapLocationSelectionResult({
    required this.address,
    required this.city,
    this.district = '',
    required this.state,
    required this.pincode,
    this.country = 'India',
    required this.latitude,
    required this.longitude,
    this.placeId = '',
    required this.locationName,
  });
}

class MapLocationPickerDialog extends StatefulWidget {
  final String initialAddress;
  final String initialCity;
  final String initialDistrict;
  final String initialState;
  final String initialPincode;
  final String initialCountry;
  final String initialPlaceId;
  final double? initialLat;
  final double? initialLng;
  final bool isDentist;
  final Function(
    String address,
    String city,
    String pincode,
    double lat,
    double lng,
    String locationName,
  )? onLocationSelected;
  final Function(MapLocationSelectionResult result)? onSelectionConfirmed;

  /// Optional test hook to mock India-wide location search / Google Places Autocomplete in tests.
  @visibleForTesting
  static Future<List<Map<String, dynamic>>> Function(String query)? debugSearchOverride;

  /// Optional test hook to mock Google Place Details lookup in tests.
  @visibleForTesting
  static Future<Map<String, dynamic>?> Function(String placeId)? debugPlaceDetailsOverride;

  /// Optional test hook to mock reverse geocoding when user taps/drags the marker in tests.
  @visibleForTesting
  static Future<Map<String, dynamic>?> Function(double lat, double lng)? debugReverseGeocodeOverride;

  const MapLocationPickerDialog({
    super.key,
    required this.initialAddress,
    required this.initialCity,
    this.initialDistrict = '',
    this.initialState = '',
    required this.initialPincode,
    this.initialCountry = 'India',
    this.initialPlaceId = '',
    this.initialLat,
    this.initialLng,
    this.isDentist = true,
    this.onLocationSelected,
    this.onSelectionConfirmed,
  });

  static Future<MapLocationSelectionResult?> show({
    required BuildContext context,
    required String initialAddress,
    required String initialCity,
    String initialDistrict = '',
    String initialState = '',
    required String initialPincode,
    String initialCountry = 'India',
    String initialPlaceId = '',
    double? initialLat,
    double? initialLng,
    bool isDentist = true,
    Function(
      String address,
      String city,
      String pincode,
      double lat,
      double lng,
      String locationName,
    )? onLocationSelected,
    Function(MapLocationSelectionResult result)? onSelectionConfirmed,
  }) {
    return showDialog<MapLocationSelectionResult>(
      context: context,
      builder: (ctx) => MapLocationPickerDialog(
        initialAddress: initialAddress,
        initialCity: initialCity,
        initialDistrict: initialDistrict,
        initialState: initialState,
        initialPincode: initialPincode,
        initialCountry: initialCountry,
        initialPlaceId: initialPlaceId,
        initialLat: initialLat,
        initialLng: initialLng,
        isDentist: isDentist,
        onLocationSelected: onLocationSelected,
        onSelectionConfirmed: onSelectionConfirmed,
      ),
    );
  }

  @override
  State<MapLocationPickerDialog> createState() => _MapLocationPickerDialogState();
}

class _MapLocationPickerDialogState extends State<MapLocationPickerDialog> {
  final GlobalKey _mapContainerKey = GlobalKey();
  final MapController _mapController = MapController();
  final _searchController = TextEditingController();
  final _customAddressController = TextEditingController();
  final _customCityController = TextEditingController();
  final _customDistrictController = TextEditingController();
  final _customStateController = TextEditingController();
  final _customPincodeController = TextEditingController();
  final _customCountryController = TextEditingController();

  late String _sessionToken;
  Timer? _debounceTimer;
  int _searchRequestSeq = 0;

  LatLng? _selectedPoint;
  late LatLng _viewportCenter;
  late double _currentZoom;
  String _selectedName = 'Selected Clinic Location';
  String _selectedPlaceId = '';
  bool _isSearching = false;
  bool _isResolvingDetails = false;
  bool _isDraggingMarker = false;
  bool _hasMapTileError = false;
  int _tileReloadKey = 0;
  String? _searchStatus;
  String? _selectionError;
  List<Map<String, dynamic>> _searchResults = const [];

  static String _generateSessionToken() {
    final rand = Random();
    final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final salt = List.generate(8, (_) => rand.nextInt(36).toRadixString(36)).join();
    return 'gsin-$ts-$salt';
  }

  @override
  void initState() {
    super.initState();
    _sessionToken = _generateSessionToken();
    final hasValidInit = ClinicDirectionsHelper.hasValidCoordinates(
      widget.initialLat,
      widget.initialLng,
    );
    if (hasValidInit) {
      _selectedPoint = LatLng(widget.initialLat!, widget.initialLng!);
      _viewportCenter = _selectedPoint!;
      _currentZoom = OsmMapConfig.selectedPinZoom;
      _selectedName = 'Saved Clinic Location';
    } else {
      // Neutral India-wide overview when no clinic pin has been selected yet (never hardcoded Hyderabad).
      _selectedPoint = null;
      _viewportCenter = OsmMapConfig.defaultViewportCenter;
      _currentZoom = OsmMapConfig.defaultViewportZoom;
    }

    _hasMapTileError = OsmMapConfig.shouldSimulateNetworkError;
    _customAddressController.text = widget.initialAddress;
    _customCityController.text = widget.initialCity;
    _customDistrictController.text = widget.initialDistrict;
    _customStateController.text = widget.initialState;
    _customPincodeController.text = widget.initialPincode;
    _customCountryController.text =
        widget.initialCountry.trim().isNotEmpty ? widget.initialCountry.trim() : 'India';
    _selectedPlaceId = widget.initialPlaceId.trim();
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchController.dispose();
    _customAddressController.dispose();
    _customCityController.dispose();
    _customDistrictController.dispose();
    _customStateController.dispose();
    _customPincodeController.dispose();
    _customCountryController.dispose();
    super.dispose();
  }

  void _setPin(LatLng point, {double? zoom, String? label, bool moveCamera = true}) {
    final clampedLat = double.parse(point.latitude.clamp(-85.0, 85.0).toStringAsFixed(6));
    final clampedLng = double.parse(point.longitude.clamp(-180.0, 180.0).toStringAsFixed(6));
    final updatedPoint = LatLng(clampedLat, clampedLng);
    final targetZoom = (zoom ?? _currentZoom).clamp(3.0, 18.0);

    setState(() {
      _selectedPoint = updatedPoint;
      _viewportCenter = updatedPoint;
      _currentZoom = targetZoom;
      _selectionError = null;
      if (label != null && label.trim().isNotEmpty) {
        _selectedName = label.trim();
      }
    });

    if (moveCamera) {
      try {
        _mapController.move(updatedPoint, _currentZoom);
      } catch (_) {}
    }
  }

  void _handleMarkerPointerMove(Offset globalPosition) {
    final renderBox = _mapContainerKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    try {
      final localOffset = renderBox.globalToLocal(globalPosition);
      final draggedLatLng = _mapController.camera.offsetToCrs(localOffset);
      _setPin(draggedLatLng, label: 'Adjusted Clinic Pin', moveCamera: false);
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> _directIndiaNominatimReverseGeocode(LatLng point) async {
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'json',
        'addressdetails': '1',
        'lat': point.latitude.toStringAsFixed(6),
        'lon': point.longitude.toStringAsFixed(6),
      });
      final res = await http.get(
        uri,
        headers: const {
          'User-Agent': 'GSHealthApp/1.0 (in.gshealth.app)',
          'Accept': 'application/json',
          'Accept-Language': 'en-IN,en;q=0.9',
        },
      ).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) {
          final map = Map<String, dynamic>.from(decoded);
          final addr = map['address'] is Map
              ? Map<String, dynamic>.from(map['address'] as Map)
              : const <String, dynamic>{};
          final rawPid = (map['place_id'] ?? '').toString().trim();
          final city = (addr['city'] ??
                  addr['town'] ??
                  addr['village'] ??
                  addr['municipality'] ??
                  addr['hamlet'] ??
                  addr['suburb'] ??
                  '')
              .toString()
              .trim();
          final rawDistrict =
              (addr['state_district'] ?? addr['district'] ?? addr['county'] ?? city)
                  .toString()
                  .trim();
          final district =
              rawDistrict.replaceAll(RegExp(r'\s+district$', caseSensitive: false), '').trim();
          return {
            'formattedAddress': (map['display_name'] ?? '').toString().trim(),
            'name': (map['name'] ?? '').toString().trim(),
            'city': city,
            'district': district,
            'state': (addr['state'] ?? addr['region'] ?? '').toString().trim(),
            'pincode': (addr['postcode'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), ''),
            'country': (addr['country'] ?? 'India').toString().trim(),
            if (rawPid.isNotEmpty) 'placeId': rawPid.startsWith('osm:') ? rawPid : 'osm:$rawPid',
            'source': 'nominatim_direct',
          };
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> _maybeReverseGeocode(LatLng point) async {
    final override = MapLocationPickerDialog.debugReverseGeocodeOverride;
    // Skip live HTTP reverse-geocode when widget tests use debugSearchOverride without reverse hook
    if (override == null && MapLocationPickerDialog.debugSearchOverride != null) {
      return;
    }
    try {
      Map<String, dynamic>? place = override != null
          ? await override(point.latitude, point.longitude)
          : await ApiService().reverseGeocodeLocation(
              latitude: point.latitude,
              longitude: point.longitude,
            );
      if (!mounted) return;
      final initialSource = (place?['source'] ?? '').toString().trim().toLowerCase();
      final initialAddr =
          (place?['formattedAddress'] ?? place?['display_name'] ?? '').toString().trim();
      final initialCity = (place?['city'] ?? '').toString().trim();
      if (override == null &&
          (place == null ||
              initialSource == 'coordinates_only' ||
              (initialAddr.isEmpty && initialCity.isEmpty))) {
        final directPlace = await _directIndiaNominatimReverseGeocode(point);
        if (!mounted) return;
        if (directPlace != null) {
          place = directPlace;
        }
      }
      if (!mounted || place == null) return;
      final addr = (place['formattedAddress'] ?? place['display_name'] ?? '').toString().trim();
      final city = (place['city'] ?? '').toString().trim();
      final district = (place['district'] ?? '').toString().trim();
      final state = (place['state'] ?? '').toString().trim();
      final pincode = (place['pincode'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '');
      final country = (place['country'] ?? '').toString().trim();
      final rawPlaceId = (place['placeId'] ?? place['place_id'] ?? '').toString().trim();
      final placeId = RegExp(r'^\d+$').hasMatch(rawPlaceId) ? 'osm:$rawPlaceId' : rawPlaceId;
      final name = (place['name'] ?? '').toString().trim();
      final isGenericPinName = name.toLowerCase().contains('adjusted clinic') ||
          name.toLowerCase() == 'selected clinic location' ||
          name.toLowerCase() == 'selected clinic pin';

      setState(() {
        if (addr.isNotEmpty) _customAddressController.text = addr;
        if (city.isNotEmpty) _customCityController.text = city;
        if (district.isNotEmpty) _customDistrictController.text = district;
        if (state.isNotEmpty) _customStateController.text = state;
        if (pincode.length == 6) _customPincodeController.text = pincode;
        if (country.isNotEmpty) _customCountryController.text = country;
        if (placeId.isNotEmpty) _selectedPlaceId = placeId;
        if (name.isNotEmpty && !isGenericPinName) _selectedName = name;
      });
    } catch (_) {
      // Keep coordinates & manual address fields untouched on offline reverse-geocode failure
    }
  }

  void _zoomBy(double delta) {
    final nextZoom = (_currentZoom + delta).clamp(3.0, 18.0);
    final targetCenter = _selectedPoint ?? _viewportCenter;
    setState(() => _currentZoom = nextZoom);
    try {
      _mapController.move(targetCenter, nextZoom);
    } catch (_) {}
  }

  void _onSearchQueryChanged(String value) {
    _debounceTimer?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _searchResults = const [];
        _searchStatus = null;
        _isSearching = false;
      });
      return;
    }
    if (trimmed.length < 2) return;
    _debounceTimer = Timer(const Duration(milliseconds: 350), () {
      if (mounted) _searchPlace();
    });
  }

  Future<List<Map<String, dynamic>>> _directIndiaNominatimFallback(String query) async {
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'format': 'json',
      'addressdetails': '1',
      'countrycodes': 'in',
      'limit': '8',
      'q': query,
    });
    final res = await http.get(
      uri,
      headers: const {
        'User-Agent': 'GSHealthApp/1.0 (in.gshealth.app)',
        'Accept': 'application/json',
        'Accept-Language': 'en-IN,en;q=0.9',
      },
    ).timeout(const Duration(seconds: 12));
    if (res.statusCode == 200) {
      final decoded = jsonDecode(res.body);
      if (decoded is List) {
        return decoded.whereType<Map>().map((e) {
          final m = Map<String, dynamic>.from(e);
          final rawPid = (m['place_id'] ?? m['placeId'] ?? '').toString().trim();
          if (rawPid.isNotEmpty && !rawPid.startsWith('osm:')) {
            m['placeId'] = 'osm:$rawPid';
            m['place_id'] = 'osm:$rawPid';
          }
          m['source'] = 'nominatim_direct';
          return m;
        }).toList();
      }
    }
    return const [];
  }

  Future<void> _searchPlace() async {
    _debounceTimer?.cancel();
    final query = _searchController.text.trim();
    if (query.isEmpty) {
      setState(() {
        _searchResults = const [];
        _searchStatus = null;
      });
      return;
    }

    final reqSeq = ++_searchRequestSeq;
    setState(() {
      _isSearching = true;
      _searchStatus = null;
    });

    try {
      List<Map<String, dynamic>> results = [];
      final override = MapLocationPickerDialog.debugSearchOverride;
      if (override != null) {
        results = await override(query);
      } else {
        try {
          results = await ApiService().searchIndiaLocations(
            query: query,
            sessionToken: _sessionToken,
          );
          if (results.isEmpty) {
            results = await _directIndiaNominatimFallback(query);
          }
        } catch (_) {
          // Graceful India-restricted fallback if backend proxy is temporarily offline
          results = await _directIndiaNominatimFallback(query);
        }
      }

      if (!mounted || reqSeq != _searchRequestSeq) return;
      // Never automatically select the first search result — always let the user pick explicitly.
      setState(() {
        _isSearching = false;
        _searchResults = results;
        _searchStatus = results.isEmpty
            ? 'No matching places found in India. You can tap the map to drop a pin or enter the address manually below.'
            : null;
      });
    } catch (_) {
      if (!mounted || reqSeq != _searchRequestSeq) return;
      setState(() {
        _isSearching = false;
        _searchResults = const [];
        _searchStatus =
            'Location search unavailable right now. Tap the map to place your pin or enter your address manually.';
      });
    }
  }

  Future<void> _applySearchResult(Map<String, dynamic> item) async {
    Map<String, dynamic> resolved = Map<String, dynamic>.from(item);

    final rawPlaceId = (resolved['placeId'] ?? resolved['place_id'] ?? '').toString().trim();
    double? lat = double.tryParse((resolved['latitude'] ?? resolved['lat'] ?? '').toString());
    double? lng = double.tryParse((resolved['longitude'] ?? resolved['lon'] ?? resolved['lng'] ?? '').toString());

    // Fetch Google Place Details when an autocomplete prediction does not yet carry coordinates/details
    if ((!ClinicDirectionsHelper.hasValidCoordinates(lat, lng) ||
            resolved['source'] == 'google_places') &&
        rawPlaceId.isNotEmpty) {
      setState(() {
        _isResolvingDetails = true;
        _searchStatus = null;
      });
      try {
        final detailsOverride = MapLocationPickerDialog.debugPlaceDetailsOverride;
        final details = detailsOverride != null
            ? await detailsOverride(rawPlaceId)
            : await ApiService().getIndiaPlaceDetails(
                placeId: rawPlaceId,
                sessionToken: _sessionToken,
              );
        if (!mounted) return;
        if (details != null) {
          resolved = {
            ...resolved,
            ...details,
          };
          lat = double.tryParse((resolved['latitude'] ?? resolved['lat'] ?? '').toString());
          lng = double.tryParse((resolved['longitude'] ?? resolved['lon'] ?? resolved['lng'] ?? '').toString());
        }
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _isResolvingDetails = false;
          _searchStatus = 'Could not load place details. Please try another result or tap the map.';
        });
        return;
      } finally {
        if (mounted) {
          setState(() => _isResolvingDetails = false);
        }
      }
      // Rotate Google Places session token after completing a Place Details request
      _sessionToken = _generateSessionToken();
    }

    if (!ClinicDirectionsHelper.hasValidCoordinates(lat, lng)) {
      if (mounted) {
        setState(() {
          _searchStatus = 'Selected place did not include valid coordinates. Tap the map to place your pin.';
        });
      }
      return;
    }

    final displayName = (resolved['formattedAddress'] ??
            resolved['display_name'] ??
            resolved['description'] ??
            resolved['name'] ??
            'Selected Clinic Location')
        .toString()
        .trim();
    final primaryName = (resolved['name'] ?? resolved['mainText'] ?? displayName.split(',').first)
        .toString()
        .trim();

    final addr = resolved['address'] is Map
        ? Map<String, dynamic>.from(resolved['address'] as Map)
        : const <String, dynamic>{};

    final foundCity = (resolved['city'] ??
            addr['city'] ??
            addr['town'] ??
            addr['village'] ??
            addr['municipality'] ??
            addr['hamlet'] ??
            addr['suburb'] ??
            addr['county'] ??
            '')
        .toString()
        .trim();
    final rawDistrict = (resolved['district'] ??
            addr['state_district'] ??
            addr['district'] ??
            addr['county'] ??
            foundCity)
        .toString()
        .trim();
    final foundDistrict = rawDistrict.replaceAll(RegExp(r'\s+district$', caseSensitive: false), '').trim();
    final foundState = (resolved['state'] ?? addr['state'] ?? addr['region'] ?? '').toString().trim();
    final foundPin = (resolved['pincode'] ?? addr['postcode'] ?? '')
        .toString()
        .replaceAll(RegExp(r'[^0-9]'), '');
    final foundCountry = (resolved['country'] ?? addr['country'] ?? 'India').toString().trim();
    final rawResolvedPlaceId = (resolved['placeId'] ?? resolved['place_id'] ?? rawPlaceId).toString().trim();
    final resolvedPlaceId = RegExp(r'^\d+$').hasMatch(rawResolvedPlaceId)
        ? 'osm:$rawResolvedPlaceId'
        : rawResolvedPlaceId;

    _setPin(
      LatLng(lat!, lng!),
      zoom: OsmMapConfig.selectedPinZoom,
      label: primaryName.isNotEmpty ? primaryName : 'Selected Clinic Location',
    );
    setState(() {
      _searchResults = const [];
      _searchStatus = null;
      _selectedPlaceId = resolvedPlaceId;
      if (displayName.isNotEmpty) {
        _customAddressController.text = displayName;
      }
      if (foundCity.isNotEmpty) {
        _customCityController.text = foundCity;
      }
      if (foundDistrict.isNotEmpty) {
        _customDistrictController.text = foundDistrict;
      } else if (foundCity.isNotEmpty) {
        _customDistrictController.text = foundCity;
      }
      if (foundState.isNotEmpty) {
        _customStateController.text = foundState;
      }
      if (foundPin.length == 6) {
        _customPincodeController.text = foundPin;
      }
      _customCountryController.text = foundCountry.isNotEmpty ? foundCountry : 'India';
    });
  }

  void _openInGoogleMaps() {
    ClinicDirectionsHelper.launchGoogleMaps(
      context: context,
      latitude: _selectedPoint?.latitude,
      longitude: _selectedPoint?.longitude,
      placeId: _selectedPlaceId,
      clinicName: _selectedName,
      clinicAddress: _customAddressController.text.trim(),
      city: _customCityController.text.trim(),
      district: _customDistrictController.text.trim(),
      state: _customStateController.text.trim(),
      pincode: _customPincodeController.text.trim(),
    );
  }

  void _confirmSelection() {
    final point = _selectedPoint;
    if (point == null || !ClinicDirectionsHelper.hasValidCoordinates(point.latitude, point.longitude)) {
      setState(() {
        _selectionError = 'Please select a search result or tap on the map to place your clinic marker before confirming.';
      });
      return;
    }

    final countryValue = _customCountryController.text.trim().isNotEmpty
        ? _customCountryController.text.trim()
        : 'India';

    final result = MapLocationSelectionResult(
      address: _customAddressController.text.trim(),
      city: _customCityController.text.trim(),
      district: _customDistrictController.text.trim(),
      state: _customStateController.text.trim(),
      pincode: _customPincodeController.text.trim(),
      country: countryValue,
      latitude: double.parse(point.latitude.toStringAsFixed(6)),
      longitude: double.parse(point.longitude.toStringAsFixed(6)),
      placeId: _selectedPlaceId.trim(),
      locationName: _selectedName,
    );

    widget.onSelectionConfirmed?.call(result);
    widget.onLocationSelected?.call(
      result.address,
      result.city,
      result.pincode,
      result.latitude,
      result.longitude,
      result.locationName,
    );
    Navigator.of(context).pop(result);
  }

  String _predictionPrimaryLabel(Map<String, dynamic> item) {
    final main = (item['mainText'] ?? item['name'] ?? '').toString().trim();
    if (main.isNotEmpty) return main;
    final desc = (item['description'] ?? item['display_name'] ?? 'Place').toString().trim();
    return desc.split(',').first.trim();
  }

  String _predictionSecondaryLabel(Map<String, dynamic> item) {
    final sec = (item['secondaryText'] ?? '').toString().trim();
    if (sec.isNotEmpty) return sec;
    final full = (item['description'] ?? item['display_name'] ?? '').toString().trim();
    final parts = full.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (parts.length > 1) return parts.skip(1).join(', ');
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;

    return Dialog(
      key: const Key('osm_location_picker_dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: Container(
        constraints: BoxConstraints(
          maxWidth: 640,
          maxHeight: screenHeight * 0.92,
        ),
        padding: EdgeInsets.all(screenWidth < 380 ? 12 : 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.gsNavy.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.map_rounded, color: AppTheme.gsNavy, size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.isDentist ? 'Select Clinic Location (India)' : 'Select Clinic Location (India)',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          color: AppTheme.textDark,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const Text(
                        'Search any place across India or tap/drag marker to fine-tune',
                        style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const Key('osm_picker_close_btn'),
                  icon: const Icon(Icons.close_rounded, color: AppTheme.textMuted, size: 20),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // India-Wide Places Autocomplete Search Bar
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('osm_picker_search_field'),
                    controller: _searchController,
                    textInputAction: TextInputAction.search,
                    onChanged: _onSearchQueryChanged,
                    onSubmitted: (_) => _searchPlace(),
                    style: const TextStyle(fontSize: 13, color: Color(0xFF0F172A)),
                    decoration: InputDecoration(
                      hintText: 'Search clinic, area, city, district, state or pincode (India)...',
                      hintStyle: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                      prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppTheme.gsNavy),
                      prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded, size: 16, color: AppTheme.textMuted),
                              onPressed: () {
                                _searchController.clear();
                                _onSearchQueryChanged('');
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: const Color(0xFFF8FAFC),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  key: const Key('osm_picker_search_btn'),
                  onPressed: (_isSearching || _isResolvingDetails) ? null : _searchPlace,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.gsNavy,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: (_isSearching || _isResolvingDetails)
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Text('Find', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            if (_searchStatus != null) ...[
              const SizedBox(height: 6),
              Text(
                _searchStatus!,
                key: const Key('osm_picker_search_status'),
                style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
              ),
            ],
            if (_searchResults.isNotEmpty) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 132),
                child: Material(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _searchResults.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (ctx, i) {
                        final item = _searchResults[i];
                        final primary = _predictionPrimaryLabel(item);
                        final secondary = _predictionSecondaryLabel(item);
                        return ListTile(
                          key: Key('osm_search_result_$i'),
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          leading: const Icon(Icons.location_on_outlined, size: 17, color: AppTheme.gsRed),
                          title: Text(
                            primary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          subtitle: secondary.isNotEmpty
                              ? Text(
                                  secondary,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                )
                              : null,
                          onTap: () => _applySearchResult(item),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
            if (_hasMapTileError) ...[
              const SizedBox(height: 8),
              Container(
                key: const Key('osm_map_error_banner'),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.wifi_off_rounded, size: 16, color: Color(0xFFB45309)),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Map tiles could not load. Check your connection — manual address entry remains available.',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF92400E)),
                      ),
                    ),
                    TextButton(
                      key: const Key('osm_map_retry_btn'),
                      onPressed: () {
                        setState(() {
                          _hasMapTileError = false;
                          _tileReloadKey++;
                        });
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.gsNavy,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        minimumSize: const Size(0, 26),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('Retry', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),

            // Interactive India-Wide Map Canvas
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Stack(
                  key: _mapContainerKey,
                  children: [
                    FlutterMap(
                      key: const Key('osm_flutter_map'),
                      mapController: _mapController,
                      options: MapOptions(
                        initialCenter: _viewportCenter,
                        initialZoom: _currentZoom,
                        minZoom: 3,
                        maxZoom: 18,
                        interactionOptions: InteractionOptions(
                          flags: _isDraggingMarker
                              ? InteractiveFlag.none
                              : (InteractiveFlag.drag |
                                  InteractiveFlag.pinchZoom |
                                  InteractiveFlag.scrollWheelZoom),
                        ),
                        onTap: (_, latLng) {
                          _setPin(
                            latLng,
                            zoom: _currentZoom < 12 ? 14 : _currentZoom,
                            label: 'Selected Clinic Pin',
                          );
                          unawaited(_maybeReverseGeocode(latLng));
                        },
                        onPositionChanged: (camera, hasGesture) {
                          if (hasGesture) {
                            _viewportCenter = camera.center;
                            _currentZoom = camera.zoom;
                          }
                        },
                      ),
                      children: [
                        TileLayer(
                          key: ValueKey('osm_tile_layer_$_tileReloadKey'),
                          urlTemplate: OsmMapConfig.tileUrlTemplate,
                          userAgentPackageName: OsmMapConfig.userAgentPackageName,
                          tileProvider: OsmMapConfig.resolveTileProvider(),
                          errorTileCallback: (_, __, ___) {
                            if (mounted && !_hasMapTileError) {
                              setState(() => _hasMapTileError = true);
                            }
                          },
                        ),
                        if (_selectedPoint != null)
                          MarkerLayer(
                            markers: [
                              Marker(
                                key: const Key('osm_selected_marker'),
                                point: _selectedPoint!,
                                width: 56,
                                height: 56,
                                alignment: Alignment.topCenter,
                                child: Listener(
                                  key: const Key('osm_draggable_marker'),
                                  behavior: HitTestBehavior.opaque,
                                  onPointerDown: (_) {
                                    if (!_isDraggingMarker) {
                                      setState(() => _isDraggingMarker = true);
                                    }
                                  },
                                  onPointerMove: (event) => _handleMarkerPointerMove(event.position),
                                  onPointerUp: (_) {
                                    if (_isDraggingMarker) {
                                      setState(() => _isDraggingMarker = false);
                                      if (_selectedPoint != null) {
                                        unawaited(_maybeReverseGeocode(_selectedPoint!));
                                      }
                                    }
                                  },
                                  onPointerCancel: (_) {
                                    if (_isDraggingMarker) {
                                      setState(() => _isDraggingMarker = false);
                                    }
                                  },
                                  child: const Tooltip(
                                    message: 'Drag marker to adjust clinic location',
                                    child: Icon(
                                      Icons.location_pin,
                                      color: AppTheme.gsRed,
                                      size: 46,
                                      shadows: [
                                        Shadow(color: Colors.black38, blurRadius: 8, offset: Offset(0, 3)),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),

                    // Live Coordinates Pill
                    Positioned(
                      left: 10,
                      top: 10,
                      right: 54,
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: Container(
                          key: const Key('osm_live_coords_pill'),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.94),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFCBD5E1)),
                          ),
                          child: Text(
                            _selectedPoint != null
                                ? 'Lat: ${_selectedPoint!.latitude.toStringAsFixed(5)}, Lng: ${_selectedPoint!.longitude.toStringAsFixed(5)}'
                                : 'Search anywhere in India or tap map to place clinic marker',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: _selectedPoint != null ? const Color(0xFF0F172A) : AppTheme.gsNavy,
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Zoom Controls
                    Positioned(
                      right: 10,
                      top: 10,
                      child: Column(
                        children: [
                          _buildMapControlButton(
                            key: const Key('osm_zoom_in_btn'),
                            icon: Icons.add_rounded,
                            onTap: () => _zoomBy(1.0),
                          ),
                          const SizedBox(height: 6),
                          _buildMapControlButton(
                            key: const Key('osm_zoom_out_btn'),
                            icon: Icons.remove_rounded,
                            onTap: () => _zoomBy(-1.0),
                          ),
                        ],
                      ),
                    ),

                    // Open in Google Maps button overlaid bottom-left when pin/address exists
                    Positioned(
                      left: 8,
                      bottom: 8,
                      child: Material(
                        color: Colors.white.withValues(alpha: 0.95),
                        borderRadius: BorderRadius.circular(8),
                        elevation: 1,
                        child: InkWell(
                          key: const Key('osm_picker_open_google_maps_btn'),
                          borderRadius: BorderRadius.circular(8),
                          onTap: _openInGoogleMaps,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFF93C5FD)),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.open_in_new_rounded, size: 13, color: Color(0xFF1D4ED8)),
                                SizedBox(width: 4),
                                Text(
                                  'Open in Google Maps',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF1D4ED8),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Mandatory OpenStreetMap Attribution
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: InkWell(
                        key: const Key('osm_attribution_link'),
                        onTap: () async {
                          final uri = Uri.parse('https://www.openstreetmap.org/copyright');
                          try {
                            await launchUrl(uri, mode: LaunchMode.externalApplication);
                          } catch (_) {}
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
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
                    ),
                  ],
                ),
              ),
            ),

            if (_selectionError != null) ...[
              const SizedBox(height: 6),
              Text(
                _selectionError!,
                key: const Key('osm_picker_selection_error'),
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.gsRed,
                ),
              ),
            ],
            const SizedBox(height: 8),

            // Structured Manual Address Fields (Always Editable)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 162),
              child: SingleChildScrollView(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        key: const Key('osm_picker_address_field'),
                        controller: _customAddressController,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                        decoration: const InputDecoration(
                          labelText: 'Complete Address',
                          labelStyle: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 7),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const Key('osm_picker_city_field'),
                              controller: _customCityController,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                              decoration: const InputDecoration(
                                labelText: 'City',
                                labelStyle: TextStyle(fontSize: 11),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: TextField(
                              key: const Key('osm_picker_district_field'),
                              controller: _customDistrictController,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                              decoration: const InputDecoration(
                                labelText: 'District',
                                labelStyle: TextStyle(fontSize: 11),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 7),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: TextField(
                              key: const Key('osm_picker_state_field'),
                              controller: _customStateController,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                              decoration: const InputDecoration(
                                labelText: 'State',
                                labelStyle: TextStyle(fontSize: 11),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          SizedBox(
                            width: 86,
                            child: TextField(
                              key: const Key('osm_picker_pincode_field'),
                              controller: _customPincodeController,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(6),
                              ],
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                              decoration: const InputDecoration(
                                labelText: 'Pincode',
                                labelStyle: TextStyle(fontSize: 11),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            flex: 1,
                            child: TextField(
                              key: const Key('osm_picker_country_field'),
                              controller: _customCountryController,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                              decoration: const InputDecoration(
                                labelText: 'Country',
                                labelStyle: TextStyle(fontSize: 11),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Modal Actions
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const Key('osm_picker_cancel_btn'),
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    key: const Key('osm_picker_confirm_btn'),
                    onPressed: _confirmSelection,
                    icon: const Icon(Icons.check_circle_rounded, size: 16),
                    label: const Text(
                      'Confirm Location',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.gsNavy,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMapControlButton({
    required Key key,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.white,
      shape: const CircleBorder(),
      elevation: 2,
      child: InkWell(
        key: key,
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(icon, size: 18, color: const Color(0xFF0F172A)),
        ),
      ),
    );
  }
}
