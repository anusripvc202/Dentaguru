import 'package:dentaguru/core/utils/clinic_directions_helper.dart';
import 'package:dentaguru/core/widgets/map_location_picker_dialog.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/gs_health_clinic_views.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _IndiaLocationFixture {
  final String query;
  final String placeId;
  final String name;
  final String address;
  final String city;
  final String district;
  final String state;
  final String pincode;
  final double lat;
  final double lng;

  const _IndiaLocationFixture({
    required this.query,
    required this.placeId,
    required this.name,
    required this.address,
    required this.city,
    required this.district,
    required this.state,
    required this.pincode,
    required this.lat,
    required this.lng,
  });
}

const List<_IndiaLocationFixture> _kAllIndiaFixtures = [
  _IndiaLocationFixture(
    query: 'Apollo Hospitals Jubilee Hills Hyderabad',
    placeId: 'ChIJ_hyd_apollo_01',
    name: 'Apollo Hospitals Jubilee Hills',
    address: 'Road No. 72, Jubilee Hills, Hyderabad, Telangana 500033, India',
    city: 'Hyderabad',
    district: 'Hyderabad',
    state: 'Telangana',
    pincode: '500033',
    lat: 17.415622,
    lng: 78.412661,
  ),
  _IndiaLocationFixture(
    query: 'Manipal Hospital Bangalore',
    placeId: 'ChIJ_blr_manipal_02',
    name: 'Manipal Hospital Old Airport Road',
    address: '98, HAL Old Airport Rd, Bengaluru, Karnataka 560017, India',
    city: 'Bengaluru',
    district: 'Bengaluru Urban',
    state: 'Karnataka',
    pincode: '560017',
    lat: 12.958548,
    lng: 77.648893,
  ),
  _IndiaLocationFixture(
    query: 'Lilavati Hospital Bandra Mumbai',
    placeId: 'ChIJ_bom_lilavati_03',
    name: 'Lilavati Hospital',
    address: 'A-791, Bandra West, Mumbai, Maharashtra 400050, India',
    city: 'Mumbai',
    district: 'Mumbai Suburban',
    state: 'Maharashtra',
    pincode: '400050',
    lat: 19.051001,
    lng: 72.829275,
  ),
  _IndiaLocationFixture(
    query: 'MIOT International Chennai',
    placeId: 'ChIJ_maa_miot_04',
    name: 'MIOT International Hospital',
    address: '4/112, Mount Poonamallee Rd, Manapakkam, Chennai, Tamil Nadu 600089, India',
    city: 'Chennai',
    district: 'Chennai',
    state: 'Tamil Nadu',
    pincode: '600089',
    lat: 13.021244,
    lng: 80.185662,
  ),
  _IndiaLocationFixture(
    query: 'AIIMS New Delhi 110029',
    placeId: 'ChIJ_del_aiims_05',
    name: 'AIIMS New Delhi',
    address: 'Sri Aurobindo Marg, Ansari Nagar, New Delhi, Delhi 110029, India',
    city: 'New Delhi',
    district: 'New Delhi',
    state: 'Delhi',
    pincode: '110029',
    lat: 28.567177,
    lng: 77.210045,
  ),
  _IndiaLocationFixture(
    query: 'Ramesh Hospitals Vijayawada',
    placeId: 'ChIJ_vja_ramesh_06',
    name: 'Ramesh Hospitals',
    address: 'Benz Circle, Vijayawada, Andhra Pradesh 520008, India',
    city: 'Vijayawada',
    district: 'NTR',
    state: 'Andhra Pradesh',
    pincode: '520008',
    lat: 16.501571,
    lng: 80.654012,
  ),
  _IndiaLocationFixture(
    query: 'CARE Hospitals Visakhapatnam',
    placeId: 'ChIJ_vtz_care_07',
    name: 'CARE Hospitals Visakhapatnam',
    address: 'Waltair Main Rd, Ram Nagar, Visakhapatnam, Andhra Pradesh 530002, India',
    city: 'Visakhapatnam',
    district: 'Visakhapatnam',
    state: 'Andhra Pradesh',
    pincode: '530002',
    lat: 17.718619,
    lng: 83.310821,
  ),
  _IndiaLocationFixture(
    query: 'Araku Valley 531149',
    placeId: 'ChIJ_town_araku_08',
    name: 'Araku Valley Community Health Centre',
    address: 'Main Road, Araku Valley, Alluri Sitharama Raju, Andhra Pradesh 531149, India',
    city: 'Araku Valley',
    district: 'Alluri Sitharama Raju',
    state: 'Andhra Pradesh',
    pincode: '531149',
    lat: 18.327348,
    lng: 82.877522,
  ),
];

