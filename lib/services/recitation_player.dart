import 'dart:async';
import 'dart:io';

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import 'prefs.dart';

/// قارئ: تلاوة آية بآية من EveryAyah، أو ملف لكل سورة مع توقيت كل آية.
class Reciter {
  const Reciter(this.id, this.nameAr, this.nameEn, this.folder,
      {this.style = ReciterStyle.murattal, this.lowQuality = false, this.surahBase, this.source});

  final String id;
  final String nameAr;
  final String nameEn;

  /// اسم المجلد على everyayah.com/data/
  final String folder;

  final ReciterStyle style;

  /// تسجيل بجودة أقل (أقل من 64kbps).
  final bool lowQuality;

  /// تلاوة ملف لكل سورة (BASE/001.m4a)، وتوقيت الآيات في assets/timings/[id].json.
  /// بتتشغل متصلة من غير تقطيع (قطعة واحدة لكل سورة جوه الورد)، والتوقيت للتنوير بس.
  final String? surahBase;

  bool get bySurah => surahBase != null;

  /// مصدر التسجيل اللي بنذكره تحت اسم القارئ (للتلاوات اللي مش من EveryAyah).
  final String? source;
}

enum ReciterStyle { murattal, mujawwad, teaching, hadr }

/// تشغيل التلاوة آية آية: الآية الحالية، والتكرار، وتحميل الورد للتشغيل من غير نت.
class RecitationPlayer extends ChangeNotifier {
  RecitationPlayer._() {
    _player.currentIndexStream.listen((_) => notifyListeners());
    // التلاوة المتصلة: الآية بتتغير من غير ما العنصر يتغير، فبنتابع الموضع.
    _player.positionStream.listen((_) {
      if (_segs.isEmpty) return;
      final key = _locate();
      if (key?.$1 != _lastKey?.$1 || key?.$2 != _lastKey?.$2) {
        _lastKey = key;
        notifyListeners();
      }
    });
    // مدة الآية بتتعرف بعد ما تتحمّل (النص المتصل بيتحرك على قدها).
    _player.durationStream.listen((_) => notifyListeners());
    _player.playerStateStream.listen((s) {
      // وصلت آخر الربع: بتستنى لحد ما يسجّل الربع، وبعدها القارئ بيكمّل الربع اللي بعده.
      if (s.processingState == ProcessingState.completed && _active && !_waiting) {
        _waiting = true;
        _player.pause();
      }
      notifyListeners();
    });
  }

  static final RecitationPlayer instance = RecitationPlayer._();

  static const _base = 'https://everyayah.com/data';

