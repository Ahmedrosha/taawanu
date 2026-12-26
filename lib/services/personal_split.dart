import 'package:hijri/hijri_calendar.dart';

import 'quran_repository.dart';

/// فترة الورد الشخصي اللي بيتقري مرة في الأسبوع أو مرة في الشهر.
class PersonalPeriod {
  const PersonalPeriod({required this.kind, this.weekStart = DateTime.saturday, this.hijri = false});

  /// 'week' | 'month'
  final String kind;

  /// أول يوم في الأسبوع (١ = الاثنين … ٧ = الأحد). الافتراضي السبت.
  final int weekStart;

  /// الشهر هجري (وإلا ميلادي).
  final bool hijri;

  bool get isWeek => kind == 'week';

  /// أول يوم في الفترة اللي فيها [d].
  DateTime startOf(DateTime d) {
    final day = DateTime(d.year, d.month, d.day);
    if (isWeek) return DateTime(day.year, day.month, day.day - (day.weekday - weekStart + 7) % 7);
    if (!hijri) return DateTime(day.year, day.month, 1);
    final h = HijriCalendar.fromDate(day);
    return DateTime(day.year, day.month, day.day - (h.hDay - 1));
  }

  /// آخر يوم في الفترة اللي فيها [d].
  DateTime endOf(DateTime d) {
    final s = startOf(d);
    if (isWeek) return DateTime(s.year, s.month, s.day + 6);
    if (!hijri) return DateTime(s.year, s.month + 1, 0);
    final h = HijriCalendar.fromDate(s);
    final len = HijriCalendar().getDaysInMonth(h.hYear, h.hMonth);
    return DateTime(s.year, s.month, s.day + len - 1);
  }

  /// أيام القراءة في الفترة اللي فيها [d] (من غير الأيام اللي اتشالت).
  List<DateTime> readingDays(DateTime d, List<int> weekdays) {
    final out = <DateTime>[];
    final e = endOf(d);
    for (var x = startOf(d); !x.isAfter(e); x = DateTime(x.year, x.month, x.day + 1)) {
      if (weekdays.isEmpty || weekdays.contains(x.weekday)) out.add(x);
    }
    return out;
  }

  Map<String, dynamic> toJson() => {'kind': kind, 'weekStart': weekStart, 'hijri': hijri};

  static PersonalPeriod? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = j['kind'];
    if (kind != 'week' && kind != 'month') return null;
    final ws = j['weekStart'];
    return PersonalPeriod(
      kind: kind as String,
      weekStart: ws is int && ws >= 1 && ws <= 7 ? ws : DateTime.saturday,
      hijri: j['hijri'] == true,
    );
  }
}

/// حتة من الورد المقسّم: من (سورة، آية) لـ (سورة، آية).
class SplitSegment {
  const SplitSegment(this.fromSurah, this.fromAyah, this.toSurah, this.toAyah);
  final int fromSurah, fromAyah, toSurah, toAyah;
}

/// الورد المقسّم: سور بتتقسّم على أيام القراءة في الفترة، بالأرباع أو بالآيات.
class SplitPlan {
  const SplitPlan({
    required this.surahs,
    required this.unit,
    required this.units,
    this.periodKey,
    this.pos = 0,
    this.curDay,
    this.curFrom,
    this.curTo,
    this.read = const [],
    this.fromDay,
    this.remUnits,
    this.next = const [],
    this.nextUnits,
  });

  /// سور اتضافت تدخل في التقسيم من الفترة الجاية (الفترة دي بتكمّل زي ما هي).
  final List<int> next;
  final int? nextUnits;

  /// اتقسّم من جديد في نص الفترة: اللي اتقرا قبلها ([سورة، من آية، لآية])، واليوم اللي التقسيم الجديد بيبدأ منه،
  /// وعدد الحتت اللي فاضلة. بيتطبقوا على الفترة [periodKey] بس، والفترة اللي بعدها بتبدأ عادي.
  final List<List<int>> read;
  final String? fromDay;
  final int? remUnits;

  /// السور بترتيب المصحف.
  final List<int> surahs;

  /// 'q' بالأرباع | 'a' بالآيات.
  final String unit;

