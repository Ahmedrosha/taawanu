import 'package:flutter_test/flutter_test.dart';
import 'package:taawanu/services/personal_ward.dart';

/// Firestore مبيقبلش مصفوفة جوه مصفوفة، ولا Set، ولا NaN: على الآيفون ده بيقفل التطبيق.
String? firestoreProblem(Object? v, {bool inList = false, String path = ''}) {
  if (v == null || v is String || v is bool || v is int) return null;
  if (v is double) return v.isFinite ? null : '$path: not finite';
  if (v is List) {
    if (inList) return '$path: list inside a list';
    for (var i = 0; i < v.length; i++) {
      final p = firestoreProblem(v[i], inList: true, path: '$path[$i]');
      if (p != null) return p;
    }
    return null;
  }
  if (v is Map) {
    for (final e in v.entries) {
      if (e.key is! String) return '$path: non-string key';
      final p = firestoreProblem(e.value, path: '$path.${e.key}');
      if (p != null) return p;
    }
    return null;
  }
  return '$path: unsupported ${v.runtimeType}';
}

void main() {
  test('every personal item kind serializes to Firestore-safe data', () {
    final items = [
      const PersonalItem(id: '1', type: 'surah', ref: '18', days: [5], since: '2026-12-01', remindAt: 480),
      const PersonalItem(id: '2', type: 'adhkar', ref: 'morning'),
      PersonalItem(
        id: '3',
        type: 'split',
        ref: '1,2,3',
        period: const PersonalPeriod(kind: 'week'),
        split: const SplitPlan(
          surahs: [1, 2, 3],
          unit: 'a',
          units: 300,
          periodKey: '2026-12-26',
          pos: 1,
          curDay: '2026-12-26',
          curFrom: 0,
          lines: [
            SplitLine('2026-12-26', SplitSegment(1, 1, 2, 59)),
            SplitLine('2026-12-27', SplitSegment(2, 60, 3, 200)),
          ],
          nextSurahs: [1, 2, 3, 4],
          nextUnits: 350,
          read: [
            [2, 1, 20],
            [3, 1, 10],
          ],
          fromDay: '2026-12-26',
          remUnits: 200,
        ),
      ),
      PersonalItem(
        id: '4',
        type: 'surah',
        ref: '36',
        period: const PersonalPeriod(kind: 'month', hijri: true),
      ),
    ];
    for (final i in items) {
      expect(firestoreProblem(i.toJson()), isNull, reason: 'item ${i.id}');
      // وبترجع زي ما هي.
      expect(PersonalItem.fromJson(i.toJson())?.toJson(), i.toJson(), reason: 'item ${i.id} round trip');
    }
  });
}
