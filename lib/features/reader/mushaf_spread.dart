import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';

/// المصحف مفتوح على صفحتين (الموبايل بالعرض): الفردية يمين والزوجية شمال،
/// والتقليب بالسحب زي الورق: الصفحة بتلف حوالين الكعب وتبان اللي تحتها.
/// دبل تاب على صفحة بيكبّرها لوحدها، ودبل تاب تاني بيرجع للصفحتين.
class MushafSpread extends StatefulWidget {
  const MushafSpread({
    super.key,
    required this.initialPage,
    required this.minPage,
    required this.maxPage,
    required this.pageBuilder,
    required this.onSpreadChanged,
  });

  /// أي صفحة في الفرشة اللي هتفتح عليها.
  final int initialPage;

  /// أول وآخر صفحة مسموح يوصلها (حدود الورد والربع اللي لسه متسجّلش).
  final int minPage;
  final int maxPage;

  final Widget Function(BuildContext context, int page) pageBuilder;

  /// الفرشة اتغيرت: (صفحة اليمين، صفحة الشمال).
  final void Function(int right, int left) onSpreadChanged;

  /// الفرشة اللي فيها الصفحة دي (٠ = صفحتين ١ و٢).
  static int spreadOf(int page) => (page - 1) ~/ 2;

  @override
  State<MushafSpread> createState() => MushafSpreadState();
}

class MushafSpreadState extends State<MushafSpread> with SingleTickerProviderStateMixin {
  static const _lastPage = 604;

  late int _spread = MushafSpread.spreadOf(widget.initialPage);
  late final AnimationController _flip = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  /// اتجاه التقليب الجاري: ١ لقدّام، -١ لورا، ٠ مفيش.
  int _dir = 0;
  double _dragWidth = 1;

  /// الصفحة المكبّرة (دبل تاب)، أو null للصفحتين.
  int? _zoomed;
  Offset? _tapAt;

  int get _minSpread => MushafSpread.spreadOf(widget.minPage);
  int get _maxSpread => MushafSpread.spreadOf(widget.maxPage);

  int get rightPage => _spread * 2 + 1;
  int get leftPage => _spread * 2 + 2;

  @override
  void initState() {
    super.initState();
    _notify();
  }

  @override
  void didUpdateWidget(MushafSpread oldWidget) {
    super.didUpdateWidget(oldWidget);
    // بعد التراجع: لو واقف بعد الحد الجديد نرجع لآخر فرشة مسموحة.
    final s = _spread.clamp(_minSpread, _maxSpread);
    if (s != _spread) {
      _spread = s;
      _flip.value = 0;
      _dir = 0;
      _notify();
    }
  }

  @override
  void dispose() {
    _flip.dispose();
    super.dispose();
  }