  /// عدد الحتت اللي ممكن الورد يتقسّم عليها (أرباع أو آيات)، عشان نعرف عدد الأيام من غير المصحف.
  final int units;

  /// أول يوم في الفترة اللي [pos] بتاعها (فترة جديدة = من الأول).
  final String? periodKey;

  /// عدد الحتت اللي اتقرت في الفترة.
  final int pos;

  /// اللي اتعلّم "تم" النهارده (عشان يفضل باين بعد ما يخلص).
  final String? curDay;
  final int? curFrom;
  final int? curTo;

  SplitPlan copy({String? periodKey, int? pos, String? curDay, int? curFrom, int? curTo, bool clearCur = false}) => SplitPlan(
        surahs: surahs,
        unit: unit,
        units: units,
        periodKey: periodKey ?? this.periodKey,
        pos: pos ?? this.pos,
        curDay: clearCur ? null : (curDay ?? this.curDay),
        curFrom: clearCur ? null : (curFrom ?? this.curFrom),
        curTo: clearCur ? null : (curTo ?? this.curTo),
        read: read,
        fromDay: fromDay,
        remUnits: remUnits,
        next: next,
        nextUnits: nextUnits,
      );

  Map<String, dynamic> toJson() => {
        'surahs': surahs,
        'unit': unit,
        'units': units,
        if (periodKey != null) 'periodKey': periodKey,
        'pos': pos,
        if (curDay != null) 'curDay': curDay,
        if (curFrom != null) 'curFrom': curFrom,
        if (curTo != null) 'curTo': curTo,
        // Firestore مبيقبلش مصفوفة جوه مصفوفة (على الآيفون بيقفل التطبيق)، فكل حتة بتتحفظ كـ map.
        if (read.isNotEmpty) 'read': [for (final r in read) {'s': r[0], 'f': r[1], 't': r[2]}],
        if (fromDay != null) 'fromDay': fromDay,
        if (remUnits != null) 'remUnits': remUnits,
        if (next.isNotEmpty) 'next': next,
        if (nextUnits != null) 'nextUnits': nextUnits,
      };

  static SplitPlan? fromJson(Object? j) {
    if (j is! Map) return null;
    int? n(Object? v) => v is num ? v.toInt() : null;
    final surahs = [for (final s in (j['surahs'] as List? ?? const [])) if (s is int && s >= 1 && s <= 114) s];
    final units = n(j['units']);
    if (surahs.isEmpty || units == null || units < 1) return null;
    return SplitPlan(
      surahs: surahs,
      unit: j['unit'] == 'q' ? 'q' : 'a',
      units: units,
      periodKey: j['periodKey'] is String ? j['periodKey'] as String : null,
      pos: n(j['pos']) ?? 0,
      curDay: j['curDay'] is String ? j['curDay'] as String : null,
      curFrom: n(j['curFrom']),
      curTo: n(j['curTo']),
      read: [
        for (final r in (j['read'] as List? ?? const []))
          if (r is List && r.length == 3 && r.every((x) => x is int))
            List<int>.from(r)
          else if (r is Map && r['s'] is int && r['f'] is int && r['t'] is int)
            [r['s'] as int, r['f'] as int, r['t'] as int],
      ],
      fromDay: j['fromDay'] is String ? j['fromDay'] as String : null,
      remUnits: n(j['remUnits']),
      next: [for (final s in (j['next'] as List? ?? const [])) if (s is int && s >= 1 && s <= 114) s],
      nextUnits: n(j['nextUnits']),
    );
  }
}

/// طول الآية بالحروف (من غير مسافات ولا تشكيل)، عشان كل يوم ياخد تقريبًا نفس كمية القراءة.
int _weight(String text) => RegExp(r'[\u0621-\u064A]').allMatches(text).length;

/// الآية دي اتقرت قبل التقسيم الجديد؟
bool _isRead(List<List<int>> read, int s, int a) => read.any((r) => r[0] == s && a >= r[1] && a <= r[2]);