  static const reciters = [
    Reciter('alafasy', 'مشاري العفاسي', 'Mishary Alafasy', 'Alafasy_128kbps'),
    Reciter('husary', 'محمود خليل الحصري', 'Mahmoud Al-Husary', 'Husary_128kbps'),
    Reciter('minshawi', 'محمد صديق المنشاوي', 'Mohamed Al-Minshawi', 'Minshawy_Murattal_128kbps'),
    Reciter('abdulbasit', 'عبد الباسط عبد الصمد', 'Abdul Basit', 'Abdul_Basit_Murattal_192kbps'),
    Reciter('sudais', 'عبد الرحمن السديس', 'Abdurrahman As-Sudais', 'Abdurrahmaan_As-Sudais_64kbps'),
    Reciter('shuraym', 'سعود الشريم', 'Saud Ash-Shuraym', 'Saood_ash-Shuraym_128kbps'),
    Reciter('muaiqly', 'ماهر المعيقلي', 'Maher Al-Muaiqly', 'MaherAlMuaiqly128kbps'),
    Reciter('hudhaify', 'علي الحذيفي', 'Ali Al-Hudhaify', 'Hudhaify_128kbps'),
    // اتأكدنا إن أول وآخر آية في كل سورة موجودين لكل واحد (tools/check_reciters.py).
    Reciter('dussary', 'ياسر الدوسري', 'Yasser Ad-Dussary', 'Yasser_Ad-Dussary_128kbps'),
    Reciter('qatami', 'ناصر القطامي', 'Nasser Al-Qatami', 'Nasser_Alqatami_128kbps'),
    Reciter('shatri', 'أبو بكر الشاطري', 'Abu Bakr Ash-Shatri', 'Abu_Bakr_Ash-Shaatree_128kbps'),
    Reciter('ayyoub', 'محمد أيوب', 'Muhammad Ayyoub', 'Muhammad_Ayyoub_128kbps'),
    Reciter('jibreel', 'محمد جبريل', 'Muhammad Jibreel', 'Muhammad_Jibreel_128kbps'),
    Reciter('ajamy', 'أحمد العجمي', 'Ahmed Al-Ajamy', 'Ahmed_ibn_Ali_al-Ajamy_128kbps_ketaballah.net'),
    Reciter('basfar', 'عبدالله بصفر', 'Abdullah Basfar', 'Abdullah_Basfar_192kbps'),
    Reciter('rifai', 'هاني الرفاعي', 'Hani Ar-Rifai', 'Hani_Rifai_192kbps'),
    Reciter('bukhatir', 'صلاح بوخاطر', 'Salah Bukhatir', 'Salaah_AbdulRahman_Bukhatir_128kbps'),
    Reciter('juhany', 'عبدالله الجهني', 'Abdullah Al-Juhany', 'Abdullaah_3awwaad_Al-Juhaynee_128kbps'),
    Reciter('qahtani', 'خالد القحطاني', 'Khalid Al-Qahtani', 'Khaalid_Abdullaah_al-Qahtaanee_192kbps'),
    Reciter('qasim', 'محسن القاسم', 'Muhsin Al-Qasim', 'Muhsin_Al_Qasim_192kbps'),
    Reciter('tablawi', 'محمد محمود الطبلاوي', 'Mohammad At-Tablawi', 'Mohammad_al_Tablaway_128kbps'),
    Reciter('ghamdi', 'سعد الغامدي', 'Saad Al-Ghamdi', 'Ghamadi_40kbps', lowQuality: true),
    Reciter('abbad', 'فارس عباد', 'Fares Abbad', 'Fares_Abbad_64kbps'),
    Reciter('alijaber', 'علي جابر', 'Ali Jaber', 'Ali_Jaber_64kbps'),
    Reciter('banna', 'محمود علي البنا', 'Mahmoud Ali Al-Banna', 'mahmoud_ali_al_banna_32kbps', lowQuality: true),
    Reciter('akhdar', 'إبراهيم الأخضر', 'Ibrahim Al-Akhdar', 'Ibrahim_Akhdar_32kbps', lowQuality: true),
    Reciter('husary_mujawwad', 'محمود خليل الحصري', 'Mahmoud Al-Husary', 'Husary_128kbps_Mujawwad', style: ReciterStyle.mujawwad),
    Reciter('minshawi_mujawwad', 'محمد صديق المنشاوي', 'Mohamed Al-Minshawi', 'Minshawy_Mujawwad_192kbps', style: ReciterStyle.mujawwad),
    Reciter('abdulbasit_mujawwad', 'عبد الباسط عبد الصمد', 'Abdul Basit', 'Abdul_Basit_Mujawwad_128kbps', style: ReciterStyle.mujawwad),
    Reciter('husary_muallim', 'الحصري المعلّم', 'Al-Husary (teaching)', 'Husary_Muallim_128kbps', style: ReciterStyle.teaching),
    // حدر: ملف لكل سورة بتوقيت الآيات، وبيشتغل متصل.
    Reciter('deban_hadr', 'أحمد ديبان', 'Ahmed Deban', 'deban_hadr',
        style: ReciterStyle.hadr, surahBase: 'https://taawanu.app/audio/deban_hadr', source: 'youtube.com/@Ahmed24deban'),
  ];

  static Reciter reciterById(String id) => reciters.firstWhere((r) => r.id == id, orElse: () => reciters.first);

