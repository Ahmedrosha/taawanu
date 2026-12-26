import 'package:flutter_test/flutter_test.dart';
import 'package:taawanu/services/personal_split.dart';
import 'package:taawanu/services/quran_repository.dart';

/// مصحف صغير: سورة ١ = ٧ آيات، ٢ = ٦٠، ٣ = ٣٠، ٤ = ١٢. كل الآيات نفس الطول.
final q = QuranData.forTest([
  List.filled(7, 'ابجد'),
  List.filled(60, 'ابجد'),
  List.filled(30, 'ابجد'),
  List.filled(12, 'ابجد'),
]);

const week = PersonalPeriod(kind: 'week');
// كل الأيام ما عدا الجمعة.
const days = [DateTime.saturday, DateTime.sunday, DateTime.monday, DateTime.tuesday, DateTime.wednesday, DateTime.thursday];
final sat = DateTime(2026, 12, 26);
DateTime day(int n) => DateTime(2026, 12, 26 + n);

/// كل آيات السطور بالترتيب، "سورة:آية".
List<String> ayahs(List<int> surahs, Iterable<SplitLine> lines) => [
      for (final l in lines)
        for (final r in segmentRanges(q, surahs, l.seg))
          for (var a = r[1]; a <= r[2]; a++) '${r[0]}:$a',
    ];

List<String> all(List<int> surahs) => [
      for (final s in surahs)
        for (var a = 1; a <= q.ayahCount(s); a++) '$s:$a',
    ];

String seg(SplitLine l) => '${l.seg.fromSurah}:${l.seg.fromAyah}-${l.seg.toSurah}:${l.seg.toAyah}';

SplitPlan read(SplitPlan sp, int pos, DateTime on) => sp.copy(pos: pos, curDay: splitDayKey(on), curFrom: 0);

