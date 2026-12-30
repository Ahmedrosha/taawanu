import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../models/group_models.dart';
import '../../services/groups_service.dart';
import '../../services/quran_repository.dart';
import '../../theme/app_colors.dart';
import '../../widgets/pending_sync_note.dart';
import '../../widgets/ui.dart';
import 'group_board_screen.dart';

/// أوراد العضو الثابتة في الدورة، كل ورد في سطر مضغوط: الاسم وخط التقدم وزرارين "اقرأ" و"خلصت".
/// الدوس على السطر بيفتح تفاصيله (من آية كام لآية كام). للعضو اللي معاه أكتر من ورد، في صفحة
/// المجموعة وفي كارت الرئيسية.
class WardRows extends StatelessWidget {
  const WardRows({super.key, required this.group, required this.assignment, required this.seats});

  final Group group;

  /// الورد الأساسي (ممكن يبقى مش موجود في الدورة دي).
  final Assignment? assignment;

  /// أوراد المقاعد الثابتة التانية في الدورة دي.
  final List<Portion> seats;

  @override
  Widget build(BuildContext context) {
    final a = assignment;
    final rows = <Widget>[
      if (a != null) _WardRow(key: const ValueKey('primary'), group: group, assignment: a),
      for (final p in seats) _WardRow(key: ValueKey(p.id), group: group, portion: p),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const Divider(height: 14),
          rows[i],
        ],
      ],
    );
  }
}

class _WardRow extends StatefulWidget {
  const _WardRow({super.key, required this.group, this.assignment, this.portion});

  final Group group;
  final Assignment? assignment;
  final Portion? portion;

  @override
  State<_WardRow> createState() => _WardRowState();
}

class _WardRowState extends State<_WardRow> {
  bool _open = false;
  bool _busy = false;

  Assignment? get _a => widget.assignment;
  Portion? get _p => widget.portion;
  int get _from => _a?.fromQuarter ?? _p!.fromQuarter;
  int get _to => _a?.toQuarter ?? _p!.toQuarter;
  int get _count => _a?.quarterCount ?? _p!.quarterCount;
  bool get _done => _a?.isDone ?? _p!.isDone;
  int get _read => _done ? _count : (_a?.quartersRead ?? _p!.quartersRead);

  /// دورة اتقفلت على الورد الأساسي: مفيش قراية ولا تسجيل.
  bool get _closed => _a?.closed ?? false;

  void _openReader() => context.push(
        '/read',
        extra: _a != null ? ReadRequest.regular(group: widget.group, assignment: _a!) : ReadRequest.portion(group: widget.group, portion: _p!),
      );

  /// "خلصت": بيسجّل الورد ده كله مرة واحدة، بعد تأكيد بعدد الأرباع الباقية.
  Future<void> _finish() async {
    final t = AppLocalizations.of(context);
    final left = _count - _read;
    if (left <= 0) return;
    if (!await confirmDialog(context, title: t.finishAllTitle, body: t.finishAllBody(left)) || !mounted) return;
    setState(() => _busy = true);
    var points = 0;
    final svc = GroupsService.instance;
    final ok = await runAction(context, () async {
      points = _a != null
          ? await svc.updateProgress(widget.group.id, _count)
          : await svc.updatePortionProgress(widget.group.id, _p!.id, _count);
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      final offline = points == GroupsService.savedOffline;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(offline ? t.offlineSaved : t.earnedPoints(points))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final small = FilledButton.styleFrom(
      minimumSize: const Size(0, 36),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => setState(() => _open = !_open),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              rangeLabel(t, _from, _to),
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.accent),
                            ),
                          ),
                          if (_done) ...[const SizedBox(width: 6), Icon(Icons.check_circle, size: 16, color: AppColors.statusDone)],
                          Icon(_open ? Icons.expand_less : Icons.expand_more, size: 18, color: AppColors.textMuted),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: _count == 0 ? 0 : (_read / _count).clamp(0, 1).toDouble(),
                          minHeight: 4,
                          backgroundColor: AppColors.track,
                          color: _done ? AppColors.statusDone : AppColors.blue,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(t.quartersProgress(_read, _count), style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (!_done && !_closed) ...[
                  FilledButton.tonal(style: small, onPressed: _openReader, child: Text(_read > 0 ? t.wardContinue : t.wardRead)),
                  const SizedBox(width: 6),
                  OutlinedButton(
                    style: small,
                    onPressed: _busy ? null : _finish,
                    child: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(t.wardFinish),
                  ),
                ] else if (_done && !_closed)
                  OutlinedButton(style: small, onPressed: _openReader, child: Text(t.open)),
              ],
            ),
            if (_open) ...[
              const SizedBox(height: 6),
              RangeAyahsText(from: _from, to: _to),
              if (_a?.recordedBy != null || _p?.recordedBy != null)
                Text(t.recordedByAdminNote, style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ],
            if (_a != null) PendingSyncNote(groupId: widget.group.id) else PendingSyncNote(groupId: widget.group.id, portionId: _p!.id),
          ],
        ),
      ),
    );
  }
}
