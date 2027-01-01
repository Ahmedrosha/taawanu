import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:taawanu/features/recap/recap_screen.dart';
import 'package:taawanu/l10n/ar_digits.dart';
import 'package:taawanu/l10n/gen/app_localizations.dart';
import 'package:taawanu/models/year_recap.dart';

const full = YearRecap(year: 2026, quarters: 112, wards: 11, onTime: 10, extras: 3, streak: 7, khatmas: 2, topWeekday: 5, topMonth: 12);
const little = YearRecap(year: 2026, quarters: 3);

/// خطوط حقيقية لو متاحة (بتتحدد في workflow الصور)، عشان الصور تبان زي التطبيق.
final _shots = Platform.environment['SHOTS_DIR'];

class _Delegate extends LocalizationsDelegate<AppLocalizations> {
  const _Delegate();
  @override
  bool isSupported(Locale l) => true;
  @override
  Future<AppLocalizations> load(Locale l) async => lookupLocalized(l);
  @override
  bool shouldReload(_) => false;
}

Widget _app(String lang, Widget home) => RepaintBoundary(
      key: const ValueKey('shot'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: Locale(lang),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: const [
          _Delegate(),
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: ThemeData(fontFamily: _shots == null ? null : 'Plex'),
        home: home,
      ),
    );

Future<void> _shoot(WidgetTester tester, String name) async {
  if (_shots == null) return;
  await tester.runAsync(() async {
    final b = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot')));
    final data = await (await b.toImage()).toByteData(format: ui.ImageByteFormat.png);
    File('$_shots/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    if (_shots == null) return;
    for (final (family, files) in [
      ('Plex', ['$_shots/Regular.ttf', '$_shots/Bold.ttf']),
      ('MaterialIcons', ['$_shots/MaterialIcons.otf']),
    ]) {
      final loader = FontLoader(family);
      for (final f in files) {
        loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
      }
      await loader.load();
    }
  });

  test('no data, no recap', () {
    expect(YearRecap.fromMap(null), isNull);
    expect(YearRecap.fromMap({'year': 2026, 'quarters': 0}), isNull);
    expect(YearRecap.fromMap({'year': 2026, 'quarters': 8, 'topMonth': 13})!.topMonth, isNull);
  });

  test('home card only in January, for the year that just ended', () {
    expect(full.showOnHome(DateTime(2027, 1, 31, 23)), isTrue);
    expect(full.showOnHome(DateTime(2027, 2)), isFalse);
    expect(full.showOnHome(DateTime(2028, 1, 5)), isFalse);
  });

  test('a slide with no data is left out', () {
    final ar = lookupLocalized(const Locale('ar'));
    final all = recapSlides(ar, 'ar', full);
    expect(all.map((s) => s.big), ['٢٠٢٦', '١٤ جزء', '١١ ورد', '٣ أوراد', '٧ دورات', 'الجمعة', 'ختمتين']);
    expect(all[1].sub, 'يعني حوالي نص ختمة');
    expect(all[5].sub, 'وأكتر شهر قريت فيه ديسمبر');
    final few = recapSlides(ar, 'ar', little);
    expect(few.map((s) => s.big), ['٢٠٢٦', '٣ أرباع']);
    expect(few.last.sub, isNull);
  });

  testWidgets('stories: taps move both ways, the last one has share and save', (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app('ar', const RecapScreen(recap: full)));
    await tester.pump();
    expect(find.text('٢٠٢٦'), findsOneWidget);
    // عربي: التقدّم من الشمال، والرجوع من اليمين.
    await tester.tapAt(const Offset(40, 400));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('١٤ جزء'), findsOneWidget);
    await _shoot(tester, 'ar_juz');
    await tester.tapAt(const Offset(340, 400));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('٢٠٢٦'), findsOneWidget);
    await _shoot(tester, 'ar_intro');
    // بتمشي لوحدها.
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('١٤ جزء'), findsOneWidget);
    for (var i = 0; i < 6; i++) {
      await tester.tapAt(const Offset(40, 400));
      await tester.pump(const Duration(milliseconds: 50));
      if (i == 0) await _shoot(tester, 'ar_wards');
      if (i == 3) await _shoot(tester, 'ar_day');
    }
    expect(find.byType(RecapPoster), findsOneWidget);
    expect(find.text('مشاركة'), findsOneWidget);
    expect(find.text('حفظ في الصور'), findsOneWidget);
    await _shoot(tester, 'ar_summary');
    // الأخيرة بتفضل واقفة.
    await tester.pump(const Duration(seconds: 20));
    expect(find.byType(RecapPoster), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('small phone, English, and little data fit without overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 560);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final (lang, r, x) in [('en', full, 300.0), ('ar', little, 20.0)]) {
      await tester.pumpWidget(_app(lang, RecapScreen(key: ValueKey(lang), recap: r)));
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await tester.tapAt(Offset(x, 250));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(RecapPoster), findsOneWidget);
      await _shoot(tester, '${lang}_small_summary');
      expect(tester.takeException(), isNull);
    }
  });
}