  void _notify() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onSpreadChanged(rightPage, math.min(leftPage, _lastPage));
      });

  /// يروح للفرشة اللي فيها الصفحة دي. لو هي اللي بعدها أو قبلها على طول بتتقلب قدامه.
  Future<void> goTo(int page, {bool animate = true}) async {
    final target = MushafSpread.spreadOf(page).clamp(_minSpread, _maxSpread);
    if (target == _spread || _flip.isAnimating) return;
    _zoomed = null;
    if (animate && (target - _spread).abs() == 1) {
      setState(() => _dir = target > _spread ? 1 : -1);
      _flip.value = 0;
      await _flip.animateTo(1, curve: Curves.easeInOut);
      _commit();
    } else {
      setState(() {
        _spread = target;
        _dir = 0;
        _flip.value = 0;
      });
      _notify();
    }
  }

  void _commit() {
    if (!mounted) return;
    setState(() {
      _spread += _dir;
      _dir = 0;
      _flip.value = 0;
    });
    _notify();
  }

  bool _canGo(int dir) => dir > 0 ? _spread < _maxSpread : _spread > _minSpread;

  void _dragStart(DragStartDetails d) {
    if (_flip.isAnimating) _flip.stop();
  }

  void _dragUpdate(DragUpdateDetails d) {
    // لقدّام: الصفحة الشمال بتتسحب ناحية اليمين (زي المصحف الورق).
    if (_dir == 0) {
      if (d.delta.dx == 0) return;
      setState(() => _dir = d.delta.dx > 0 ? 1 : -1);
    }
    final delta = d.delta.dx * _dir / _dragWidth;
    // مفيش صفحة بعد كده (آخر الربع اللي لسه متسجّلش): مقاومة خفيفة بس.
    final cap = _canGo(_dir) ? 1.0 : 0.12;
    _flip.value = (_flip.value + delta * (cap < 1 ? 0.35 : 1)).clamp(0.0, cap);
    if (_flip.value == 0 && delta < 0) setState(() => _dir = 0);
  }

  Future<void> _dragEnd(DragEndDetails d) async {
    if (_dir == 0) return;
    final v = d.velocity.pixelsPerSecond.dx * _dir;
    final done = _canGo(_dir) && (_flip.value > 0.5 || v > 700) && v > -700;
    if (done) {
      await _flip.animateTo(1, curve: Curves.easeOut);
      _commit();
    } else {
      await _flip.animateTo(0, curve: Curves.easeOut);
      if (mounted) setState(() => _dir = 0);
    }
  }

  Widget _page(int page) {
    if (page < 1 || page > _lastPage) return const SizedBox.expand();
    return _Paper(child: widget.pageBuilder(context, page));
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: LayoutBuilder(builder: (context, c) {
        _dragWidth = c.maxWidth * 0.85;
        final zoomed = _zoomed;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTapDown: (d) => _tapAt = d.localPosition,
          onDoubleTap: () => setState(() {
            if (_zoomed != null) {
              _zoomed = null;
            } else if (_dir == 0) {
              // الصفحة اليمين = الفردية.
              final right = (_tapAt?.dx ?? c.maxWidth) > c.maxWidth / 2;
              _zoomed = right ? rightPage : math.min(leftPage, _lastPage);
            }
          }),
          onHorizontalDragStart: zoomed == null ? _dragStart : null,
          onHorizontalDragUpdate: zoomed == null ? _dragUpdate : null,
          onHorizontalDragEnd: zoomed == null ? _dragEnd : null,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: zoomed != null
                ? SingleChildScrollView(
                    key: ValueKey('zoom$zoomed'),
                    child: SizedBox(width: c.maxWidth, height: c.maxWidth * 1.45, child: _page(zoomed)),
                  )
                : KeyedSubtree(
                    key: const ValueKey('spread'),
                    child: AnimatedBuilder(
                      animation: _flip,
                      builder: (context, _) => _spreadView(c.maxWidth, c.maxHeight),
                    ),
                  ),
          ),
        );
      }),
    );
  }

  Widget _spreadView(double width, double height) {
    final half = width / 2;
    final t = _flip.value;
    final r = rightPage, l = leftPage;
    Widget at(double left, Widget child) => Positioned(left: left, top: 0, width: half, height: height, child: child);

    // الكعب في النص: ظل خفيف على الصفحتين.
    final spine = Positioned(
      left: half - 14,
      top: 0,
      width: 28,
      height: height,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [
              Colors.transparent,
              Colors.black.withValues(alpha: 0.10),
              Colors.transparent,
            ]),
          ),
        ),
      ),
    );

    if (_dir == 0 || t == 0) {
      return Stack(children: [at(0, _page(l)), at(half, _page(r)), spine]);
    }

    final children = <Widget>[];
    if (_dir > 0) {
      // لقدّام: الشمال بيتقلب ناحية اليمين، وتحته الصفحة الشمال الجديدة، وضهره اليمين الجديدة.
      final nr = r + 2, nl = l + 2;
      children
        ..add(at(0, _page(nl)))
        ..add(at(half, _page(r)));
      if (t < 0.5) {
        children
          ..add(at(0, _shade(width: half, amount: 1 - t * 2, fromRight: true)))
          ..add(at(0, _turning(_page(l), angle: -t * math.pi, pivotRight: true, t: t)));
      } else {
        children.add(at(half, _turning(_page(nr), angle: (1 - t) * math.pi, pivotRight: false, t: t)));
      }
    } else {
      // لورا: اليمين بيتقلب ناحية الشمال، وتحته اليمين اللي قبلها، وضهره الشمال اللي قبلها.
      final pr = r - 2, pl = l - 2;
      children
        ..add(at(0, _page(l)))
        ..add(at(half, _page(pr)));
      if (t < 0.5) {
        children
          ..add(at(half, _shade(width: half, amount: 1 - t * 2, fromRight: false)))
          ..add(at(half, _turning(_page(r), angle: t * math.pi, pivotRight: false, t: t)));
      } else {
        children.add(at(0, _turning(_page(pl), angle: -(1 - t) * math.pi, pivotRight: true, t: t)));
      }
    }
    children.add(spine);
    return Stack(children: children);
  }

  /// صفحة بتلف حوالين الكعب، بمنظور وتظليل بيزيد كل ما تقف على حرفها.
  Widget _turning(Widget page, {required double angle, required bool pivotRight, required double t}) {
    final edge = math.sin(t * math.pi); // ٠ مفرودة، ١ واقفة على حرفها
    return Transform(
      alignment: pivotRight ? Alignment.centerRight : Alignment.centerLeft,
      transform: Matrix4.identity()
        ..setEntry(3, 2, 0.0012)
        ..rotateY(angle),
      child: Stack(
        fit: StackFit.expand,
        children: [
          page,
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: pivotRight ? Alignment.centerRight : Alignment.centerLeft,
                  end: pivotRight ? Alignment.centerLeft : Alignment.centerRight,
                  colors: [
                    Colors.black.withValues(alpha: 0.30 * edge),
                    Colors.black.withValues(alpha: 0.08 * edge),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// ظل الصفحة اللي بتتقلب على اللي تحتها.
  Widget _shade({required double width, required double amount, required bool fromRight}) {
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: fromRight ? Alignment.centerRight : Alignment.centerLeft,
            end: fromRight ? Alignment.centerLeft : Alignment.centerRight,
            colors: [
              Colors.black.withValues(alpha: 0.22 * amount),
              Colors.transparent,
            ],
          ),
        ),
      ),
    );
  }
}

/// ورقة المصحف: خلفية الورق عشان اللي تحتها ميبانش من وراها وهي بتتقلب.
class _Paper extends StatelessWidget {
  const _Paper({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(color: AppColors.paper, child: child);
}