  final _player = AudioPlayer();

  /// كل عنصر في قايمة التشغيل: (سورة، آية). الآية ٠ = البسملة قبل أول السورة.
  List<(int, int)> _items = const [];

  /// التلاوة المتصلة (حدر): لكل عنصر في قايمة التشغيل: السورة، وبداية القطعة في الملف،
  /// والآيات اللي جواها بتوقيتها في الملف (الآية ٠ = البسملة). فاضية لباقي القرّاء.
  List<_Seg> _segs = const [];
  (int, _SegAyah)? _lastKey;

  /// العنصر الحالي، والآية اللي بتتقري جواه دلوقتي (في التلاوة المتصلة).
  (int, _SegAyah)? _locate() {
    final i = _player.currentIndex;
    if (!_active || i == null || i >= _segs.length) return null;
    final seg = _segs[i];
    final at = seg.clipStart + _player.position.inMilliseconds;
    var cur = seg.ayahs.first;
    for (final x in seg.ayahs) {
      if (x.start <= at) {
        cur = x;
      } else {
        break;
      }
    }
    return (i, cur);
  }
  bool _active = false;

  Reciter get reciter => reciterById(Prefs.instance.reciterId);

  /// عدد مرات تكرار كل آية (٠ = لحد ما يوقّف).
  int get repeat => Prefs.instance.recitationRepeat;

  bool get active => _active;

  /// سرعات الاستماع: كل ضغطة على الزرار بتنقل للي بعدها، وبعد ٢ ترجع لعادي.
  static const speeds = [1.0, 1.25, 1.5, 1.75, 2.0];
  double get speed => Prefs.instance.recitationSpeed;

  Future<void> cycleSpeed() async {
    final i = speeds.indexOf(speed);
    final next = speeds[(i + 1) % speeds.length];
    await Prefs.instance.setRecitationSpeed(next);
    await _player.setSpeed(next);
    notifyListeners();
  }

  /// التلاوة وصلت آخر الربع ومستنية تسجيله عشان تكمّل.
  bool get waiting => _waiting;
  bool _waiting = false;
  bool get playing => _player.playing;

  /// موضع الصوت في الآية الحالية، ومدتها (لو اتعرفت).
  Duration get position {
    final k = _segs.isEmpty ? null : _locate();
    if (k == null) return _player.position;
    final p = _segs[k.$1].clipStart + _player.position.inMilliseconds - k.$2.start;
    return Duration(milliseconds: p < 0 ? 0 : p);
  }

  Duration? get duration {
    final k = _segs.isEmpty ? null : _locate();
    if (k == null) return _player.duration;
    return Duration(milliseconds: k.$2.end - k.$2.start);
  }

  /// بيقرا البسملة دلوقتي (قبل أول آية في السورة).
  bool get onBasmala {
    if (_segs.isNotEmpty) return _locate()?.$2.ayah == 0;
    final i = _player.currentIndex;
    return _active && i != null && i < _items.length && _items[i].$2 == 0;
  }

  /// رقم العنصر الحالي في قايمة التشغيل (البسملة والتكرار عناصر لوحدها).
  int? get index => _active ? _player.currentIndex : null;

  /// الوقت الباقي من الآية الحالية (null لو مدتها لسه مش معروفة).
  Duration? get remaining {
    final d = duration;
    if (!_active || d == null) return null;
    final left = (d - position) * (1 / speed);
    return left.isNegative ? Duration.zero : left;
  }

  /// الآية اللي بتتقري دلوقتي (البسملة بتتحسب على أول آية في السورة).
  (int, int)? get current {
    if (_segs.isNotEmpty) {
      final k = _locate();
      if (k == null) return null;
      final a = k.$2.ayah;
      return (_segs[k.$1].surah, a == 0 ? 1 : a);
    }
    final i = _player.currentIndex;
    if (!_active || i == null || i >= _items.length) return null;
    final (s, a) = _items[i];
    return (s, a == 0 ? 1 : a);
  }

