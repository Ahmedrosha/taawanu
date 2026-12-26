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

/// سطر في الورد المقسّم: ورد يوم (اليوم بتاعه، ومن فين لفين). السطور بتتحفظ وقت التقسيم وبتفضل ثابتة طول الفترة.
class SplitLine {
  const SplitLine(this.day, this.seg);

  /// اليوم بتاع السطر (yyyy-m-d).
  final String day;
  final SplitSegment seg;

  DateTime get date => splitParseDay(day) ?? DateTime(2000);

  Map<String, dynamic> toJson() => {'d': day, 'fs': seg.fromSurah, 'fa': seg.fromAyah, 'ts': seg.toSurah, 'ta': seg.toAyah};

  static SplitLine? fromJson(Object? j) {
    if (j is! Map) return null;
    final d = j['d'], fs = j['fs'], fa = j['fa'], ts = j['ts'], ta = j['ta'];
    if (d is! String || fs is! int || fa is! int || ts is! int || ta is! int) return null;
    if (splitParseDay(d) == null) return null;
    return SplitLine(d, SplitSegment(fs, fa, ts, ta));
  }
}

String splitDayKey(DateTime d) => '${d.year}-${d.month}-${d.day}';

DateTime? splitParseDay(String k) {
  final p = k.split('-');
  if (p.length != 3) return null;
  final y = int.tryParse(p[0]), m = int.tryParse(p[1]), d = int.tryParse(p[2]);
  return y == null || m == null || d == null ? null : DateTime(y, m, d);
}

/// الورد المقسّم: سور بتتقسّم على أيام القراءة في الفترة، بالأرباع أو بالآيات.
/// سطور الفترة ([lines]) بتتحفظ وقت التقسيم، ومبتتغيّرش غير لما صاحبها يعدّل السور، أو لما فترة جديدة تبدأ.
/// القراية بالترتيب: أول [pos] سطر اتقروا، والسطر رقم [pos] هو الحالي.
class SplitPlan {
  const SplitPlan({
    required this.surahs,
    required this.unit,
    required this.units,
    this.periodKey,
    this.pos = 0,
    this.curDay,
    this.curFrom,
    this.lines,
    this.nextSurahs,
    this.nextUnits,
    this.read = const [],
    this.fromDay,
    this.remUnits,
  });

  /// سطور الفترة [periodKey]، أو null لو لسه ما اتحسبتش (فترة جديدة، أو ورد من نسخة قديمة).
  final List<SplitLine>? lines;

  /// السور من الفترة الجاية لو مختلفة (اتعدّلت "من الفترة الجاية")، وإلا null.
  final List<int>? nextSurahs;
  final int? nextUnits;

  /// من النسخ القديمة بس (قبل ما السطور تتحفظ): اللي اتقرا قبل إعادة التقسيم، واليوم اللي بدأ منه.
  final List<List<int>> read;
  final String? fromDay;
  final int? remUnits;

  /// السور بترتيب المصحف.
  final List<int> surahs;

  /// 'q' بالأرباع | 'a' بالآيات.
  final String unit;

  /// عدد الحتت اللي ممكن الورد يتقسّم عليها (أرباع أو آيات)، عشان نعرف عدد الأيام من غير المصحف.
  final int units;

  /// أول يوم في الفترة اللي [lines] و[pos] بتوعها.
  final String? periodKey;

  /// عدد السطور اللي اتقرت في الفترة.
  final int pos;

  /// آخر يوم اتقدّم فيه، ومكانه قبل أول تقدّم في اليوم ده (عشان "تراجع").
  final String? curDay;
  final int? curFrom;

  SplitPlan copy({String? periodKey, int? pos, String? curDay, int? curFrom, bool clearCur = false}) => SplitPlan(
        surahs: surahs,
        unit: unit,
        units: units,
        periodKey: periodKey ?? this.periodKey,
        pos: pos ?? this.pos,
        curDay: clearCur ? null : (curDay ?? this.curDay),
        curFrom: clearCur ? null : (curFrom ?? this.curFrom),
        lines: lines,
        nextSurahs: nextSurahs,
        nextUnits: nextUnits,
        read: read,
        fromDay: fromDay,
        remUnits: remUnits,
      );

  Map<String, dynamic> toJson() => {
        'surahs': surahs,
        'unit': unit,
        'units': units,
        if (periodKey != null) 'periodKey': periodKey,
        'pos': pos,
        if (curDay != null) 'curDay': curDay,
        if (curFrom != null) 'curFrom': curFrom,
        if (lines != null) 'lines': [for (final l in lines!) l.toJson()],
        if (nextSurahs != null) 'nextSurahs': nextSurahs,
        if (nextUnits != null) 'nextUnits': nextUnits,
        // Firestore مبيقبلش مصفوفة جوه مصفوفة (على الآيفون بيقفل التطبيق)، فكل حتة بتتحفظ كـ map.
        if (read.isNotEmpty) 'read': [for (final r in read) {'s': r[0], 'f': r[1], 't': r[2]}],
        if (fromDay != null) 'fromDay': fromDay,
        if (remUnits != null) 'remUnits': remUnits,
      };

