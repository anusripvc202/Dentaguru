import 'package:dentaguru/core/constants/booking_rules_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 23, 19, 6);

  group('BookingRulesConfig.validateCanMarkCompleted', () {
    test('blocks future date such as 25 Dec when today is 23 Dec', () {
      final res = BookingRulesConfig.validateCanMarkCompleted(
        rawDate: '2026-12-25',
        rawTime: '10:00 AM',
        now: now,
      );
      expect(res.allowed, isFalse);
      expect(res.code, equals('COMPLETION_BEFORE_SCHEDULED_DATE'));
      expect(res.message, contains('25 Dec 2026'));
    });

    test('blocks future ISO date string', () {
      final res = BookingRulesConfig.validateCanMarkCompleted(
        rawDate: '2026-12-25T00:00:00.000Z',
        rawTime: '09:00 AM',
        now: now,
      );
      expect(res.allowed, isFalse);
      expect(res.code, equals('COMPLETION_BEFORE_SCHEDULED_DATE'));
    });

    test('blocks today when scheduled time is still in the future', () {
      final res = BookingRulesConfig.validateCanMarkCompleted(
        rawDate: '2026-12-23',
        rawTime: '09:00 PM',
        now: now,
      );
      expect(res.allowed, isFalse);
      expect(res.code, equals('COMPLETION_BEFORE_SCHEDULED_TIME'));
      expect(res.message, contains('09:00 PM'));
    });

    test('blocks today with future time range and 24-hour time', () {
      expect(
        BookingRulesConfig.validateCanMarkCompleted(
          rawDate: '2026-12-23',
          rawTime: '08:00 PM - 08:30 PM',
          now: now,
        ).allowed,
        isFalse,
      );
      expect(
        BookingRulesConfig.validateCanMarkCompleted(
          rawDate: '2026-12-23',
          rawTime: '20:00',
          now: now,
        ).allowed,
        isFalse,
      );
    });

    test('allows today when scheduled time has arrived or passed', () {
      expect(
        BookingRulesConfig.validateCanMarkCompleted(
          rawDate: '2026-12-23',
          rawTime: '10:00 AM',
          now: now,
        ).allowed,
        isTrue,
      );
      expect(
        BookingRulesConfig.validateCanMarkCompleted(
          rawDate: '2026-12-23',
          rawTime: '07:06 PM',
          now: now,
        ).allowed,
        isTrue,
      );
    });

    test('allows past dates regardless of time', () {
      expect(
        BookingRulesConfig.validateCanMarkCompleted(
          rawDate: '2026-12-22',
          rawTime: '11:30 PM',
          now: now,
        ).allowed,
        isTrue,
      );
    });

    test('allows unscheduled referrals without a date', () {
      expect(
        BookingRulesConfig.validateCanMarkCompleted(
          rawDate: '',
          rawTime: '',
          now: now,
        ).allowed,
        isTrue,
      );
      expect(
        BookingRulesConfig.validateCanMarkCompleted(
          rawDate: null,
          rawTime: null,
          now: now,
        ).allowed,
        isTrue,
      );
    });
  });
}
