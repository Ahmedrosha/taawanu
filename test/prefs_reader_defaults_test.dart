import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taawanu/services/prefs.dart';

void main() {
  test('new install: continuous text, Madinah font, tajweed off', () async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.init();
    expect(Prefs.instance.readerView, 'text');
    expect(Prefs.instance.readerFont, 'KFGQPC Hafs');
    expect(Prefs.instance.textTajweed, false);
  });

  test('existing install that never chose keeps pages and Amiri Quran', () async {
    SharedPreferences.setMockInitialValues({'themeMode': 'dark'});
    await Prefs.init();
    expect(Prefs.instance.readerView, 'pages');
    expect(Prefs.instance.readerFont, 'Amiri Quran');
  });

  test('existing choices are untouched', () async {
    SharedPreferences.setMockInitialValues({'readerView': 'text', 'readerFont': 'Amiri'});
    await Prefs.init();
    expect(Prefs.instance.readerView, 'text');
    expect(Prefs.instance.readerFont, 'Amiri');
  });
}