  static SplitPlan? fromJson(Object? j) {
    if (j is! Map) return null;
    int? n(Object? v) => v is num ? v.toInt() : null;
    List<int> list(Object? v) => [for (final s in (v as List? ?? const [])) if (s is int && s >= 1 && s <= 114) s];
    final surahs = list(j['surahs']);
    final units = n(j['units']);
    if (surahs.isEmpty || units == null || units < 1) return null;
    final rawLines = j['lines'];
    // النسخ القديمة: السور اللي كانت مستنية الفترة الجاية كانت بتتحفظ لوحدها ('next').
    final oldNext = list(j['next']);
    var nextSurahs = j['nextSurahs'] is List ? list(j['nextSurahs']) : null;
    if (nextSurahs == null && oldNext.isNotEmpty) nextSurahs = ({...surahs, ...oldNext}.toList()..sort());
    if (nextSurahs != null && nextSurahs.isEmpty) nextSurahs = null;
    return SplitPlan(
      surahs: surahs,
      unit: j['unit'] == 'q' ? 'q' : 'a',
      units: units,
      periodKey: j['periodKey'] is String ? j['periodKey'] as String : null,
      pos: n(j['pos']) ?? 0,
      curDay: j['curDay'] is String ? j['curDay'] as String : null,
      curFrom: n(j['curFrom']),
      lines: rawLines is List ? [for (final l in rawLines) if (SplitLine.fromJson(l) case final x?) x] : null,
      nextSurahs: nextSurahs,
      nextUnits: n(j['nextUnits']),
      read: [
        for (final r in (j['read'] as List? ?? const []))
          if (r is List && r.length == 3 && r.every((x) => x is int))
            List<int>.from(r)
          else if (r is Map && r['s'] is int && r['f'] is int && r['t'] is int)
            [r['s'] as int, r['f'] as int, r['t'] as int],
      ],
      fromDay: j['fromDay'] is String ? j['fromDay'] as String : null,
      remUnits: n(j['remUnits']),
    );
  }
}

List<SplitLine> _zip(List<DateTime> days, List<SplitSegment> segs) =>
    [for (var k = 0; k < segs.length && k < days.length; k++) SplitLine(splitDayKey(days[k]), segs[k])];

DateTime _dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// آخر سطر يومه جه (النهارده أو قبله)، أو -1 لو مفيش.
int splitDueIndex(List<SplitLine> lines, DateTime today) {
  final t = _dayOnly(today);
  var out = -1;
  for (var k = 0; k < lines.length; k++) {
    if (!lines[k].date.isAfter(t)) out = k;
  }
  return out;
}

/// سطور الورد جاهزة للفترة اللي فيها [today]: زي ما هي لو محفوظة، ومن النسخة القديمة لو ورد قديم، وتقسيمة جديدة لو فترة جديدة.
/// [since]: يوم إضافة الورد (الأيام اللي قبله في أول فترة مش محسوبة).
SplitPlan splitEnsure(QuranData q, SplitPlan sp, PersonalPeriod p, List<int> weekdays, DateTime today, DateTime since) {
  final t = _dayOnly(today);
  final start = splitDayKey(p.startOf(t));
  if (sp.periodKey == start && sp.lines != null) return sp;
  var days = p.readingDays(t, weekdays);
  if (sp.periodKey == start) {
    // ورد من نسخة قديمة في نص فترته: نفس تقسيمته، واللي اتقرا قبل إعادة التقسيم يرجع سطر عليه صح.
    final from = sp.fromDay == null ? null : splitParseDay(sp.fromDay!);
    final cut = from ?? _dayOnly(since);
    days = [for (final d in days) if (!d.isBefore(cut)) d];
    final read = from != null ? sp.read : const <List<int>>[];
    var lines = _zip(days, splitSegments(q, sp.surahs, sp.unit, days.length, read));
    var pos = sp.pos.clamp(0, lines.length);
    var curDay = sp.curDay;
    if (read.isNotEmpty && from != null) {
      var d = DateTime(from.year, from.month, from.day - 1);
      if (d.isBefore(p.startOf(t))) d = p.startOf(t);
      final a = read.first, b = read.last;
      lines = [SplitLine(splitDayKey(d), SplitSegment(a[0], a[1], b[0], b[2])), ...lines];
      pos++;
      if (d == t) curDay ??= splitDayKey(t);
    }
    return SplitPlan(
      surahs: sp.surahs,
      unit: sp.unit,
      units: sp.units,
      periodKey: start,
      pos: pos,
      curDay: curDay,
      curFrom: sp.curFrom?.clamp(0, pos),
      lines: lines,
      nextSurahs: sp.nextSurahs,
      nextUnits: sp.nextUnits,
    );
  }
  // فترة جديدة: السور (بالتعديل اللي كان مستني) على كل أيام القراءة.
  final surahs = sp.nextSurahs ?? sp.surahs;
  final s = _dayOnly(since);
  days = [for (final d in days) if (!d.isBefore(s)) d];
  return SplitPlan(
    surahs: surahs,
    unit: sp.unit,
    units: sp.nextSurahs != null ? (sp.nextUnits ?? splitUnitCount(q, surahs, sp.unit)) : sp.units,
    periodKey: start,
    lines: _zip(days, splitSegments(q, surahs, sp.unit, days.length)),
  );
}

