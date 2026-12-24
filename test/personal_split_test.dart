import 'package:flutter_test/flutter_test.dart';
import 'package:taawanu/services/personal_split.dart';

void main() {
  test('week starts on Saturday by default', () {
    const p = PersonalPeriod(kind: 'week');
    // ٢٤ ديسمبر ٢٠٢٦ خميس: الأسبوع من السبت ١٩ للجمعة ٢٥.
    expect(p.startOf(DateTime(2026, 12, 24)), DateTime(2026, 12, 19));
    expect(p.endOf(DateTime(2026, 12, 24)), DateTime(2026, 12, 25));
    expect(p.startOf(DateTime(2026, 12, 19)), DateTime(2026, 12, 19));
  });

  test('reading days skip removed weekdays', () {
    const p = PersonalPeriod(kind: 'week');
    final days = p.readingDays(DateTime(2026, 12, 24), [DateTime.saturday, DateTime.monday, DateTime.wednesday]);
    expect(days, [DateTime(2026, 12, 19), DateTime(2026, 12, 21), DateTime(2026, 12, 23)]);
  });

  test('gregorian month', () {
    const p = PersonalPeriod(kind: 'month');
    expect(p.startOf(DateTime(2027, 2, 14)), DateTime(2027, 2, 1));
    expect(p.endOf(DateTime(2027, 2, 14)), DateTime(2027, 2, 28));
  });

  test('hijri month is 29 or 30 days and contains the day', () {
    const p = PersonalPeriod(kind: 'month', hijri: true);
    final d = DateTime(2026, 12, 24);
    final s = p.startOf(d), e = p.endOf(d);
    final len = e.difference(s).inDays + 1;
    expect(len == 29 || len == 30, isTrue);
    expect(!d.isBefore(s) && !d.isAfter(e), isTrue);
  });
}
