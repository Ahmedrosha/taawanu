import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../theme/app_colors.dart';
import 'prayer_controller.dart';
import 'prayer_times.dart';

/// اتجاه القبلة: خريطة قمر صناعي عليها خط ناحية الكعبة، وبوصلة.
class QiblaScreen extends StatelessWidget {
  const QiblaScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(t.qiblaDirection, style: const TextStyle(fontWeight: FontWeight.w700)),
          bottom: TabBar(tabs: [Tab(text: t.qiblaTabMap), Tab(text: t.qiblaTabCompass)]),
        ),
        // السحب في الخريطة بيحرّكها، فالتنقل بين التبويبين بالدوس بس.
        body: const TabBarView(
          physics: NeverScrollableScrollPhysics(),
          children: [_QiblaMap(), _QiblaCompass()],
        ),
      ),
    );
  }
}

/// خريطة القبلة: المستخدم يحط العلامة على مكانه، والخط الأخضر بيمشي منها ناحية الكعبة.
/// الحسبة على الموبايل، ومن غير إذن موقع دقيق: الخريطة بتفتح على المكان التقريبي المحفوظ.
class _QiblaMap extends StatefulWidget {
  const _QiblaMap();

  @override
  State<_QiblaMap> createState() => _QiblaMapState();
}

class _QiblaMapState extends State<_QiblaMap> with AutomaticKeepAliveClientMixin {
  late LatLng _center = LatLng(PrayerController.instance.lat, PrayerController.instance.lng);
  GoogleMapController? _map;
  bool _locating = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    // لو الإذن الدقيق موجود من قبل، نروح لمكانه على طول من غير ما نسأله.
    _locate(ask: false);
  }

  @override
  void dispose() {
    _map?.dispose();
    super.dispose();
  }

  /// يحط العلامة على مكانه بالظبط (GPS). الموقع بيتستخدم هنا بس وما بيتحفظش ولا بيتبعت.
  /// [ask] = false: من غير أي طلب إذن ولا رسايل (عند فتح الشاشة).
  Future<void> _locate({required bool ask}) async {
    if (_locating) return;
    final t = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    void say(String m) {
      if (ask) messenger.showSnackBar(SnackBar(content: Text(m)));
    }

    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return say(t.locationServiceOff);
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied && ask) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied) return say(t.locationDenied);
      if (perm == LocationPermission.deniedForever) return say(t.locationDeniedForever);
      // معاه إذن تقريبي بس: نطلب الدقيق (أندرويد بيعرض الاختيار تاني، وآيفون بيدّيه للمرة دي).
      if (await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.reduced) {
        if (!ask) return;
        if (ios) {
          await Geolocator.requestTemporaryFullAccuracy(purposeKey: 'QiblaMap');
        } else {
          await Geolocator.requestPermission();
        }
        if (await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.reduced) say(t.qiblaMapApprox);
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, timeLimit: Duration(seconds: 20)),
      );
      await _map?.animateCamera(CameraUpdate.newLatLngZoom(LatLng(pos.latitude, pos.longitude), 19));
    } catch (e) {
      debugPrint('qibla map locate failed: $e');
      say(t.locationFailed);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final t = AppLocalizations.of(context);
    final bearing = qiblaBearing(_center.latitude, _center.longitude).round();
    return Stack(
      alignment: Alignment.center,
      children: [
        GoogleMap(
          initialCameraPosition: CameraPosition(target: _center, zoom: 18),
          mapType: MapType.hybrid,
          tiltGesturesEnabled: false,
          mapToolbarEnabled: false,
          myLocationButtonEnabled: false,
          onMapCreated: (c) => _map = c,
          onCameraMove: (p) => setState(() => _center = p.target),
          polylines: {
            Polyline(
              polylineId: const PolylineId('qibla'),
              points: [_center, const LatLng(kaabaLat, kaabaLng)],
              // أقصر طريق على الكرة الأرضية: ده اتجاه القبلة الفعلي.
              geodesic: true,
              width: 6,
              color: const Color(0xFF22C55E),
            ),
          },
        ),
        // العلامة في نص الخريطة = مكانك.
        const IgnorePointer(
          child: Icon(Icons.adjust, size: 34, color: Colors.white, shadows: [Shadow(blurRadius: 6, color: Colors.black)]),
        ),
        PositionedDirectional(
          end: 14,
          bottom: 24,
          child: FloatingActionButton(
            heroTag: 'qiblaLocate',
            tooltip: t.qiblaMyLocation,
            onPressed: _locating ? null : () => _locate(ask: true),
            child: _locating
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                : const Icon(Icons.my_location),
          ),
        ),
        Positioned(
          left: 12,
          right: 12,
          top: 12,
          child: IgnorePointer(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(14)),
              child: Text(
                '${t.qiblaMapHint}\n${t.qiblaBearing(bearing)}',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.5),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// بوصلة القبلة: الدايرة بتلف مع الموبايل، والسهم بيشاور على الكعبة.
class _QiblaCompass extends StatelessWidget {
  const _QiblaCompass();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final c = PrayerController.instance;
    final qibla = qiblaBearing(c.lat, c.lng);
    final km = distanceToKaabaKm(c.lat, c.lng).round();
    final events = FlutterCompass.events;
    return events == null
          ? _Message(text: t.noCompass(qibla.round()))
          : StreamBuilder<CompassEvent>(
              stream: events,
              builder: (context, snap) {
                final heading = snap.data?.heading;
                if (snap.hasError || (snap.hasData && heading == null)) {
                  return _Message(text: t.noCompass(qibla.round()));
                }
                if (heading == null) return const Center(child: CircularProgressIndicator());
                // الفرق بين اتجاه الموبايل واتجاه القبلة (من -180 لـ180).
                final diff = ((qibla - heading + 540) % 360) - 180;
                final aligned = diff.abs() <= 4;
                final accuracy = snap.data?.accuracy;
                return Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      Text(
                        aligned ? t.facingQibla : (diff > 0 ? t.turnRight : t.turnLeft),
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: aligned ? AppColors.statusDone : AppColors.accent,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(t.qiblaBearing(qibla.round()), style: TextStyle(color: AppColors.textMuted)),
                      const Spacer(),
                      AspectRatio(
                        aspectRatio: 1,
                        child: Transform.rotate(
                          // الدايرة بتلف عكس اتجاه الموبايل، فالشمال يفضل شمال.
                          angle: -heading * math.pi / 180,
                          child: CustomPaint(painter: _DialPainter(qibla: qibla, aligned: aligned)),
                        ),
                      ),
                      const Spacer(),
                      Text(t.distanceToMakkah(km), style: TextStyle(color: AppColors.textMuted)),
                      if (accuracy != null && accuracy > 30) ...[
                        const SizedBox(height: 10),
                        Text(t.calibrateCompass, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: AppColors.statusLate)),
                      ],
                      const SizedBox(height: 10),
                      Text(t.qiblaTip, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                    ],
                  ),
                );
              },
            );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
        ),
      );
}

