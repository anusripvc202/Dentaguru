import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import '../utils/clinic_directions_helper.dart';

/// Structured clinic location returned when a user confirms a Google Maps / GMB link.
class MapLocationSelectionResult {
  final String address;
  final String city;
  final String district;
  final String state;
  final String pincode;
  final String country;
  final double? latitude;
  final double? longitude;
  final String placeId;
  final String mapsUrl;
  final String locationName;

  const MapLocationSelectionResult({
    required this.address,
    required this.city,
    this.district = '',
    required this.state,
    required this.pincode,
    this.country = 'India',
    this.latitude,
    this.longitude,
    this.placeId = '',
    this.mapsUrl = '',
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
  final String initialMapsUrl;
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

  /// Optional test hooks kept for backwards compatibility with existing widget tests.
  @visibleForTesting
  static Future<List<Map<String, dynamic>>> Function(String query)? debugSearchOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>?> Function(String placeId)? debugPlaceDetailsOverride;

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
    this.initialMapsUrl = '',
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
    String initialMapsUrl = '',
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
        initialMapsUrl: initialMapsUrl,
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
  final _mapsLinkController = TextEditingController();
  final _customAddressController = TextEditingController();
  final _customCityController = TextEditingController();
  final _customDistrictController = TextEditingController();
  final _customStateController = TextEditingController();
  final _customPincodeController = TextEditingController();
  final _customCountryController = TextEditingController();

  String? _linkError;
  double? _extractedLat;
  double? _extractedLng;

  @override
  void initState() {
    super.initState();
    final initialUrl = ClinicDirectionsHelper.extractSavedMapsUrl(
      mapsUrl: widget.initialMapsUrl,
      placeId: widget.initialPlaceId,
    );
    if (initialUrl != null) {
      _mapsLinkController.text = initialUrl;
      final coords = ClinicDirectionsHelper.extractCoordinatesFromGoogleMapsUrl(initialUrl);
      if (coords != null) {
        _extractedLat = coords.latitude;
        _extractedLng = coords.longitude;
      }
    }

    _customAddressController.text = widget.initialAddress;
    _customCityController.text = widget.initialCity;
    _customDistrictController.text = widget.initialDistrict;
    _customStateController.text = widget.initialState;
    _customPincodeController.text = widget.initialPincode;
    _customCountryController.text =
        widget.initialCountry.trim().isNotEmpty ? widget.initialCountry.trim() : 'India';
  }

  @override
  void dispose() {
    _mapsLinkController.dispose();
    _customAddressController.dispose();
    _customCityController.dispose();
    _customDistrictController.dispose();
    _customStateController.dispose();
    _customPincodeController.dispose();
    _customCountryController.dispose();
    super.dispose();
  }

  void _onLinkChanged(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _linkError = null;
        _extractedLat = null;
        _extractedLng = null;
      });
      return;
    }

    final normalized = ClinicDirectionsHelper.normalizeGoogleMapsUrl(trimmed);
    final coords = normalized != null
        ? ClinicDirectionsHelper.extractCoordinatesFromGoogleMapsUrl(normalized)
        : null;

