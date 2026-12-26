import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/gen/app_localizations.dart';
import 'prefs.dart';

class Ayah {
  const Ayah({required this.surah, required this.number, required this.text});

  final int surah; // ١–١١٤
  final int number;
  final String text;
}

/// نص المصحف وحدود الأرباع (من ملف assets/quran/quran.json).
class QuranData {
  QuranData._(this.basmala, this.surahNamesAr, this.surahNamesEn, this._quarters, this._surahs,
      {this.numbersInText = false, List<List<List<int>>>? tajweed}) : _tajweed = tajweed;

  /// للاختبارات بس: مصحف صغير (نص كل آية، وبدايات الأرباع).
  @visibleForTesting
  factory QuranData.forTest(List<List<String>> surahs, {List<List<int>> quarters = const [[1, 1]]}) => QuranData._(
        '',
        [for (var i = 1; i <= surahs.length; i++) 'سورة $i'],
        [for (var i = 1; i <= surahs.length; i++) 'Surah $i'],
        quarters,
        surahs,
      );

  /// أحكام التجويد لكل آية: [نوع، بداية، نهاية، ...] على نص التنزيل (لما التجويد الملون مختار).
  final List<List<List<int>>>? _tajweed;

  List<int>? tajweedOf(int surah, int ayah) => _tajweed?[surah - 1][ayah - 1];

  /// نص مصحف المدينة فيه علامة رقم الآية جوه النص نفسه.
  final bool numbersInText;

  final String basmala;
  final List<String> surahNamesAr;
  final List<String> surahNamesEn;
  final List<List<int>> _quarters; // بداية كل ربع: [سورة، آية]
  final List<List<String>> _surahs;

  /// نفس البيانات بنص مصحف المدينة (مجمع الملك فهد). رقم الآية جزء من النص.
  QuranData _withText(String basmala, List<List<String>> surahs) =>
      QuranData._(basmala, surahNamesAr, surahNamesEn, _quarters, surahs, numbersInText: true);

  /// نفس البيانات بنص التنزيل وأحكام التجويد عليه.
  QuranData _withTajweed(String basmala, List<List<String>> surahs, List<List<List<int>>> tajweed) =>
      QuranData._(basmala, surahNamesAr, surahNamesEn, _quarters, surahs, tajweed: tajweed);

  static (String, List<List<String>>, List<List<List<int>>>) _parseTajweed(String raw) {
    final d = jsonDecode(raw) as Map<String, dynamic>;
    final surahs = d['surahs'] as List;
    return (
      d['basmala'] as String,
      [for (final s in surahs) [for (final a in s as List) (a as List)[0] as String]],
      [for (final s in surahs) [for (final a in s as List) List<int>.from((a as List)[1] as List)]],
    );
  }

  static (String, List<List<String>>) _parseMadinah(String raw) {
    final d = jsonDecode(raw) as Map<String, dynamic>;
    return (
      d['basmala'] as String,
      [for (final s in d['surahs'] as List) List<String>.from(s as List)],
    );
  }

  static QuranData _parse(String raw) {
    final d = jsonDecode(raw) as Map<String, dynamic>;
    return QuranData._(
      d['basmala'] as String,
      List<String>.from(d['surahNamesAr'] as List),
      List<String>.from(d['surahNamesEn'] as List),
      [for (final q in d['quarters'] as List) List<int>.from(q as List)],
      [for (final s in d['surahs'] as List) List<String>.from(s as List)],
    );
  }

  int ayahCount(int surah) => _surahs[surah - 1].length;

  String ayahText(int surah, int ayah) => _surahs[surah - 1][ayah - 1];

  String surahName(int surah, String locale) =>
      locale == 'en' ? surahNamesEn[surah - 1] : surahNamesAr[surah - 1];

  /// أول آية في الربع (١–٢٤٠).
  (int, int) quarterStart(int quarter) => (_quarters[quarter - 1][0], _quarters[quarter - 1][1]);

  /// آخر آية في الربع.
  (int, int) quarterEnd(int quarter) {
    if (quarter >= 240) return (114, ayahCount(114));
    final (s, a) = quarterStart(quarter + 1);
    if (a > 1) return (s, a - 1);
    return (s - 1, ayahCount(s - 1));
  }

