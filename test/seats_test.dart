import 'package:flutter_test/flutter_test.dart';
import 'package:taawanu/models/group_models.dart';

void main() {
  test('seat cap is 6 juz worth of portions', () {
    expect(seatCap(8), 6); // جزء
    expect(seatCap(4), 12); // حزب
    expect(seatCap(16), 3); // جزءين
    expect(seatCap(80), 1);
    expect(seatCap(0), 1);
  });

  test('portions in a row repeat next cycle; spread ones do not', () {
    // ١ و٢ و٣ → الدورة الجاية ٢ و٣ و٤: بيعيد ٢ و٣.
    expect(repeatedNextCycle([0, 1, 2], 30), [1, 2]);
    // ١ و١١ و٢٥ → ٢ و١٢ و٢٦: مفيش تكرار.
    expect(repeatedNextCycle([0, 10, 24], 30), isEmpty);
    // آخر ورد وأول ورد ورا بعض (الدورة بتلف).
    expect(repeatedNextCycle([29, 0], 30), [0]);
    expect(repeatedNextCycle([5], 30), isEmpty);
  });

  test('member seats: primary first, then extras without repeats', () {
    const m = Member(uid: 'u', role: 'member', slot: 4, extraSlots: [10, 4, 24], name: 'x', points: 0);
    expect(m.seats, [4, 10, 24]);
  });
}
