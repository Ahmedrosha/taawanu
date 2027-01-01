/// ملخص قراءة سنة (بيتحسب على السيرفر من أوراد المجموعات، ولصاحبه بس).
class YearRecap {
  const YearRecap({
    required this.year,
    required this.quarters,
    this.wards = 0,
    this.onTime = 0,
    this.extras = 0,
    this.streak = 0,
    this.khatmas = 0,
    this.topWeekday,
    this.topMonth,
  });

  final int year, quarters, wards, onTime, extras, streak, khatmas;

  /// ١ = الاثنين … ٧ = الأحد، أو null لو القراءات قليلة.
  final int? topWeekday;
  final int? topMonth;

  /// null لو مفيش قراءة (أو البيانات ناقصة): الملخص ما يظهرش.
  static YearRecap? fromMap(Map<String, dynamic>? d) {
    int i(String k) => (d?[k] as num?)?.toInt() ?? 0;
    int? within(String k, int max) {
      final v = i(k);
      return v >= 1 && v <= max ? v : null;
    }

    if (i('year') <= 0 || i('quarters') <= 0) return null;
    return YearRecap(
      year: i('year'),
      quarters: i('quarters'),
      wards: i('wards'),
      onTime: i('onTime'),
      extras: i('extras'),
      streak: i('streak'),
      khatmas: i('khatmas'),
      topWeekday: within('topWeekday', 7),
      topMonth: within('topMonth', 12),
    );
  }

  /// كارت الرئيسية: في يناير، للسنة اللي لسه خلصانة.
  bool showOnHome(DateTime now) => now.month == 1 && year == now.year - 1;

  /// أقرب وصف للقراءة من ختمة (٢٤٠ ربع)، أو null لو أقل من كده أو أكتر من ختمة.
  String? get khatmaPart {
    final k = quarters / 240;
    if (k < 0.2 || k > 1.1) return null;
    if (k < 0.29) return 'quarter';
    if (k < 0.42) return 'third';
    if (k < 0.58) return 'half';
    if (k < 0.71) return 'twoThirds';
    if (k < 0.88) return 'threeQuarters';
    return 'one';
  }
}
