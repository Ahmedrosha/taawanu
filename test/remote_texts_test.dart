import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taawanu/l10n/ar_digits.dart';
import 'package:taawanu/services/remote_texts.dart';

void main() {
  tearDown(() => RemoteTexts.setForTest(const {}));

  test('no server text: the built-in text is shown', () {
    final ar = lookupLocalized(const Locale('ar'));
    expect(ar.donePortionsTitle, 'الأوراد المكتملة في هذه الدورة');
    expect(ar.donePortionsN(3), 'الأوراد المكتملة (٣)');
  });

  test('server text replaces fixed texts and fills {placeholders}, per language', () {
    RemoteTexts.setForTest(RemoteTexts.parse(
      '{"ar": {"donePortionsTitle": "عنوان جديد", "donePortionsN": "إضافية مكتملة ({n})"}, "en": {"donePortionsTitle": "New title"}}',
    ));
    final ar = lookupLocalized(const Locale('ar'));
    final en = lookupLocalized(const Locale('en'));
    expect(ar.donePortionsTitle, 'عنوان جديد');
    // الأرقام العربي لسه بتتطبّق على النص الجديد.
    expect(ar.donePortionsN(12), 'إضافية مكتملة (١٢)');
    expect(en.donePortionsTitle, 'New title');
    expect(en.donePortionsN(2), 'Completed (2)');
  });

  test('a broken or odd file is ignored, never crashes', () {
    expect(RemoteTexts.parse('not json'), isEmpty);
    expect(RemoteTexts.parse('[1,2]'), isEmpty);
    final d = RemoteTexts.parse('{"ar": {"a": 5, "b": "", "c": "ok", "d": "${'x' * 500}"}, "fr": {"a": "x"}}');
    expect(d, {
      'ar': {'c': 'ok'},
    });
  });
}