void main() {
  test('new ward: one line per reading day from today, covering everything once', () {
    final sp = splitCreate(q, [2, 1], 'a', week, days, sat);
    expect(sp.surahs, [1, 2]);
    expect([for (final l in sp.lines!) l.date], [for (var n = 0; n < 6; n++) day(n)]);
    expect(ayahs(sp.surahs, sp.lines!), all([1, 2]));
    expect(sp.pos, 0);
  });

  test('new ward mid-week: only the days left', () {
    final sp = splitCreate(q, [1, 2], 'a', week, days, day(3)); // الثلاثاء
    expect([for (final l in sp.lines!) l.date], [day(3), day(4), day(5)]);
    expect(ayahs(sp.surahs, sp.lines!), all([1, 2]));
  });

  test('add a surah, split the rest: the read line stays with its day, the rest goes on the coming days', () {
    final sp0 = splitCreate(q, [1, 2], 'a', week, days, sat);
    final sp = read(sp0, 1, sat);
    final out = splitEdit(q, sp, week, days, sat, [1, 2, 3], 'rest');
    expect(out.lines!.length, 6);
    expect(out.pos, 1);
    // سطر السبت زي ما هو وعليه صح.
    expect(out.lines!.first.day, sp0.lines!.first.day);
    expect(seg(out.lines!.first), seg(sp0.lines!.first));
    // الباقي من الأحد للخميس، وكل آية مرة واحدة.
    expect([for (final l in out.lines!.skip(1)) l.date], [for (var n = 1; n < 6; n++) day(n)]);
    expect(ayahs(out.surahs, out.lines!), all([1, 2, 3]));
    // لسه معلّم إنه اتقدّم النهارده (فيفضل تحت "النهارده").
    expect(out.curDay, splitDayKey(sat));
    // نصيب النهارده لسه خلصان.
    expect(out.pos > splitDueIndex(out.lines!, sat), isTrue);
  });

  test('add a surah before reading today: the rest starts today', () {
    final sp = splitCreate(q, [1, 2], 'a', week, days, sat);
    final out = splitEdit(q, sp, week, days, sat, [1, 2, 3], 'rest');
    expect(out.pos, 0);
    expect([for (final l in out.lines!) l.date], [for (var n = 0; n < 6; n++) day(n)]);
    expect(ayahs(out.surahs, out.lines!), all([1, 2, 3]));
  });

  test('restart: everything again from today, nothing ticked', () {
    final sp = read(splitCreate(q, [1, 2], 'a', week, days, sat), 2, day(1));
    final out = splitEdit(q, sp, week, days, day(1), [1, 2, 3], 'restart');
    expect(out.pos, 0);
    expect(out.curDay, isNull);
    expect([for (final l in out.lines!) l.date], [for (var n = 1; n < 6; n++) day(n)]);
    expect(ayahs(out.surahs, out.lines!), all([1, 2, 3]));
  });

  test('from next period: this period is untouched, next period has the new surahs on all days', () {
    final sp = read(splitCreate(q, [1, 2], 'a', week, days, day(2)), 1, day(2));
    final out = splitEdit(q, sp, week, days, day(2), [1, 2, 3], 'next');
    expect([for (final l in out.lines!) seg(l)], [for (final l in sp.lines!) seg(l)]);
    expect(out.pos, 1);
    expect(out.surahs, [1, 2]);
    expect(out.nextSurahs, [1, 2, 3]);
    // نفس الأسبوع: مفيش تغيير.
    expect(identical(splitEnsure(q, out, week, days, day(4), day(2)), out), isTrue);
    // الأسبوع الجاي.
    final next = splitEnsure(q, out, week, days, day(7), day(2));
    expect(next.surahs, [1, 2, 3]);
    expect(next.nextSurahs, isNull);
    expect(next.pos, 0);
    expect([for (final l in next.lines!) l.date], [for (var n = 7; n < 13; n++) day(n)]);
    expect(ayahs(next.surahs, next.lines!), all([1, 2, 3]));
  });

  test('new period: lines again on every reading day, from the start', () {
    final sp = read(splitCreate(q, [1, 2], 'a', week, days, day(3)), 3, day(5));
    final next = splitEnsure(q, sp, week, days, day(8), day(3));
    expect(next.pos, 0);
    expect(next.curDay, isNull);
    expect(next.lines!.length, 6);
    expect(ayahs(next.surahs, next.lines!), all([1, 2]));
  });

  test('remove a surah that was not read: the rest is split on the coming days', () {
    final sp = read(splitCreate(q, [1, 2, 3], 'a', week, days, sat), 1, sat);
    final out = splitEdit(q, sp, week, days, sat, [1, 2], 'rest');
    expect(out.surahs, [1, 2]);
    expect(out.pos, 1);
    expect(seg(out.lines!.first), seg(sp.lines!.first));
    expect(ayahs(out.surahs, out.lines!), all([1, 2]));
  });

  test('remove a surah that was partly read: it goes completely, with what was read of it', () {
    // السطر الأول: سورة ١ كلها وجزء من ٢.
    final sp0 = splitCreate(q, [1, 2, 3], 'a', week, days, sat);
    expect(sp0.lines!.first.seg.toSurah, 2);
    final sp = read(sp0, 1, sat);
    final out = splitEdit(q, sp, week, days, sat, [1, 3], 'rest');
    expect(out.surahs, [1, 3]);
    expect(out.pos, 1);
    expect(seg(out.lines!.first), '1:1-1:7');
    expect(ayahs(out.surahs, out.lines!).any((a) => a.startsWith('2:')), isFalse);
    expect(ayahs(out.surahs, out.lines!), all([1, 3]));
  });

  test('remove a surah whose read line had nothing else: the line goes and the count follows', () {
    final sp0 = splitCreate(q, [2, 3], 'a', week, days, sat);
    final sp = read(sp0, 2, day(1)); // سطرين من سورة ٢
    expect(sp0.lines![1].seg.toSurah, 2);
    final out = splitEdit(q, sp, week, days, day(1), [3], 'rest');
    expect(out.pos, 0);
    expect(ayahs(out.surahs, out.lines!), all([3]));
  });

  test('added surah that comes earlier in the mushaf is read first in the rest', () {
    final sp = read(splitCreate(q, [2, 3], 'a', week, days, sat), 1, sat);
    final out = splitEdit(q, sp, week, days, sat, [1, 2, 3], 'rest');
    expect(out.surahs, [1, 2, 3]);
    expect(out.lines![1].seg.fromSurah, 1);
    expect(out.lines![1].seg.fromAyah, 1);
    // كل آية مرة واحدة: اللي اتقرا من ٢ + الباقي.
    final got = ayahs(out.surahs, [out.lines!.first]) + [
      for (final l in out.lines!.skip(1))
        for (final u in splitUnits(q, out.surahs, 'a', [
          for (final r in segmentRanges(q, [2, 3], out.lines!.first.seg)) r,
        ]))
          if (_inside(u.$1, l.seg)) '${u.$1.fromSurah}:${u.$1.fromAyah}',
    ];
    expect(got.toSet().length, got.length);
    expect(got.toSet(), all([1, 2, 3]).toSet());
  });

  test('no reading days left: the rest is one line today', () {
    final thu = day(5);
    final sp0 = splitCreate(q, [1, 2], 'a', week, days, sat);
    final sp = read(sp0, 6, thu);
    final out = splitEdit(q, sp, week, days, thu, [1, 2, 3], 'rest');
    expect(out.pos, 6);
    expect(out.lines!.length, 7);
    expect(out.lines!.last.date, thu);
    expect(seg(out.lines!.last), '3:1-3:30');
  });

  test('old-version ward that was re-split: the part read before comes back as a ticked line', () {
    // زي اللي حصل: اتقرا السبت (سورة ١ وأول ٢)، واتضافت ٣ بـ"قسّم الباقي" على النسخة القديمة.
    const old = SplitPlan(
      surahs: [1, 2, 3],
      unit: 'a',
      units: 97,
      periodKey: '2026-12-26',
      read: [
        [1, 1, 7],
        [2, 1, 10],
      ],
      fromDay: '2026-12-27',
      remUnits: 80,
    );
    final out = splitEnsure(q, old, week, days, sat, sat);
    expect(out.lines!.length, 6);
    expect(out.pos, 1);
    expect(out.lines!.first.date, sat);
    expect(seg(out.lines!.first), '1:1-2:10');
    expect(out.curDay, splitDayKey(sat));
    expect(out.read, isEmpty);
    expect(out.fromDay, isNull);
    expect([for (final l in out.lines!.skip(1)) l.date], [for (var n = 1; n < 6; n++) day(n)]);
    expect(out.lines![1].seg.fromSurah, 2);
    expect(out.lines![1].seg.fromAyah, 11);
    expect(seg(out.lines!.last).endsWith('3:30'), isTrue);
  });

  test('old-version ward without a re-split keeps its split and its place', () {
    const old = SplitPlan(surahs: [1, 2], unit: 'a', units: 67, periodKey: '2026-12-26', pos: 2);
    final out = splitEnsure(q, old, week, days, day(2), DateTime(2026, 12, 1));
    expect(out.lines!.length, 6);
    expect(out.pos, 2);
    expect(ayahs(out.surahs, out.lines!), all([1, 2]));
  });

  test('due index: the last line whose day has come', () {
    final sp = splitCreate(q, [1, 2], 'a', week, days, sat);
    expect(splitDueIndex(sp.lines!, sat), 0);
    expect(splitDueIndex(sp.lines!, day(2)), 2);
    expect(splitDueIndex(sp.lines!, day(6)), 5); // الجمعة: مش يوم قراءة، آخر سطر الخميس
    expect(splitDueIndex(sp.lines!, day(-1)), -1);
  });

  test('lines survive json, and the json is Firestore-safe', () {
    final sp = read(splitCreate(q, [1, 2], 'a', week, days, sat), 1, sat);
    final j = sp.toJson();
    final back = SplitPlan.fromJson(j)!;
    expect([for (final l in back.lines!) '${l.day} ${seg(l)}'], [for (final l in sp.lines!) '${l.day} ${seg(l)}']);
    expect(back.pos, 1);
    bool nested(Object? v, {bool inList = false}) {
      if (v is List) return inList || v.any((x) => nested(x, inList: true));
      if (v is Map) return v.values.any((x) => nested(x));
      return false;
    }

    expect(nested(j), isFalse);
  });
}

bool _inside(SplitSegment u, SplitSegment g) {
  int c(int s1, int a1, int s2, int a2) => s1 != s2 ? s1.compareTo(s2) : a1.compareTo(a2);
  return c(u.fromSurah, u.fromAyah, g.fromSurah, g.fromAyah) >= 0 && c(u.fromSurah, u.fromAyah, g.toSurah, g.toAyah) <= 0;
}
