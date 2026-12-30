import 'package:flutter/material.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../models/group_models.dart';
import '../../services/groups_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/segment_picker.dart';
import '../../widgets/ui.dart';

/// أوراد العضو الثابتة في الدورة [cycle] (الأساسي وبعده الإضافية)، بترتيب المصحف.
List<int> seatSegments(Group group, Member m, int cycle) =>
    [for (final s in m.seats) segmentForSlot(s, cycle, group.slots)]..sort();

/// الدورة اللي الأوراد بتتعرض وتتختار عليها: الحالية، أو الأولى قبل البداية.
int seatCycle(Group group) => group.isActive ? group.currentCycle : 1;

/// الأوراد الثابتة لعضو: يسيب ورد ويحتفظ بالباقي، أو ياخد ورد كمان (لحد اللي الأدمن سامح بيه).
/// [self] = العضو بيعدّل أوراده هو. غير كده الأدمن أو المساعد بيعدّل لعضو.
Future<void> showSeatsSheet(
  BuildContext context, {
  required Group group,
  required Member member,
  required List<Member> members,
  required bool self,
}) async {
  final t = AppLocalizations.of(context);
  final svc = GroupsService.instance;
  final cycle = seatCycle(group);
  final mine = seatSegments(group, member, cycle);
  final limit = group.seatLimit;
  final taken = {for (final m in members) ...seatSegments(group, m, cycle)};
  final canAdd = mine.length < limit && taken.length < group.slots;
  String label(int seg) => segmentLabel(t, seg, group.wardQuarters);

  final action = await showModalBottomSheet<(String, int)>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(self ? t.mySeatsTitle : t.memberSeatsTitle(member.name),
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
                StatusPill(label: t.seatsCount(mine.length, limit), color: AppColors.accent),
              ],
            ),
            const SizedBox(height: 8),
            for (final seg in mine)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.menu_book_outlined, color: AppColors.accent),
                title: Text(label(seg), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(t.seatNextCycle(label((seg + 1) % group.slots)), style: const TextStyle(fontSize: 12)),
                trailing: mine.length < 2
                    ? null
                    : TextButton(
                        onPressed: () => Navigator.pop(c, ('drop', seg)),
                        child: Text(t.seatDrop, style: TextStyle(color: AppColors.statusLate)),
                      ),
              ),
            const SizedBox(height: 8),
            if (canAdd)
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(c, ('add', -1)),
                icon: const Icon(Icons.add),
                label: Text(t.seatAdd),
              )
            else if (mine.length >= limit)
              Text(t.seatsLimitReached(limit), style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
            const SizedBox(height: 8),
            Text(t.seatDropNote, style: TextStyle(fontSize: 12, color: AppColors.textMuted, height: 1.6)),
          ],
        ),
      ),
    ),
  );
  if (action == null || !context.mounted) return;
  final uid = self ? null : member.uid;

  if (action.$1 == 'drop') {
    final seg = action.$2;
    final ok = await confirmDialog(context, title: t.seatDropTitle(label(seg)), body: t.seatDropBody, destructive: true);
    if (!ok || !context.mounted) return;
    await runAction(context, () => svc.dropSeat(group.id, seg, memberUid: uid), success: t.seatDropped);
    return;
  }

  final seg = await showSegmentPicker(
    context,
    wardQuarters: group.wardQuarters,
    slots: group.slots,
    taken: taken,
    note: t.seatAddNote,
  );
  if (seg == null || !context.mounted) return;
  // ورا ورد من أوراده: هيتكرر عليه كل دورة. يعرف قبل ما يكمّل.
  final repeated = repeatedNextCycle([...mine, seg], group.slots);
  if (repeated.isNotEmpty) {
    final go = await confirmDialog(
      context,
      title: label(seg),
      body: t.seatsRepeatWarning([for (final s in repeated) label(s)].join(t.listSeparator)),
    );
    if (!go || !context.mounted) return;
  }
  var now = true;
  final ok = await runAction(context, () async {
    now = await svc.addSeat(group.id, seg, memberUid: uid);
  });
  if (ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(now ? t.seatAdded : t.seatAddedLater)));
  }
}
