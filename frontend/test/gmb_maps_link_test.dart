import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dentaguru/core/utils/clinic_directions_helper.dart';
import 'package:dentaguru/core/widgets/map_location_picker_dialog.dart';

void main() {
  tearDown(() {
    ClinicDirectionsHelper.debugLaunchUriOverride = null;
  });

  group('GMB / Google Maps link helpers', () {
    test('normalizes valid Google Maps and GMB links and rejects non-Google URLs', () {
      expect(
        ClinicDirectionsHelper.isGoogleMapsUrl(
          'https://www.google.com/maps/dir//The+Patterns+Company,+Madhapur,+Hyderabad',
        ),
        isTrue,
      );
      expect(
        ClinicDirectionsHelper.isGoogleMapsUrl('https://maps.app.goo.gl/abc123XYZ'),
        isTrue,
      );
      expect(
        ClinicDirectionsHelper.isGoogleMapsUrl('maps.app.goo.gl/abc123XYZ'),
        isTrue,
      );
      expect(
        ClinicDirectionsHelper.normalizeGoogleMapsUrl('http://goo.gl/maps/test123'),
        'https://goo.gl/maps/test123',
      );
      expect(
        ClinicDirectionsHelper.isGoogleMapsUrl('https://g.page/r/example/review'),
        isTrue,
      );
      expect(
        ClinicDirectionsHelper.isGoogleMapsUrl('https://evil.example.com/maps/dir//fake'),
        isFalse,
      );
      expect(
        ClinicDirectionsHelper.isGoogleMapsUrl('javascript:alert(1)'),
        isFalse,
      );
      expect(
        ClinicDirectionsHelper.isGoogleMapsUrl('https://www.google.com/search?q=clinic'),
        isFalse,
      );
    });

    test('extracts coordinates from Google Maps URLs when present', () {
      final atCoords = ClinicDirectionsHelper.extractCoordinatesFromGoogleMapsUrl(
        'https://www.google.com/maps/place/Test/@17.448293,78.391485,17z',
      );
      expect(atCoords, isNotNull);
      expect(atCoords!.latitude, closeTo(17.448293, 0.0001));
      expect(atCoords.longitude, closeTo(78.391485, 0.0001));

      final pinCoords = ClinicDirectionsHelper.extractCoordinatesFromGoogleMapsUrl(
        'https://www.google.com/maps/place/Test/data=!3d17.5364!4d78.4845',
      );
      expect(pinCoords, isNotNull);
      expect(pinCoords!.latitude, closeTo(17.5364, 0.0001));
      expect(pinCoords.longitude, closeTo(78.4845, 0.0001));

      final dirWithoutCoords = ClinicDirectionsHelper.extractCoordinatesFromGoogleMapsUrl(
        'https://www.google.com/maps/dir//The+Patterns+Company,+Madhapur',
      );
      expect(dirWithoutCoords, isNull);
    });

    test('prioritizes saved GMB link over stale ocean coordinates', () {
      const gmbLink = 'https://www.google.com/maps/dir//Kompally,+Hyderabad,+Telangana+500100';
      final dirUri = ClinicDirectionsHelper.buildDirectionsUri(
        latitude: 15.81629,
        longitude: 84.20008,
        mapsUrl: gmbLink,
        clinicName: 'Devis Clinic',
      );
      expect(dirUri.toString(), gmbLink);

      final placeUri = ClinicDirectionsHelper.buildGoogleMapsPlaceUri(
        latitude: 15.81629,
        longitude: 84.20008,
        placeId: gmbLink,
        clinicName: 'Devis Clinic',
      );
      expect(placeUri.toString(), gmbLink);
    });
  });

  group('MapLocationPickerDialog GMB link workflow', () {
    testWidgets('validates and saves pasted GMB directions link without coordinates', (tester) async {
      MapLocationSelectionResult? confirmed;
      Uri? launchedUri;
      ClinicDirectionsHelper.debugLaunchUriOverride = (uri) async {
        launchedUri = uri;
        return true;
      };

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  confirmed = await MapLocationPickerDialog.show(
                    context: context,
                    initialAddress: 'Kompally',
                    initialCity: 'Hyd',
                    initialState: 'Telangana',
                    initialPincode: '500100',
                    initialLat: 15.81629,
                    initialLng: 84.20008,
                  );
                },
                child: const Text('Open Picker'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Picker'));
      await tester.pumpAndSettle();

      // Rejects invalid URL
      await tester.enterText(find.byKey(const Key('gmb_maps_link_field')), 'https://not-google.com/abc');
      await tester.tap(find.byKey(const Key('osm_picker_confirm_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('osm_picker_selection_error')), findsOneWidget);
      expect(confirmed, isNull);

      // Accepts GMB directions URL even without embedded coordinates
      const validDirUrl = 'https://www.google.com/maps/dir//Devis+Clinic+Kompally+Hyderabad+500100';
      await tester.enterText(find.byKey(const Key('gmb_maps_link_field')), validDirUrl);
      await tester.pumpAndSettle();

      // Test in Google Maps button launches the pasted URL directly
      await tester.tap(find.byKey(const Key('osm_picker_open_google_maps_btn')));
      await tester.pumpAndSettle();
      expect(launchedUri.toString(), validDirUrl);

      // Save Location Link returns normalized URL and clears stale ocean coords
      await tester.tap(find.byKey(const Key('osm_picker_confirm_btn')));
      await tester.pumpAndSettle();
      expect(confirmed, isNotNull);
      expect(confirmed!.mapsUrl, validDirUrl);
      expect(confirmed!.placeId, validDirUrl);
      expect(confirmed!.latitude, isNull);
      expect(confirmed!.longitude, isNull);
      expect(confirmed!.address, 'Kompally');
      expect(confirmed!.pincode, '500100');
    });

    testWidgets('OsmLocationPreviewCard shows GMB link card instead of OSM tiles when mapsUrl is set', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: OsmLocationPreviewCard(
              latitude: 15.81629,
              longitude: 84.20008,
              mapsUrl: 'https://maps.app.goo.gl/testclinic',
              title: 'Devis Clinic',
              subtitle: 'Kompally, Hyderabad',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('gmb_location_preview_card')), findsOneWidget);
      expect(find.text('Google Maps directions link connected'), findsOneWidget);
      expect(find.text('https://maps.app.goo.gl/testclinic'), findsOneWidget);
    });
  });
}
