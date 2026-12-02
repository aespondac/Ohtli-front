import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/services/google_directions_quota.dart';

void main() {
  test('la cuenta es por mes (UTC)', () {
    expect(quotaMonthKey(DateTime.utc(2026, 12, 2, 10)), '2026-12');
    expect(quotaMonthKey(DateTime.utc(2027, 1, 1)), '2027-01');
  });

  test('se usa Google mientras queden consultas gratis, con margen', () {
    expect(kGoogleDirectionsSafeLimit, lessThan(kGoogleDirectionsMonthlyFree));
    expect(googleQuotaLeft(0), isTrue);
    expect(googleQuotaLeft(kGoogleDirectionsSafeLimit - 1), isTrue);
    expect(googleQuotaLeft(kGoogleDirectionsSafeLimit), isFalse);
    expect(googleQuotaLeft(12000), isFalse);
  });
}