    setState(() {
      _linkError = normalized == null
          ? 'Paste a valid Google Maps or GMB link (e.g. google.com/maps/dir/... or maps.app.goo.gl/...)'
          : null;
      _extractedLat = coords?.latitude;
      _extractedLng = coords?.longitude;
    });
  }

  Future<void> _pasteFromClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = (data?.text ?? '').trim();
      if (text.isEmpty || !mounted) return;
      _mapsLinkController.text = text;
      _mapsLinkController.selection = TextSelection.collapsed(offset: text.length);
      _onLinkChanged(text);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to read clipboard. Please paste the link manually.'),
          backgroundColor: AppTheme.gsNavy,
        ),
      );
    }
  }

  void _testOpenInGoogleMaps() {
    final raw = _mapsLinkController.text.trim();
    final normalized = ClinicDirectionsHelper.normalizeGoogleMapsUrl(raw);
    if (raw.isNotEmpty && normalized == null) {
      setState(() {
        _linkError =
            'Paste a valid Google Maps or GMB link (e.g. google.com/maps/dir/... or maps.app.goo.gl/...)';
      });
      return;
    }
    ClinicDirectionsHelper.launchGoogleMaps(
      context: context,
      mapsUrl: normalized,
      latitude: _extractedLat ?? widget.initialLat,
      longitude: _extractedLng ?? widget.initialLng,
      placeId: normalized ?? widget.initialPlaceId,
      clinicName: _customAddressController.text.trim(),
      clinicAddress: _customAddressController.text.trim(),
      city: _customCityController.text.trim(),
      district: _customDistrictController.text.trim(),
      state: _customStateController.text.trim(),
      pincode: _customPincodeController.text.trim(),
    );
  }

  void _confirmSelection() {
    final rawLink = _mapsLinkController.text.trim();
    if (rawLink.isEmpty) {
      setState(() {
        _linkError = 'Please paste your Google Maps / GMB directions link before saving.';
      });
      return;
    }

    final normalizedUrl = ClinicDirectionsHelper.normalizeGoogleMapsUrl(rawLink);
    if (normalizedUrl == null) {
      setState(() {
        _linkError =
            'Please enter a valid Google Maps or GMB link (google.com/maps/..., maps.app.goo.gl/..., goo.gl/maps/..., or g.page/...).';
      });
      return;
    }

    final coords = ClinicDirectionsHelper.extractCoordinatesFromGoogleMapsUrl(normalizedUrl);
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
      latitude: coords?.latitude,
      longitude: coords?.longitude,
      // Persist the GMB / Google Maps link in existing `place_id` storage too (zero DB migration).
      placeId: normalizedUrl,
      mapsUrl: normalizedUrl,
      locationName: _customAddressController.text.trim().isNotEmpty
          ? _customAddressController.text.trim()
          : 'Google Maps Directions',
    );

    widget.onSelectionConfirmed?.call(result);
    if (result.latitude != null && result.longitude != null) {
      widget.onLocationSelected?.call(
        result.address,
        result.city,
        result.pincode,
        result.latitude!,
        result.longitude!,
        result.locationName,
      );
    }
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
    final normalizedPreview = ClinicDirectionsHelper.normalizeGoogleMapsUrl(_mapsLinkController.text);

    return Dialog(
      key: const Key('osm_location_picker_dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: Container(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: screenHeight * 0.90,
        ),
        padding: EdgeInsets.all(screenWidth < 380 ? 14 : 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: AppTheme.gsNavy.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(Icons.directions_rounded, color: AppTheme.gsNavy, size: 22),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Clinic Location (Google Maps Link)',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15.5,
                          color: AppTheme.textDark,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      SizedBox(height: 1),
                      Text(
                        'Paste your GMB or Google Maps directions link',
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
            const SizedBox(height: 14),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [

              // GMB / Google Maps Directions Link Input
              const Text(
                'Google Maps / GMB Directions Link',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                key: const Key('gmb_maps_link_field'),
                controller: _mapsLinkController,
                keyboardType: TextInputType.url,
                autocorrect: false,
                minLines: 2,
                maxLines: 3,
                onChanged: _onLinkChanged,
                style: const TextStyle(fontSize: 12.5, color: Color(0xFF0F172A)),
                decoration: InputDecoration(
                  hintText: 'https://www.google.com/maps/dir//... or https://maps.app.goo.gl/...',
                  hintStyle: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                  prefixIcon: const Padding(
                    padding: EdgeInsets.only(bottom: 18),
                    child: Icon(Icons.link_rounded, size: 19, color: AppTheme.gsNavy),
                  ),
                  suffixIcon: _mapsLinkController.text.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear link',
                          icon: const Icon(Icons.clear_rounded, size: 17, color: AppTheme.textMuted),
                          onPressed: () {
                            _mapsLinkController.clear();
                            _onLinkChanged('');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: _linkError != null ? AppTheme.gsRed : const Color(0xFFCBD5E1),
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: _linkError != null ? AppTheme.gsRed : AppTheme.gsNavy,
                      width: 1.4,
                    ),
                  ),
                ),
              ),
              if (_linkError != null) ...[
                const SizedBox(height: 6),
                Text(
                  _linkError!,
                  key: const Key('osm_picker_selection_error'),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.gsRed,
                  ),
                ),
              ] else if (normalizedPreview != null) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(Icons.check_circle_rounded, size: 15, color: Color(0xFF16A34A)),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        _extractedLat != null && _extractedLng != null
                            ? 'Valid Google Maps link (coordinates detected: ${_extractedLat!.toStringAsFixed(5)}, ${_extractedLng!.toStringAsFixed(5)})'
                            : 'Valid Google Maps link ready to save',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF15803D),
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),

              // Quick Actions: Paste Link & Test Link
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('gmb_paste_link_btn'),
                    onPressed: _pasteFromClipboard,
                    icon: const Icon(Icons.content_paste_rounded, size: 15),
                    label: const Text('Paste Link', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.gsNavy,
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const Key('osm_picker_open_google_maps_btn'),
                    onPressed: _testOpenInGoogleMaps,
                    icon: const Icon(Icons.open_in_new_rounded, size: 15),
                    label: const Text(
                      'Test in Google Maps',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF1D4ED8),
                      side: const BorderSide(color: Color(0xFF93C5FD)),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Concise 3-step helper guide
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.info_outline_rounded, size: 16, color: Color(0xFF1D4ED8)),
                        SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'How to get your GMB / Google Maps link',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF1E3A8A),
                            ),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 6),
                    Text(
                      '1. Open your clinic on Google Business Profile or Google Maps.\n'
                      '2. Click Directions (or Share) and copy the link.\n'
                      '3. Paste the link above and click Test in Google Maps to verify.',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color: Color(0xFF1E40AF),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Structured Editable Address Fields
              Container(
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
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // Modal Actions (pinned so always reachable on small viewports)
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
                      'Save Location Link',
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
}