  String _file(int s, int a) => '${s.toString().padLeft(3, '0')}${a.toString().padLeft(3, '0')}.mp3';

  /// مساحة التلاوات المتحمّلة لكل قارئ (بالبايت)، للقرّاء اللي ليهم ملفات بس.
  Future<Map<Reciter, int>> downloadedSizes() async {
    final out = <Reciter, int>{};
    for (final r in reciters) {
      final d = await _dir(r);
      if (!await d.exists()) continue;
      var n = 0;
      await for (final f in d.list(recursive: true)) {
        if (f is File) n += await f.length();
      }
      if (n > 0) out[r] = n;
    }
    return out;
  }

  /// مسح تلاوات قارئ (لو بيتسمع دلوقتي، بيقف الأول).
  Future<void> deleteDownloads(Reciter r) async {
    if (_active && reciter.id == r.id) await stop();
    final d = await _dir(r);
    if (await d.exists()) await d.delete(recursive: true);
    _dlCache.clear();
    notifyListeners();
  }

  /// ملف السورة كله (للقرّاء اللي تلاوتهم ملف لكل سورة).
  String _surahFile(int s) => 'surah_${s.toString().padLeft(3, '0')}.m4a';
  String _surahUrl(Reciter r, int s) => '${r.surahBase}/${s.toString().padLeft(3, '0')}.m4a';

  /// توقيت الآيات: سورة ← آية ← (بداية، نهاية) بالمللي ثانية. الآية ٠ = البسملة.
  final _timings = <String, Map<int, Map<int, (int, int)>>>{};

  Future<Map<int, Map<int, (int, int)>>> _timingsOf(Reciter r) async {
    final cached = _timings[r.id];
    if (cached != null) return cached;
    final raw = jsonDecode(await rootBundle.loadString('assets/timings/${r.id}.json')) as Map<String, dynamic>;
    final out = <int, Map<int, (int, int)>>{};
    raw.forEach((k, v) {
      out[int.parse(k)] = {for (final row in (v as List)) (row[0] as num).toInt(): ((row[1] as num).toInt(), (row[2] as num).toInt())};
    });
    return _timings[r.id] = out;
  }

  Future<Directory> _dir(Reciter r) async =>
      Directory('${(await getApplicationSupportDirectory()).path}/audio/${r.folder}');

  /// بيشغّل الآيات دي بالترتيب (لحد آخر الربع اللي عليه، القارئ هو اللي بيحدد).
  Future<void> play(List<(int, int)> ayahs, {required String Function(int surah, int ayah) title}) async {
    if (ayahs.isEmpty) return;
    final (items, sources, segs) = await _build(ayahs, title);
    _items = items;
    _segs = segs;
    _lastKey = null;
    _active = true;
    _waiting = false;
    // التلاوة المتصلة مفيهاش تكرار آية: "لحد ما يوقّف" = الورد كله من الأول.
    await _player.setLoopMode(repeat == 0 ? (segs.isEmpty ? LoopMode.one : LoopMode.all) : LoopMode.off);
    await _player.setSpeed(speed);
    await _player.setAudioSources(sources, initialIndex: 0, initialPosition: Duration.zero);
    notifyListeners();
    unawaited(_player.play());
  }

  /// بيزوّد آيات على قايمة التشغيل من غير ما يقطعها (لما ربع جديد يتفتح).
  /// لو التلاوة كانت واقفة مستنية آخر الربع، بتكمّل من أول الآيات الجديدة.
  Future<void> extend(List<(int, int)> ayahs, {required String Function(int surah, int ayah) title}) async {
    if (!_active || ayahs.isEmpty) return;
    final (items, sources, segs) = await _build(ayahs, title);
    final firstNew = _items.length;
    _items = [..._items, ...items];
    if (segs.isNotEmpty) _segs = [..._segs, ...segs];
    await _player.addAudioSources(sources);
    if (_waiting) {
      _waiting = false;
      await _player.seek(Duration.zero, index: firstNew);
      unawaited(_player.play());
    }
    notifyListeners();
  }

