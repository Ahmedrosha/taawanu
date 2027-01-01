import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/digits.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../models/year_recap.dart';
import '../../widgets/ui.dart';

// ألوان ثابتة (فاتح أو غامق): الستوري والصورة شكلهم واحد عند الكل.
const _navy = Color(0xFF1E3A8A);
const _navyTile = Color(0xFF2A4798);
const _green = Color(0xFF22643A);
const _cream = Color(0xFFFDF6E3);
const _sky = Color(0xFFEFF6FF);
const _gold = Color(0xFFF6E3A8);

/// شاشة واحدة من الستوري: رقم واحد كبير، وفوقه وتحته كلام.
class RecapSlide {
  const RecapSlide(this.icon, this.top, this.big, this.sub, this.background, this.ink);

  final IconData icon;
  final String top, big;
  final String? sub;
  final Color background, ink;
}

String _weekday(String lang, int d) => DateFormat.EEEE(lang).format(DateTime(2024, 1, d)); // ١ يناير ٢٠٢٤ = الاثنين
String _month(String lang, int m) => DateFormat.MMMM(lang).format(DateTime(2024, m));

/// "١٤ جزء"، أو بالأرباع لو أقل من جزء.
String recapAmount(AppLocalizations t, YearRecap r) {
  if (r.quarters < 8) return t.sizeQuarters(r.quarters);
  if (r.quarters % 8 == 0) return t.sizeJuz(r.quarters ~/ 8);
  return t.recapJuzDecimal((r.quarters / 8).toStringAsFixed(1));
}

String? recapKhatmaLine(AppLocalizations t, YearRecap r) {
  final part = r.khatmaPart;
  if (part != null) return t.recapAbout(part);
  if (r.quarters <= 240) return null;
  return t.recapAboutN((r.quarters / 240).toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), ''));
}

/// الشاشات بالترتيب، من غير الأخيرة المجمّعة. اللي مالهاش بيانات ما بتظهرش.
List<RecapSlide> recapSlides(AppLocalizations t, String lang, YearRecap r) {
  final day = r.topWeekday == null ? null : _weekday(lang, r.topWeekday!);
  final month = r.topMonth == null ? null : _month(lang, r.topMonth!);
  return [
    RecapSlide(Icons.auto_stories_outlined, t.recapIntroTop, localDigits(lang, r.year), t.recapIntroSub, _navy, Colors.white),
    RecapSlide(Icons.menu_book_outlined, t.recapReadTop, recapAmount(t, r), recapKhatmaLine(t, r), _cream, _navy),
    if (r.wards > 0)
      RecapSlide(Icons.check_circle_outline, t.recapWardsTop, t.recapWards(r.wards), r.onTime > 0 ? t.recapOnTime(r.onTime) : null, _green, Colors.white),
    if (r.extras > 0) RecapSlide(Icons.volunteer_activism_outlined, t.recapExtrasTop, t.recapExtras(r.extras), t.recapExtrasSub, _sky, _navy),
    if (r.streak > 1) RecapSlide(Icons.event_available_outlined, t.recapStreakTop, t.recapStreak(r.streak), t.recapStreakSub, _navy, _gold),
    if (day != null)
      RecapSlide(Icons.calendar_month_outlined, t.recapDayTop, day, month == null ? null : t.recapMonthSub(month), _cream, _navy)
    else if (month != null)
      RecapSlide(Icons.calendar_month_outlined, t.recapMonthTop, month, null, _cream, _navy),
    if (r.khatmas > 0) RecapSlide(Icons.groups_outlined, t.recapKhatmasTop, t.recapKhatmas(r.khatmas), t.recapKhatmasSub, _green, Colors.white),
  ];
}

/// ملخص السنة في هيئة ستوريز: بتمشي لوحدها، ودوسة على الجنب بتعدّي أو ترجع، والدوسة الطويلة بتوقّف.
/// آخر شاشة مجمّعة لكل الأرقام، ومنها المشاركة والحفظ.
class RecapScreen extends StatefulWidget {
  const RecapScreen({super.key, required this.recap});

  final YearRecap recap;

  @override
  State<RecapScreen> createState() => _RecapScreenState();
}

