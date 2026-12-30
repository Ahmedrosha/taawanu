import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../models/group_models.dart';
import '../../models/group_options.dart';
import '../../services/groups_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/logo_mark.dart';
import '../../widgets/segment_picker.dart';
import '../../widgets/ui.dart';

/// الانضمام: برابط دعوة (code) لمجموعة خاصة، أو بمعرّف مجموعة عامة (publicGroupId).
class JoinScreen extends StatefulWidget {
  const JoinScreen({super.key, this.code, this.publicGroupId});

  final String? code;
  final String? publicGroupId;

  @override
  State<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends State<JoinScreen> {
  late Future<GroupPreview> _preview = _load();
  bool _busy = false;
  /// الورد اللي العضو اختاره. لازم يختار بنفسه قبل الانضمام (مفيش اختيار افتراضي).
  int? _segment;

  /// أوراد ثابتة زيادة (لو الأدمن سامح بأكتر من ورد للعضو).
  List<int> _extra = const [];

  Future<GroupPreview> _load() {
    final svc = GroupsService.instance;
    return widget.publicGroupId != null ? svc.previewPublic(widget.publicGroupId!) : svc.previewInvite(widget.code!);
  }

  /// كل الأوراد اللي اختارها، بترتيب المصحف.
  List<int> get _chosen => _segment == null ? const [] : ([_segment!, ..._extra]..sort());

  /// المجموعة بتسمح بأكتر من ورد: اختيار متعدد بعدّاد وتنبيه التكرار.
  Future<void> _pickMany(GroupPreview p) async {
    final picked = await showSegmentsPicker(
      context,
      wardQuarters: p.wardQuarters,
      slots: p.slots,
      // مينفعش ياخد أكتر من الأماكن الفاضية.
      max: p.maxSeats.clamp(1, p.slots - p.memberCount),
      selected: _chosen.toSet(),
      taken: p.takenSegments,
      later: p.busySegments,
      focus: _segment ?? p.firstFreeSegment,
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    // الأساسي: أول ورد يقدر يقراه من دلوقتي (مش متاخد الدورة دي)، وإلا أول واحد.
    final primary = picked.firstWhere((s) => !p.busySegments.contains(s), orElse: () => picked.first);
    setState(() {
      _segment = primary;
      _extra = [for (final s in picked) if (s != primary) s];
    });
  }

  Future<void> _pick(GroupPreview p) async {
    if (p.maxSeats > 1 && p.slots - p.memberCount > 1) return _pickMany(p);
    final t = AppLocalizations.of(context);
    final seg = await showSegmentPicker(
      context,
      wardQuarters: p.wardQuarters,
      slots: p.slots,
      selected: _segment,
      focus: _segment ?? p.firstFreeSegment,
      taken: p.takenSegments,
      later: p.busySegments,
      note: p.busySegments.isEmpty ? null : t.chooseStartBodyLater,
    );
    if (seg == null || !mounted) return;
    if (p.busySegments.contains(seg)) {
      // ورد الدورة دي حد متطوّع بيه: يعرف إنه هيبدأ من الدورة الجاية، أو يختار غيره.
      final next = segmentLabel(t, (seg + 1) % p.slots, p.wardQuarters);
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(segmentLabel(t, seg, p.wardQuarters)),
          content: Text(t.segmentBusyBody(next), style: const TextStyle(height: 1.6)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(t.segmentBusyOther)),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(t.segmentBusyKeep)),
          ],
        ),
      );
      if (!mounted) return;
      if (ok != true) return _pick(p);
    }
    setState(() {
      _segment = seg;
      _extra = const [];
    });
  }

  Future<void> _join(GroupPreview p) async {
    final t = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final segment = _segment;
    if (segment == null) return;
    setState(() => _busy = true);
    String? groupId;
    var ok = false;
    try {
      final svc = GroupsService.instance;
      groupId = widget.publicGroupId != null
          ? await svc.joinPublic(p.groupId, segment: segment, extraSegments: _extra)
          : await svc.join(widget.code!, segment: segment, extraSegments: _extra);
      ok = true;
    } on FirebaseFunctionsException catch (e) {
      if (e.code == 'already-exists') {
        // حد سبقه للجزء ده: نحدّث المحجوز ويختار تاني.
        messenger.showSnackBar(SnackBar(content: Text(t.segmentTaken)));
        if (mounted) {
          setState(() {
            _segment = null;
            _extra = const [];
            _preview = _load();
          });
        }
      } else {
        messenger.showSnackBar(SnackBar(content: Text(t.actionFailed)));
      }
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(t.actionFailed)));
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok && groupId != null) {
      context.go('/home');
      context.push('/group/$groupId');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: AppColors.navy,
      appBar: AppBar(backgroundColor: AppColors.navy, foregroundColor: Colors.white),
      body: FutureBuilder<GroupPreview>(
        future: _preview,
        builder: (context, snap) {
          if (snap.hasError) {
            return _Message(
              text: t.inviteInvalid,
              action: TextButton(
                onPressed: () => setState(() => _preview = _load()),
                child: Text(t.retry, style: const TextStyle(color: Colors.white)),
              ),
            );
          }
          final p = snap.data;
          if (p == null) return const Center(child: CircularProgressIndicator(color: Colors.white));
          final unit = cycleUnitLabel(t, CycleUnit.values.byName(p.cycleUnit));
          final cycle = p.cycleCount == 1 ? unit : '${p.cycleCount} $unit';
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
                child: Column(
                  children: [
                    const LogoMark.onDark(size: 72),
                    const SizedBox(height: 14),
                    if (p.code != null)
                      Text(t.invitedBy(p.adminName), style: const TextStyle(color: Color(0xFFDBEAFE))),
                    const SizedBox(height: 6),
                    Text(p.name, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(p.type == 'private' ? Icons.lock_outline : Icons.public, size: 16, color: const Color(0xFFDBEAFE)),
                        const SizedBox(width: 6),
                        Text(p.type == 'private' ? t.groupTypePrivate : t.groupTypePublic, style: const TextStyle(color: Color(0xFFDBEAFE))),
                      ],
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(child: AppCard(child: StatTile(value: wardLabel(t, p.wardQuarters), label: t.wardWord))),
                          const SizedBox(width: 10),
                          Expanded(child: AppCard(child: StatTile(value: cycle, label: t.cycleWord))),
                          const SizedBox(width: 10),
                          Expanded(child: AppCard(child: StatTile(value: '${p.memberCount}/${p.slots}', label: t.membersWord))),
                        ],
                      ),
                      if (!p.alreadyMember && p.memberCount < p.slots) ...[
                        const SizedBox(height: 20),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(t.yourStartLabel, style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        const SizedBox(height: 4),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            p.status == 'active' ? t.yourStartHintActive : t.yourStartHint,
                            style: TextStyle(fontSize: 13, color: AppColors.textMuted),
                          ),
                        ),
                        const SizedBox(height: 8),
                        SegmentChoiceTile(
                          label: _segment == null
                              ? (p.maxSeats > 1 ? t.pickYourWards(p.maxSeats) : t.pickYourWard)
                              : [for (final s in _chosen) segmentLabel(t, s, p.wardQuarters)].join(t.listSeparator),
                          empty: _segment == null,
                          onTap: _busy ? null : () => _pick(p),
                        ),
                        if (_extra.isNotEmpty && repeatedNextCycle(_chosen, p.slots).isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Text(
                                t.seatsRepeatWarning([
                                  for (final s in repeatedNextCycle(_chosen, p.slots)) segmentLabel(t, s, p.wardQuarters),
                                ].join(t.listSeparator)),
                                style: TextStyle(fontSize: 12, color: AppColors.statusInProgress, height: 1.5),
                              ),
                            ),
                          ),
                        if (_extra.isNotEmpty && _chosen.any(p.busySegments.contains))
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Text(t.seatsLaterNote, style: TextStyle(fontSize: 12, color: AppColors.statusInProgress, height: 1.5)),
                            ),
                          ),
                        if (_extra.isEmpty && _segment != null && p.busySegments.contains(_segment))
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Text(
                                t.segmentBusyHint(segmentLabel(t, (_segment! + 1) % p.slots, p.wardQuarters)),
                                style: TextStyle(fontSize: 12, color: AppColors.statusInProgress, height: 1.5),
                              ),
                            ),
                          ),
                      ],
                      const Spacer(),
                      if (p.alreadyMember) ...[
                        Text(t.alreadyMember, style: TextStyle(color: AppColors.textMuted)),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () {
                            context.go('/home');
                            context.push('/group/${p.groupId}');
                          },
                          child: Text(t.openGroup),
                        ),
                      ] else if (p.memberCount >= p.slots)
                        Text(t.groupFull, style: TextStyle(color: AppColors.statusLate, fontWeight: FontWeight.w600))
                      else
                        FilledButton(
                          onPressed: _busy || _segment == null ? null : () => _join(p),
                          child: Text(_segment == null ? t.pickWardFirst : t.joinGroup),
                        ),
                      const SizedBox(height: 8),
                      TextButton(onPressed: () => context.go('/home'), child: Text(t.notNow)),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, required this.action});

  final String text;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const LogoMark.onDark(size: 64),
            const SizedBox(height: 16),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)),
            const SizedBox(height: 12),
            action,
          ],
        ),
      ),
    );
  }
}

/// نافذة "انضم برابط أو كود" من تبويب مجموعاتي.
Future<void> showJoinWithCode(BuildContext context) async {
  final t = AppLocalizations.of(context);
  final controller = TextEditingController();
  final code = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(t.joinWithCode),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(hintText: t.pasteLinkHint),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t.cancel)),
        TextButton(onPressed: () => Navigator.pop(context, controller.text), child: Text(t.continueText)),
      ],
    ),
  );
  final cleaned = _extractCode(code ?? '');
  if (cleaned == null || !context.mounted) return;
  context.push('/join/$cleaned');
}

/// بيطلّع الكود من الرابط كله أو من الكود نفسه.
String? _extractCode(String raw) {
  final last = raw.trim().split('/').where((s) => s.isNotEmpty).lastOrNull ?? '';
  final code = last.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
  return code.length == 8 ? code : null;
}