class _DialPainter extends CustomPainter {
  _DialPainter({required this.qibla, required this.aligned});

  final double qibla;
  final bool aligned;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 8;
    canvas.drawCircle(c, r, Paint()..color = AppColors.surface);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..color = aligned ? AppColors.statusDone : AppColors.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = aligned ? 4 : 2,
    );

    // علامات كل ٣٠ درجة، وحرف N للشمال.
    final tick = Paint()
      ..color = AppColors.textMuted
      ..strokeWidth = 2;
    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6;
      final p1 = c + Offset(math.sin(a), -math.cos(a)) * (r - 4);
      final p2 = c + Offset(math.sin(a), -math.cos(a)) * (r - (i % 3 == 0 ? 18 : 10));
      canvas.drawLine(p1, p2, tick);
    }
    final tp = TextPainter(
      text: TextSpan(text: 'N', style: TextStyle(color: AppColors.statusLate, fontWeight: FontWeight.w700, fontSize: 18)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, c + Offset(-tp.width / 2, -r + 22));

    // سهم القبلة.
    final a = qibla * math.pi / 180;
    final dir = Offset(math.sin(a), -math.cos(a));
    final arrow = Paint()
      ..color = aligned ? AppColors.statusDone : AppColors.accent
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(c, c + dir * (r - 40), arrow);
    // الكعبة في طرف السهم.
    final k = c + dir * (r - 40);
    canvas.drawRect(Rect.fromCenter(center: k, width: 26, height: 26), Paint()..color = const Color(0xFF111827));
    canvas.drawRect(Rect.fromLTWH(k.dx - 13, k.dy - 6, 26, 4), Paint()..color = AppColors.gold);
    canvas.drawCircle(c, 7, Paint()..color = AppColors.accent);
  }

  @override
  bool shouldRepaint(_DialPainter old) => old.qibla != qibla || old.aligned != aligned;
}