void main() {
  setUp(() {
    OsmMapConfig.debugTileProviderOverride = OfflinePlaceholderTileProvider();
    OsmMapConfig.debugSimulateNetworkError = false;
    ClinicDirectionsHelper.debugLaunchUriOverride = null;
    MapLocationPickerDialog.debugSearchOverride = null;
    MapLocationPickerDialog.debugPlaceDetailsOverride = null;
    MapLocationPickerDialog.debugReverseGeocodeOverride = null;
  });

  tearDown(() {
    OsmMapConfig.debugTileProviderOverride = null;
    OsmMapConfig.debugSimulateNetworkError = false;
    ClinicDirectionsHelper.debugLaunchUriOverride = null;
    MapLocationPickerDialog.debugSearchOverride = null;
    MapLocationPickerDialog.debugPlaceDetailsOverride = null;
    MapLocationPickerDialog.debugReverseGeocodeOverride = null;
  });

  testWidgets(
    'India-wide picker supports all 8 Indian locations via Google Places Autocomplete + Details without auto-selecting first result',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      MapLocationPickerDialog.debugSearchOverride = (query) async {
        final match = _kAllIndiaFixtures.firstWhere((f) => f.query == query);
        return [
          {
            'placeId': match.placeId,
            'mainText': match.name,
            'secondaryText': '${match.city}, ${match.district}, ${match.state} ${match.pincode}, India',
            'description': match.address,
            'source': 'google_places',
          },
        ];
      };

      MapLocationPickerDialog.debugPlaceDetailsOverride = (placeId) async {
        final match = _kAllIndiaFixtures.firstWhere((f) => f.placeId == placeId);
        return {
          'placeId': match.placeId,
          'name': match.name,
          'formattedAddress': match.address,
          'city': match.city,
          'district': match.district,
          'state': match.state,
          'pincode': match.pincode,
          'country': 'India',
          'latitude': match.lat,
          'longitude': match.lng,
          'source': 'google_places',
        };
      };

      for (final fx in _kAllIndiaFixtures) {
        MapLocationSelectionResult? confirmed;
        Uri? launchedGoogleMapsUri;
        ClinicDirectionsHelper.debugLaunchUriOverride = (uri) async {
          launchedGoogleMapsUri = uri;
          return true;
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  key: const Key('open_picker'),
                  onPressed: () async {
                    confirmed = await MapLocationPickerDialog.show(
                      context: ctx,
                      initialAddress: '',
                      initialCity: '',
                      initialPincode: '',
                      isDentist: false,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_picker')));
        await tester.pumpAndSettle();

        // Neutral India view: NO hardcoded Hyderabad pin pre-selected
        expect(find.byKey(const Key('osm_selected_marker')), findsNothing);
        expect(find.text('Confirm Location'), findsOneWidget);

        // Search for this Indian location
        await tester.enterText(find.byKey(const Key('osm_picker_search_field')), fx.query);
        await tester.tap(find.byKey(const Key('osm_picker_search_btn')));
        await tester.pumpAndSettle();

        // Must NOT auto-select the first search result!
        expect(find.byKey(const Key('osm_search_result_0')), findsOneWidget);
        expect(find.byKey(const Key('osm_selected_marker')), findsNothing);

        // User explicitly clicks the search result -> triggers Place Details & pins map
        await tester.tap(find.byKey(const Key('osm_search_result_0')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('osm_selected_marker')), findsOneWidget);
        expect(
          find.textContaining('Lat: ${fx.lat.toStringAsFixed(5)}, Lng: ${fx.lng.toStringAsFixed(5)}'),
          findsOneWidget,
        );

        // Verify Open in Google Maps launches official Google Maps URL with Place ID
        await tester.tap(find.byKey(const Key('osm_picker_open_google_maps_btn')));
        await tester.pumpAndSettle();
        expect(launchedGoogleMapsUri, isNotNull);
        expect(launchedGoogleMapsUri!.host, equals('www.google.com'));
        expect(launchedGoogleMapsUri!.queryParameters['query_place_id'], equals(fx.placeId));

        // Confirm Location saves complete structured Indian address + coordinates + Place ID
        await tester.tap(find.byKey(const Key('osm_picker_confirm_btn')));
        await tester.pumpAndSettle();

        expect(confirmed, isNotNull);
        expect(confirmed!.address, equals(fx.address));
        expect(confirmed!.city, equals(fx.city));
        expect(confirmed!.district, equals(fx.district));
        expect(confirmed!.state, equals(fx.state));
        expect(confirmed!.pincode, equals(fx.pincode));
        expect(confirmed!.country, equals('India'));
        expect(confirmed!.placeId, equals(fx.placeId));
        expect(confirmed!.latitude, closeTo(fx.lat, 0.00001));
        expect(confirmed!.longitude, closeTo(fx.lng, 0.00001));
      }
    },
  );

  testWidgets(
    'Edit Clinic Details preserves existing location when picker is cancelled and saves full updated India location when confirmed',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      MapLocationPickerDialog.debugSearchOverride = (query) async => [
            {
              'placeId': 'ChIJ_vtz_care_07',
              'mainText': 'CARE Hospitals Visakhapatnam',
              'secondaryText': 'Visakhapatnam, Andhra Pradesh 530002, India',
              'description': 'Waltair Main Rd, Visakhapatnam, Andhra Pradesh 530002, India',
              'city': 'Visakhapatnam',
              'district': 'Visakhapatnam',
              'state': 'Andhra Pradesh',
              'pincode': '530002',
              'country': 'India',
              'latitude': 17.718619,
              'longitude': 83.310821,
              'source': 'nominatim_india',
            },
          ];

      Map<String, dynamic>? savedPayload;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                key: const Key('open_edit_clinic'),
                onPressed: () => showEditClinicDetailsSheet(
                  context: ctx,
                  clinicId: 'clinic-vizag-01',
                  initialName: 'Coastal Care Clinic',
                  initialLocation: 'Existing MG Road, Vijayawada',
                  initialCity: 'Vijayawada',
                  initialDistrict: 'NTR',
                  initialState: 'Andhra Pradesh',
                  initialPincode: '520010',
                  initialCountry: 'India',
                  initialLatitude: 16.506174,
                  initialLongitude: 80.648015,
                  initialPlaceId: 'ChIJ_existing_vja',
                  initialCoverUrl: '',
                  onSave: ({
                    required name,
                    required location,
                    required coverUrl,
                    coverBytes,
                    removeCoverPhoto = false,
                    departmentIds = const [],
                    departmentNames = const [],
                  }) async {},
                  onSaveWithLocation: ({
                    required name,
                    required location,
                    required city,
                    required district,
                    required state,
                    required pincode,
                    required country,
                    latitude,
                    longitude,
                    required placeId,
                    required coverUrl,
                    coverBytes,
                    removeCoverPhoto = false,
                    departmentIds = const [],
                    departmentNames = const [],
                  }) async {
                    savedPayload = {
                      'name': name,
                      'location': location,
                      'city': city,
                      'district': district,
                      'state': state,
                      'pincode': pincode,
                      'country': country,
                      'latitude': latitude,
                      'longitude': longitude,
                      'placeId': placeId,
                    };
                  },
                ),
                child: const Text('Edit'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open_edit_clinic')));
      await tester.pumpAndSettle();

      // 1. Open map picker and Cancel -> existing Vijayawada location MUST be preserved!
      await tester.tap(find.byKey(const Key('edit_clinic_open_map_picker_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('osm_picker_cancel_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Existing MG Road, Vijayawada'), findsOneWidget);
      expect(find.textContaining('16.50617, 80.64802'), findsOneWidget);

      // 2. Open map picker, search Visakhapatnam, select & Confirm Location -> updates fields!
      await tester.tap(find.byKey(const Key('edit_clinic_open_map_picker_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('osm_picker_search_field')), 'CARE Hospitals Visakhapatnam');
      await tester.tap(find.byKey(const Key('osm_picker_search_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('osm_search_result_0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('osm_picker_confirm_btn')));
      await tester.pumpAndSettle();

      // Save Edit Clinic Details sheet
      final saveBtn = find.byKey(const Key('save_clinic_details_button'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(savedPayload, isNotNull);
      expect(savedPayload!['name'], equals('Coastal Care Clinic'));
      expect(savedPayload!['location'], equals('Waltair Main Rd, Visakhapatnam, Andhra Pradesh 530002, India'));
      expect(savedPayload!['city'], equals('Visakhapatnam'));
      expect(savedPayload!['district'], equals('Visakhapatnam'));
      expect(savedPayload!['state'], equals('Andhra Pradesh'));
      expect(savedPayload!['pincode'], equals('530002'));
      expect(savedPayload!['country'], equals('India'));
      expect(savedPayload!['placeId'], equals('ChIJ_vtz_care_07'));
      expect(savedPayload!['latitude'], closeTo(17.718619, 0.00001));
      expect(savedPayload!['longitude'], closeTo(83.310821, 0.00001));
    },
  );

  testWidgets(
    'Manual address entry works when search returns no results and marker tap places adjustable pin',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      MapLocationPickerDialog.debugSearchOverride = (_) async => const [];
      MapLocationSelectionResult? confirmed;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                key: const Key('open_manual_picker'),
                onPressed: () async {
                  confirmed = await MapLocationPickerDialog.show(
                    context: ctx,
                    initialAddress: '',
                    initialCity: '',
                    initialPincode: '',
                    isDentist: false,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open_manual_picker')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('osm_picker_search_field')), 'Unlisted Rural Clinic XYZ');
      await tester.tap(find.byKey(const Key('osm_picker_search_btn')));
      await tester.pumpAndSettle();

      // Shows clear not-found message and allows manual address entry
      expect(find.byKey(const Key('osm_picker_search_status')), findsOneWidget);

      // Tap map to drop pin & enter manual address fields
      await tester.tap(find.byKey(const Key('osm_flutter_map')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('osm_selected_marker')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('osm_picker_address_field')),
        'Main Bazaar Road, Ward 4, Bhimavaram',
      );
      await tester.enterText(find.byKey(const Key('osm_picker_city_field')), 'Bhimavaram');
      await tester.enterText(find.byKey(const Key('osm_picker_district_field')), 'West Godavari');
      await tester.enterText(find.byKey(const Key('osm_picker_state_field')), 'Andhra Pradesh');
      await tester.enterText(find.byKey(const Key('osm_picker_pincode_field')), '534201');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('osm_picker_confirm_btn')));
      await tester.pumpAndSettle();

      expect(confirmed, isNotNull);
      expect(confirmed!.address, equals('Main Bazaar Road, Ward 4, Bhimavaram'));
      expect(confirmed!.city, equals('Bhimavaram'));
      expect(confirmed!.district, equals('West Godavari'));
      expect(confirmed!.state, equals('Andhra Pradesh'));
      expect(confirmed!.pincode, equals('534201'));
      expect(confirmed!.country, equals('India'));
      expect(ClinicDirectionsHelper.hasValidCoordinates(confirmed!.latitude, confirmed!.longitude), isTrue);
    },
  );
}