  /// الربع اللي فيه الآية دي (١–٢٤٠).
  int quarterOf(int surah, int ayah) {
    var lo = 1, hi = 240;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      final q = _quarters[mid - 1];
      if (q[0] < surah || (q[0] == surah && q[1] <= ayah)) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// كل آيات الربع بالترتيب.
  List<Ayah> ayahsOfQuarter(int quarter) {
    final (s1, a1) = quarterStart(quarter);
    final (s2, a2) = quarterEnd(quarter);
    final out = <Ayah>[];
    for (var s = s1; s <= s2; s++) {
      final from = s == s1 ? a1 : 1;
      final to = s == s2 ? a2 : ayahCount(s);
      for (var a = from; a <= to; a++) {
        out.add(Ayah(surah: s, number: a, text: _surahs[s - 1][a - 1]));
      }
    }
    return out;
  }
}

class QuranRepository {
  QuranRepository._();
  static final QuranRepository instance = QuranRepository._();

  Future<QuranData>? _loading;

  Future<QuranData>? _loadingMadinah;

  /// بيتحمّل مرة واحدة، وبيتفك في خيط منفصل عشان الواجهة متقفش.
  Future<QuranData> load() => _loading ??= () async {
        final raw = await rootBundle.loadString('assets/quran/quran.json');
        return compute(QuranData._parse, raw);
      }();

  /// نص مصحف المدينة (لخط مجمع الملك فهد)، بنفس حدود الأرباع.
  Future<QuranData> loadMadinah() => _loadingMadinah ??= () async {
        final base = await load();
        final raw = await rootBundle.loadString('assets/quran/madinah.json');
        final (basmala, surahs) = await compute(QuranData._parseMadinah, raw);
        return base._withText(basmala, surahs);
      }();

  Future<QuranData>? _loadingTajweed;

  /// نص التنزيل بأحكام التجويد (للنص المتصل الملون).
  Future<QuranData> loadTajweed() => _loadingTajweed ??= () async {
        final base = await load();
        final raw = await rootBundle.loadString('assets/quran/tajweed.json');
        final (basmala, surahs, tj) = await compute(QuranData._parseTajweed, raw);
        return base._withTajweed(basmala, surahs, tj);
      }();

  /// حسب الخط المختار (والتجويد الملون في النص المتصل).
  Future<QuranData> loadFor(String font, {bool? tajweed}) {
    if (tajweed ?? Prefs.instance.textTajweed) return loadTajweed();
    return font == madinahFont ? loadMadinah() : load();
  }
}

/// اسم خط مصحف المدينة في الإعدادات وفي pubspec.
const madinahFont = 'KFGQPC Hafs';

/// وصف مدى الأرباع: الجزء ٧، الحزب ١٣، الأرباع ٣–٥…
String rangeLabel(AppLocalizations t, int from, int to) {
  final count = to - from + 1;
  if ((from - 1) % 8 == 0 && count % 8 == 0) {
    final a = (from - 1) ~/ 8 + 1;
    final b = to ~/ 8;
    return a == b ? t.juzLabel(a) : t.juzRange(a, b);
  }
  if ((from - 1) % 4 == 0 && count % 4 == 0) {
    final a = (from - 1) ~/ 4 + 1;
    final b = to ~/ 4;
    return a == b ? t.hizbLabel(a) : t.hizbRange(a, b);
  }
  return count == 1 ? t.quarterLabel(from) : t.quarterRange(from, to);
}

/// "من البقرة ١ لحد البقرة ١٤١".
String rangeAyahs(AppLocalizations t, QuranData q, String locale, int from, int to) {
  final (s1, a1) = q.quarterStart(from);
  final (s2, a2) = q.quarterEnd(to);
  String clean(String name) => name.replaceFirst(RegExp(r'^(سُوْرَةُ|سورة)\s*'), '');
  return t.fromTo('${clean(q.surahName(s1, locale))} $a1', '${clean(q.surahName(s2, locale))} $a2');
}
