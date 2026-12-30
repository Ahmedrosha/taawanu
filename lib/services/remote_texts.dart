import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// نصوص الواجهة اللي بتتغيّر من السيرفر من غير نسخة جديدة.
///
/// النصوص الأصلية جوه التطبيق هي الأساس والاحتياطي. الملف `site/texts.json` (على taawanu.app)
/// فيه النصوص اللي عايزين نغيّرها بس: {"ar": {"key": "نص"}, "en": {"key": "text"}}.
/// التطبيق بيقراه لما يفتح ويحفظه، فالتغيير بيبان من تاني فتحة، وبيشتغل من غير نت.
/// للنصوص الثابتة بس (من غير أرقام أو متغيرات). القرآن والأذكار مش من هنا.
class RemoteTexts {
  RemoteTexts._();

  static const _url = 'https://taawanu.app/texts.json';
  static const _prefsKey = 'remoteTexts';

  /// حماية: نص أطول من كده ما يتقبلش (غلطة في الملف ما تبوّظش شاشة).
  static const maxLength = 400;

  static Map<String, Map<String, String>> _data = const {};

  /// النص المتغيّر لـ[key] بلغة [locale]، أو null لو مفيش (يتعرض الأصلي).
  static String? of(String locale, String key) => _data[locale.startsWith('ar') ? 'ar' : 'en']?[key];

  /// بيقبل الشكل الصح بس، وأي حاجة غلط بتتشال (مش بتوقّع التطبيق).
  static Map<String, Map<String, String>> parse(String body) {
    try {
      final d = jsonDecode(body);
      if (d is! Map) return const {};
      return {
        for (final lang in const ['ar', 'en'])
          if (d[lang] is Map)
            lang: {
              for (final e in (d[lang] as Map).entries)
                if (e.key is String && e.value is String && (e.value as String).trim().isNotEmpty && (e.value as String).length <= maxLength)
                  e.key as String: e.value as String,
            },
      };
    } catch (_) {
      return const {};
    }
  }

  @visibleForTesting
  static void setForTest(Map<String, Map<String, String>> d) => _data = d;

  /// عند فتح التطبيق: نحمّل المحفوظ على طول، ونجيب الجديد في الخلفية.
  static Future<void> init() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getString(_prefsKey);
    if (saved != null) _data = parse(saved);
    unawaited(_refresh(p));
  }

  static Future<void> _refresh(SharedPreferences p) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final res = await (await client.getUrl(Uri.parse(_url))).close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return;
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 12));
      if (body.length > 200000) return;
      final d = jsonDecode(body);
      if (d is! Map) return; // ملف بايظ: نسيب المحفوظ زي ما هو
      _data = parse(body);
      await p.setString(_prefsKey, body);
    } catch (e) {
      debugPrint('remote texts: $e');
    } finally {
      client.close(force: true);
    }
  }
}
