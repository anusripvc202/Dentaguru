import 'package:dentaguru/core/models/sponsored_ad_model.dart';
import 'package:dentaguru/core/utils/edge_function_router.dart';
import 'package:dentaguru/features/patient/presentation/widgets/gs_health_patient_sponsored_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SponsoredAdModel & routing', () {
    test('validates safe external URLs and internal routes', () {
      expect(SponsoredAdModel.isSafeTargetUrl('https://gshealth.in/offer'), isTrue);
      expect(SponsoredAdModel.isSafeTargetUrl('http://example.com'), isTrue);
      expect(SponsoredAdModel.isSafeTargetUrl('/patient/find-doctors'), isTrue);
      expect(SponsoredAdModel.isSafeTargetUrl(''), isTrue);
      expect(SponsoredAdModel.isSafeTargetUrl('javascript:alert(1)'), isFalse);
      expect(SponsoredAdModel.isSafeTargetUrl('//evil.com/phish'), isFalse);
      expect(SponsoredAdModel.isSafeTargetUrl('not a url'), isFalse);
    });

    test('routes /ads and /admin/ads to admin Edge Function', () {
      expect(EdgeFunctionRouter.resolveFunctionName('/ads'), 'admin');
      expect(EdgeFunctionRouter.resolveFunctionName('/admin/ads'), 'admin');
      expect(EdgeFunctionRouter.resolveFunctionName('/admin/ads/123'), 'admin');
      expect(
        EdgeFunctionRouter.rewriteUriForEdgeFunctions(
          Uri.parse('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/ads?audience=patient'),
        ).toString(),
        'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/admin/ads?audience=patient',
      );
    });
  });

  group('GsHealthPatientSponsoredBanner managed ads', () {
    testWidgets('renders Admin-managed ad content and invokes custom link tap', (tester) async {
      GsHealthSponsoredAdItem? tapped;
      final managed = [
        const SponsoredAdModel(
          id: 'ad-1',
          title: 'HEALTH CAMP 2026',
          subtitle: 'FREE CHECKUP',
          description: 'Visit our partner clinic this Sunday.',
          badgeLabel: 'OFFER',
          targetUrl: 'https://gshealth.in/camp',
          targetAudience: 'patient',
          displayOrder: 1,
          isActive: true,
        ),
        const SponsoredAdModel(
          id: 'ad-hidden',
          title: 'HIDDEN AD',
          subtitle: 'SHOULD NOT SHOW',
          targetAudience: 'patient',
          displayOrder: 0,
          isActive: false,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GsHealthPatientSponsoredBanner(
              activeSpecialties: const [],
              availableDoctors: const [],
              managedAds: managed,
              onAdTap: (ad) => tapped = ad,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('HEALTH CAMP 2026'), findsOneWidget);
      expect(find.text('FREE CHECKUP'), findsOneWidget);
      expect(find.text('OFFER'), findsOneWidget);
      expect(find.text('HIDDEN AD'), findsNothing);

      await tester.tap(find.byKey(const Key('patient_sponsored_banner')));
      await tester.pumpAndSettle();
      expect(tapped, isNotNull);
      expect(tapped!.destination, GsSponsoredDestination.customLink);
      expect(tapped!.targetUrl, 'https://gshealth.in/camp');
    });
  });
}