  Future<(List<(int, int)>, List<AudioSource>, List<_Seg>)> _build(List<(int, int)> ayahs, String Function(int, int) title) async {
    final r = reciter;
    final dir = await _dir(r);
    final times = repeat == 0 ? 1 : repeat;
    final items = <(int, int)>[];
    final sources = <AudioSource>[];
    if (r.bySurah) {
      // قطعة واحدة متصلة لكل سورة: من أول آية مطلوبة (أو البسملة قبلها) لآخر آية.
      final timing = await _timingsOf(r);
      final segs = <_Seg>[];
      var k = 0;
      while (k < ayahs.length) {
        final s = ayahs[k].$1;
        final t = timing[s] ?? const <int, (int, int)>{};
        final parts = <_SegAyah>[];
        while (k < ayahs.length && ayahs[k].$1 == s) {
          final a = ayahs[k].$2;
          final seg = t[a];
          if (seg != null) {
            if (parts.isEmpty && a == 1 && s != 1 && s != 9) {
              final b = t[0];
              if (b != null) parts.add(_SegAyah(0, b.$1, b.$2));
            }
            parts.add(_SegAyah(a, seg.$1, seg.$2));
          }
          k++;
        }
        if (parts.isEmpty) continue;
        final seg = _Seg(s, parts.first.start, parts);
        segs.add(seg);
        items.add((s, parts.first.ayah));
        sources.add(await _clip(dir, r, s, (parts.first.start, parts.last.end)));
      }
      return (items, sources, segs);
    }
    for (final (s, a) in ayahs) {
      // البسملة قبل أول آية في كل سورة (غير الفاتحة والتوبة).
      final withBasmala = a == 1 && s != 1 && s != 9;
      for (var k = 0; k < times; k++) {
        if (withBasmala && k == 0) {
          items.add((s, 0));
          sources.add(await _source(dir, r, 1, 1, title(s, 1)));
        }
        items.add((s, a));
        sources.add(await _source(dir, r, s, a, title(s, a)));
      }
    }
    return (items, sources, const <_Seg>[]);
  }

  Future<AudioSource> _source(Directory dir, Reciter r, int s, int a, String title) async {
    final name = _file(s, a);
    final local = File('${dir.path}/$name');
    if (await local.exists()) return AudioSource.file(local.path);
    return AudioSource.uri(Uri.parse('$_base/${r.folder}/$name'));
  }

  /// آية من ملف السورة: نفس الملف (متحمّل أو من النت)، من بدايتها لنهايتها.
  Future<AudioSource> _clip(Directory dir, Reciter r, int s, (int, int) seg) async {
    final local = File('${dir.path}/${_surahFile(s)}');
    // M4A فيه فهرس، فالقفز لأول الآية دقيق وفوري (في MP3 كان تقريبي أو بطيء).
    final child = await local.exists() ? AudioSource.file(local.path) : AudioSource.uri(Uri.parse(_surahUrl(r, s)));
    return ClippingAudioSource(child: child, start: Duration(milliseconds: seg.$1), end: Duration(milliseconds: seg.$2));
  }

  Future<void> pause() => _player.pause();
  Future<void> resume() => _player.play();

  Future<void> stop() async {
    _active = false;
    _segs = const [];
    _waiting = false;
    await _player.stop();
    notifyListeners();
  }

  Future<void> next() async {
    final k = _segs.isEmpty ? null : _locate();
    if (k != null) {
      // التلاوة المتصلة: أول الآية اللي بعدها في نفس القطعة.
      final seg = _segs[k.$1];
      final i = seg.ayahs.indexOf(k.$2);
      if (i + 1 < seg.ayahs.length) {
        await _player.seek(Duration(milliseconds: seg.ayahs[i + 1].start - seg.clipStart));
        return;
      }
    }
    if (_player.hasNext) await _player.seekToNext();
  }