/// الحتت اللي الورد ممكن يتقسّم عندها: كل آية، أو من بداية ربع لبداية اللي بعده جوه السورة.
/// الآيات اللي في [read] (اتقرت قبل كده في الفترة) مش بتدخل.
List<(SplitSegment, int)> splitUnits(QuranData q, List<int> surahs, String unit, [List<List<int>> read = const []]) {
  final all = _splitUnits(q, surahs, unit);
  if (read.isEmpty) return all;
  final out = <(SplitSegment, int)>[];
  for (final (g, _) in all) {
    // الحتة من غير اللي اتقرا منها (ممكن تتقطع لحتتين).
    int? start;
    var w = 0;
    for (var a = g.fromAyah; a <= g.toAyah; a++) {
      if (_isRead(read, g.fromSurah, a)) {
        if (start != null) out.add((SplitSegment(g.fromSurah, start, g.fromSurah, a - 1), w));
        start = null;
        w = 0;
        continue;
      }
      start ??= a;
      w += _weight(q.ayahText(g.fromSurah, a));
    }
    if (start != null) out.add((SplitSegment(g.fromSurah, start, g.fromSurah, g.toAyah), w));
  }
  return out;
}

/// آيات الحتة دي، سورة سورة ([سورة، من، لـ]) على ترتيب [surahs].
List<List<int>> segmentRanges(QuranData q, List<int> surahs, SplitSegment g) {
  final out = <List<int>>[];
  var inside = false;
  for (final s in surahs) {
    if (s == g.fromSurah) inside = true;
    if (!inside) continue;
    final from = s == g.fromSurah ? g.fromAyah : 1;
    final to = s == g.toSurah ? g.toAyah : q.ayahCount(s);
    out.add([s, from, to]);
    if (s == g.toSurah) break;
  }
  return out;
}

List<(SplitSegment, int)> _splitUnits(QuranData q, List<int> surahs, String unit) {
  final out = <(SplitSegment, int)>[];
  for (final s in surahs) {
    final n = q.ayahCount(s);
    if (unit == 'a') {
      for (var a = 1; a <= n; a++) {
        out.add((SplitSegment(s, a, s, a), _weight(q.ayahText(s, a))));
      }
      continue;
    }
    // الأرباع: بنقطع السورة عند أول آية في كل ربع جواها.
    var start = 1, w = 0;
    for (var a = 1; a <= n; a++) {
      if (a > start && q.quarterStart(q.quarterOf(s, a)) == (s, a)) {
        out.add((SplitSegment(s, start, s, a - 1), w));
        start = a;
        w = 0;
      }
      w += _weight(q.ayahText(s, a));
    }
    out.add((SplitSegment(s, start, s, n), w));
  }
  return out;
}

/// التقسيم على [days] يوم: حتت متتالية، كل حتة قريبة من نصيبها من الطول الكلي.
List<SplitSegment> splitSegments(QuranData q, List<int> surahs, String unit, int days, [List<List<int>> read = const []]) {
  final units = splitUnits(q, surahs, unit, read);
  if (units.isEmpty || days < 1) return const [];
  final k = days < units.length ? days : units.length;
  final out = <SplitSegment>[];
  var i = 0;
  var left = units.fold<int>(0, (a, u) => a + u.$2);
  for (var seg = 0; seg < k; seg++) {
    final segsLeft = k - seg;
    final target = left / segsLeft;
    final first = i;
    var acc = 0;
    // لازم يفضل حتة على الأقل لكل يوم من اللي بعده.
    final maxEnd = units.length - (segsLeft - 1);
    while (i < maxEnd) {
      final w = units[i].$2;
      if (i > first && (acc + w - target) > (target - acc)) break;
      acc += w;
      i++;
    }
    if (seg == k - 1) {
      while (i < units.length) {
        acc += units[i].$2;
        i++;
      }
    }
    left -= acc;
    final a = units[first].$1, b = units[i - 1].$1;
    out.add(SplitSegment(a.fromSurah, a.fromAyah, b.toSurah, b.toAyah));
  }
  return out;
}

/// عدد الحتت (أرباع أو آيات) في السور دي.
int splitUnitCount(QuranData q, List<int> surahs, String unit, [List<List<int>> read = const []]) =>
    splitUnits(q, surahs, unit, read).length;
