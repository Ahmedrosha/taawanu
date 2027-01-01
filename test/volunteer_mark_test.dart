import 'package:flutter_test/flutter_test.dart';
import 'package:taawanu/models/group_models.dart';

Portion p({String? by, String origin = 'empty', bool claimed = false, String? original, int cycle = 9, String status = 'assigned'}) => Portion(
      id: 'p', cycle: cycle, fromQuarter: 113, toQuarter: 120, quarterCount: 8,
      assignee: by, status: status, origin: origin, claimed: claimed, originalUid: original,
    );

String? mark(String? owner, String status, Portion x) => volunteerOfSegment(Segment(seg: 14, uid: owner, status: status), 9, 8, [x]);

void main() {
  test('an empty slot someone volunteered for is marked, before and after reading', () {
    expect(mark('a', 'pending', p(by: 'a', claimed: true)), 'a');
    expect(mark('a', 'done', p(by: 'a', claimed: true, status: 'done')), 'a');
  });
  test('an empty slot the admin assigned is not volunteering', () => expect(mark('a', 'pending', p(by: 'a')), isNull));
  test('a late portion taken by someone else is marked', () {
    expect(mark('b', 'late', p(by: 'a', origin: 'volunteer', claimed: true, original: 'b')), 'a');
  });
  test('the owner taking back his own late portion is not marked', () {
    expect(mark('b', 'late', p(by: 'b', origin: 'volunteer', claimed: true, original: 'b')), isNull);
    expect(mark('b', 'late', p(by: 'b', origin: 'carry', original: 'b')), isNull);
  });
  test('fixed seats, open portions and other cycles are not marked', () {
    expect(mark('a', 'pending', p(by: 'a', origin: 'seat', original: 'a')), isNull);
    expect(mark(null, 'open', p(status: 'open')), isNull);
    expect(mark('a', 'pending', p(by: 'a', claimed: true, cycle: 8)), isNull);
  });
}