  Future<void> previous() async {
    final k = _segs.isEmpty ? null : _locate();
    if (k != null) {
      // في أول الآية (أقل من ثانية ونص): الآية اللي قبلها، وإلا أول الآية دي.
      final seg = _segs[k.$1];
      final i = seg.ayahs.indexOf(k.$2);
      final into = seg.clipStart + _player.position.inMilliseconds - k.$2.start;
      final target = into > 1500 || i == 0 ? (into > 1500 ? k.$2 : null) : seg.ayahs[i - 1];
      if (target != null) {
        await _player.seek(Duration(milliseconds: target.start - seg.clipStart));
        return;
      }
    }
    if (_player.hasPrevious) await _player.seekToPrevious();
  }

  // ---------- تحميل الورد ----------

  final downloadProgress = ValueNotifier<double?>(null);

  /// بيحمّل الآيات دي بصوت القارئ الحالي (والبسملة). بيرجع true لو كله اتحمّل.
  /// الآيات دي متحمّلة كلها؟ (null = لسه بنتأكد). بتتحسب مرة وتتحفظ، ولما تخلص بنبلّغ الشاشة.
  bool? downloadedNow(List<(int, int)> ayahs) {
    if (ayahs.isEmpty) return null;
    final key = '${reciter.id}|${ayahs.first}|${ayahs.last}|${ayahs.length}';
    if (_dlCache.containsKey(key)) return _dlCache[key];
    if (_dlChecking.add(key)) {
      downloadedCount(ayahs).then((n) {
        _dlChecking.remove(key);
        _dlCache[key] = n >= ayahs.length;
        notifyListeners();
      });
    }
    return null;
  }

  final _dlCache = <String, bool>{};
  final _dlChecking = <String>{};

  Future<bool> download(List<(int, int)> ayahs) async {
    if (downloadProgress.value != null) return false;
    final r = reciter;
    final dir = await _dir(r);
    await dir.create(recursive: true);
    // ملف لكل سورة: بنحمّل السور اللي فيها الآيات دي. غير كده: كل آية والبسملة.
    final files = r.bySurah
        ? [for (final s in {for (final (s, _) in ayahs) s}) (_surahFile(s), _surahUrl(r, s))]
        : [for (final (s, a) in <(int, int)>{(1, 1), ...ayahs}) (_file(s, a), '$_base/${r.folder}/${_file(s, a)}')];
    var done = 0, failed = false;
    downloadProgress.value = 0;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      for (final (name, url) in files) {
        final f = File('${dir.path}/$name');
        if (!await f.exists()) {
          try {
            final res = await (await client.getUrl(Uri.parse(url))).close();
            if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
            final tmp = File('${f.path}.part');
            await res.pipe(tmp.openWrite());
            await tmp.rename(f.path);
          } catch (e) {
            debugPrint('audio download failed: $e');
            failed = true;
          }
        }
        done++;
        downloadProgress.value = done / files.length;
      }
    } finally {
      client.close();
      downloadProgress.value = null;
      _dlCache.clear();
      notifyListeners();
    }
    return !failed;
  }

  /// كام آية من دول متحمّلة بصوت القارئ الحالي.
  Future<int> downloadedCount(List<(int, int)> ayahs) async {
    final r = reciter;
    final dir = await _dir(r);
    var n = 0;
    for (final (s, a) in ayahs) {
      if (await File('${dir.path}/${r.bySurah ? _surahFile(s) : _file(s, a)}').exists()) n++;
    }
    return n;
  }
}

/// قطعة متصلة من ملف سورة في التلاوة المتصلة.
class _Seg {
  const _Seg(this.surah, this.clipStart, this.ayahs);
  final int surah;

  /// بداية القطعة في الملف (ms): موضع التشغيل صفر = الوقت ده في الملف.
  final int clipStart;
  final List<_SegAyah> ayahs;
}

/// آية جوه القطعة بوقتها في الملف (ms). الآية ٠ = البسملة.
class _SegAyah {
  const _SegAyah(this.ayah, this.start, this.end);
  final int ayah;
  final int start;
  final int end;
}