/// ورد مقسّم جديد: الفترة دي من النهارده لآخرها.
SplitPlan splitCreate(QuranData q, List<int> surahs, String unit, PersonalPeriod p, List<int> weekdays, DateTime today) {
  final t = _dayOnly(today);
  final sorted = {...surahs}.toList()..sort();
  final days = [for (final d in p.readingDays(t, weekdays)) if (!d.isBefore(t)) d];
  return SplitPlan(
    surahs: sorted,
    unit: unit,
    units: splitUnitCount(q, sorted, unit),
    periodKey: splitDayKey(p.startOf(t)),
    lines: _zip(days, splitSegments(q, sorted, unit, days.length)),
  );
}

/// تعديل سور الورد (إضافة أو شيل). [sp] لازم يكون جاهز ([splitEnsure]). [mode]:
/// 'rest'    اللي اتقرا يفضل زي ما هو، واللي ما اتقراش (بالسور الجديدة) يتقسّم على الأيام الباقية.
/// 'restart' الورد كله يتقسّم من الأول على الأيام الباقية، واللي اتقرا يتقري تاني.
/// 'next'    الفترة دي تكمّل زي ما هي، والتعديل يبدأ من الفترة الجاية.
/// السورة اللي اتشالت بتتشال خالص (حتى اللي اتقرا منها). السور دايمًا بترتيب المصحف.
SplitPlan splitEdit(
    QuranData q, SplitPlan sp, PersonalPeriod p, List<int> weekdays, DateTime today, List<int> newSurahs, String mode) {
  final t = _dayOnly(today);
  final sorted = {...newSurahs}.toList()..sort();
  final units = splitUnitCount(q, sorted, sp.unit);
  final lines = sp.lines ?? const <SplitLine>[];
  final same = sorted.length == sp.surahs.length && sorted.every(sp.surahs.contains);
  if (mode == 'next') {
    return SplitPlan(
      surahs: sp.surahs,
      unit: sp.unit,
      units: sp.units,
      periodKey: sp.periodKey,
      pos: sp.pos,
      curDay: sp.curDay,
      curFrom: sp.curFrom,
      lines: lines,
      nextSurahs: same ? null : sorted,
      nextUnits: same ? null : units,
    );
  }
  final pos = sp.pos.clamp(0, lines.length);
  final due = splitDueIndex(lines, t);
  if (mode == 'restart') {
    var days = [for (final d in p.readingDays(t, weekdays)) if (!d.isBefore(t)) d];
    if (days.isEmpty) days = [t];
    return SplitPlan(
      surahs: sorted,
      unit: sp.unit,
      units: units,
      periodKey: sp.periodKey,
      lines: _zip(days, splitSegments(q, sorted, sp.unit, days.length)),
    );
  }
  // 'rest': السطور المقروءة تفضل (من غير السور اللي اتشالت).
  final kept = <SplitLine>[];
  final read = <List<int>>[];
  for (var k = 0; k < pos; k++) {
    final ranges = [for (final r in segmentRanges(q, sp.surahs, lines[k].seg)) if (sorted.contains(r[0])) r];
    if (ranges.isEmpty) continue;
    read.addAll(ranges);
    kept.add(SplitLine(lines[k].day, SplitSegment(ranges.first[0], ranges.first[1], ranges.last[0], ranges.last[2])));
  }
  // نصيب النهارده خلص: الباقي من بكره. لسه: من النهارده.
  final doneToday = due >= 0 && pos > due;
  final from = doneToday ? DateTime(t.year, t.month, t.day + 1) : t;
  var days = [for (final d in p.readingDays(t, weekdays)) if (!d.isBefore(from)) d];
  final left = splitUnitCount(q, sorted, sp.unit, read);
  // مفيش أيام قراءة فاضلة في الفترة: الباقي كله سطر واحد النهارده.
  if (days.isEmpty && left > 0) days = [t];
  final rest = _zip(days, splitSegments(q, sorted, sp.unit, days.length, read));
  return SplitPlan(
    surahs: sorted,
    unit: sp.unit,
    units: units,
    periodKey: sp.periodKey,
    pos: kept.length,
    curDay: sp.curDay,
    curFrom: sp.curFrom?.clamp(0, kept.length),
    lines: [...kept, ...rest],
  );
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