class _RecapScreenState extends State<RecapScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _timer = AnimationController(vsync: this, duration: const Duration(seconds: 5));
  final _poster = GlobalKey();
  int _index = 0;
  int _count = 1;
  bool _auto = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _timer.addStatusListener((s) {
      if (s == AnimationStatus.completed) _go(_index + 1);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final t = AppLocalizations.of(context);
    _count = recapSlides(t, Localizations.localeOf(context).languageCode, widget.recap).length + 1;
    // قارئ الشاشة أو "تقليل الحركة": من غير مشي تلقائي.
    _auto = !MediaQuery.disableAnimationsOf(context) && !MediaQuery.accessibleNavigationOf(context);
    _resume();
  }

  @override
  void dispose() {
    _timer.dispose();
    super.dispose();
  }

  bool get _last => _index >= _count - 1;

  void _resume() {
    if (_auto && !_last) {
      _timer.forward();
    } else {
      _timer.stop();
    }
  }

  void _go(int i) {
    if (i >= _count) return;
    setState(() => _index = i < 0 ? 0 : i);
    _timer.value = 0;
    _resume();
  }

  void _tap(TapUpDetails d) {
    final w = context.size?.width ?? MediaQuery.sizeOf(context).width;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // الرجوع تلت الشاشة من ناحية البداية، والباقي تقدّم.
    final fromStart = rtl ? w - d.globalPosition.dx : d.globalPosition.dx;
    _go(fromStart < w / 3 ? _index - 1 : _index + 1);
  }

  Future<Uint8List> _image() async {
    final box = _poster.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await box.toImage(pixelRatio: 1080 / box.size.width);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    await runAction(context, action);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _share(BuildContext button) {
    final box = button.findRenderObject() as RenderBox?;
    final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    return _run(() async {
      final f = File('${(await getTemporaryDirectory()).path}/taawanu-${widget.recap.year}.png');
      await f.writeAsBytes(await _image());
      await Share.shareXFiles([XFile(f.path, mimeType: 'image/png')], sharePositionOrigin: origin);
    });
  }

  Future<void> _save() {
    final t = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    return _run(() async {
      // إذن إضافة بس: التطبيق ما بيشوفش الصور.
      if (!await Gal.hasAccess() && !await Gal.requestAccess()) {
        messenger.showSnackBar(SnackBar(content: Text(t.recapNoPhotoAccess)));
        return;
      }
      await Gal.putImageBytes(await _image(), name: 'taawanu-${widget.recap.year}');
      messenger.showSnackBar(SnackBar(content: Text(t.recapSaved)));
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final slides = recapSlides(t, Localizations.localeOf(context).languageCode, widget.recap);
    final slide = _index < slides.length ? slides[_index] : null;
    final bg = slide?.background ?? _navy;
    final ink = slide?.ink ?? Colors.white;
    final lightText = bg == _navy || bg == _green;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: lightText ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: bg,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapUp: _tap,
          onLongPressStart: (_) => _timer.stop(),
          onLongPressEnd: (_) => _resume(),
          onLongPressCancel: _resume,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Column(
                children: [
                  _bars(ink),
                  Row(
                    children: [
                      Expanded(child: Text(t.appName, style: TextStyle(color: ink, fontWeight: FontWeight.w600))),
                      IconButton(
                        tooltip: t.recapClose,
                        icon: Icon(Icons.close, color: ink),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  Expanded(child: slide != null ? _slide(slide) : _summary(t)),
                  // لقارئ الشاشة: زرار واضح للتقدّم بدل الدوس على الجنب.
                  if (slide != null && !_auto)
                    TextButton(
                      onPressed: () => _go(_index + 1),
                      child: Text(t.recapNext, style: TextStyle(color: ink)),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bars(Color ink) => ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _timer,
          builder: (context, _) => Row(
            children: [
              for (var i = 0; i < _count; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        minHeight: 3,
                        value: i < _index || (i == _index && (_last || !_auto)) ? 1 : (i == _index ? _timer.value : 0),
                        color: ink,
                        backgroundColor: ink.withValues(alpha: 0.3),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );

  Widget _slide(RecapSlide s) => MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.4,
        child: Semantics(
          liveRegion: true,
          child: Center(
            key: ValueKey(_index),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(s.icon, size: 44, color: s.ink),
                const SizedBox(height: 20),
                Text(s.top, textAlign: TextAlign.center, style: TextStyle(fontSize: 20, color: s.ink)),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(s.big, style: TextStyle(fontSize: 68, height: 1.35, fontWeight: FontWeight.w700, color: s.ink)),
                ),
                if (s.sub != null) ...[
                  const SizedBox(height: 6),
                  Text(s.sub!, textAlign: TextAlign.center, style: TextStyle(fontSize: 19, height: 1.5, color: s.ink)),
                ],
              ],
            ),
          ),
        ),
      );

  Widget _summary(AppLocalizations t) => Column(
        children: [
          Expanded(
            child: FittedBox(
              child: RepaintBoundary(key: _poster, child: RecapPoster(recap: widget.recap)),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Builder(
                  builder: (button) => FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: _navy, minimumSize: const Size.fromHeight(48)),
                    onPressed: () => _share(button),
                    icon: const Icon(Icons.share_outlined),
                    label: FittedBox(fit: BoxFit.scaleDown, child: Text(t.recapShare)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white),
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: _save,
                  icon: const Icon(Icons.download_outlined),
                  label: FittedBox(fit: BoxFit.scaleDown, child: Text(t.recapSave)),
                ),
              ),
            ],
          ),
        ],
      );
}

/// الصورة اللي بتتشارك: كل الأرقام مع بعض، من غير اسم الشخص ولا أسماء المجموعات. ٩:١٦ زي الستوري.
class RecapPoster extends StatelessWidget {
  const RecapPoster({super.key, required this.recap});

  final YearRecap recap;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final lang = Localizations.localeOf(context).languageCode;
    final r = recap;
    final tiles = [
      if (r.wards > 0) (t.recapWards(r.wards), r.onTime > 0 ? t.recapOnTime(r.onTime) : t.recapWardsTop),
      if (r.extras > 0) (t.recapExtras(r.extras), t.recapExtrasSub),
      if (r.streak > 1) (t.recapStreak(r.streak), t.recapStreakSub),
      if (r.khatmas > 0) (t.recapKhatmas(r.khatmas), t.recapKhatmasSub),
      if (r.topWeekday != null) (_weekday(lang, r.topWeekday!), t.recapDayShort),
      if (r.topMonth != null) (_month(lang, r.topMonth!), t.recapMonthShort),
    ];
    final about = recapKhatmaLine(t, r);
    return MediaQuery.withNoTextScaling(
      child: Container(
        width: 360,
        height: 640,
        color: _navy,
        padding: const EdgeInsets.fromLTRB(20, 32, 20, 24),
        child: Column(
          children: [
            Text(t.recapSummaryTitle('${r.year}'),
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: Colors.white)),
            const Spacer(),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(recapAmount(t, r), style: const TextStyle(fontSize: 60, height: 1.3, fontWeight: FontWeight.w700, color: _gold)),
            ),
            if (about != null) Text(about, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, color: _sky)),
            const Spacer(),
            for (var i = 0; i < tiles.length; i += 2)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Expanded(child: _tile(tiles[i])),
                    if (i + 1 < tiles.length) ...[const SizedBox(width: 10), Expanded(child: _tile(tiles[i + 1]))],
                  ],
                ),
              ),
            const Spacer(),
            Text(t.recapDua, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, color: Colors.white)),
            const SizedBox(height: 8),
            Text('${t.appName} · taawanu.app', style: const TextStyle(fontSize: 14, color: _sky)),
          ],
        ),
      ),
    );
  }

  Widget _tile((String, String) x) => Container(
        height: 88,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: _navyTile, borderRadius: BorderRadius.circular(14)),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FittedBox(fit: BoxFit.scaleDown, child: Text(x.$1, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Colors.white))),
            FittedBox(fit: BoxFit.scaleDown, child: Text(x.$2, style: const TextStyle(fontSize: 14, color: _sky))),
          ],
        ),
      );
}
