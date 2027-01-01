import '../adhkar/adhkar_data.dart' show normalizeArabic;
import '../groups/join_screen.dart' show showJoinWithCode;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../models/group_models.dart';
import '../../models/group_options.dart';
import '../../services/auth_service.dart';
import '../../services/groups_service.dart';
import '../../services/personal_ward.dart';
import '../../services/prefs.dart';
import '../../services/quran_repository.dart';
import '../../services/user_service.dart';
import '../../theme/app_colors.dart';
import '../../services/home_widgets.dart';
import '../../widgets/name_dialog.dart';
import '../messages/messages_screen.dart';
import '../notifications/notifications_screen.dart';
import '../update/update_widgets.dart';
import '../../widgets/ui.dart';
import '../groups/group_board_screen.dart' show FinishAllButton, ReadRequest, TimeLeftChip;
import '../groups/ward_rows.dart';
import '../personal/personal_ward_screen.dart' show personalItemTitle;
import '../prayer/next_prayer_tile.dart';
import '../recap/recap_cards.dart';
import '../shell/home_shell.dart' show shellNavKey;
import '../../widgets/tour.dart';
import '../../widgets/tour_texts.dart';
import '../../widgets/pending_sync_note.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final Stream<UserStats> _stats = UserService.instance.stats().asBroadcastStream();
  late final Stream<List<MyGroup>> _groups = GroupsService.instance.myGroups();
  String _query = '';
  final _search = TextEditingController();
  late final List<String> _pinned = [...Prefs.instance.pinnedGroups];
  late List<String> _order = [...Prefs.instance.groupsOrder];

  /// المثبّت فوق، وبعده الباقي، وكل قسم بالترتيب اللي اتسحب (واللي مترتّبش بييجي بعده زي ما هو).
  List<MyGroup> _sorted(List<MyGroup> groups) {
    int rank(MyGroup g) {
      final i = _order.indexOf(g.id);
      return i < 0 ? _order.length + groups.indexOf(g) : i;
    }

    final out = [...groups]..sort((a, b) => rank(a).compareTo(rank(b)));
    return [...out.where((g) => _pinned.contains(g.id)), ...out.where((g) => !_pinned.contains(g.id))];
  }

  void _togglePin(String id) {
    setState(() => _pinned.contains(id) ? _pinned.remove(id) : _pinned.add(id));
    Prefs.instance.setPinnedGroups(_pinned);
  }

  /// دوسة طويلة على كارت المجموعة: تثبيت فوق أو إلغاؤه.
  void _pinSheet(MyGroup g) {
    final t = AppLocalizations.of(context);
    final on = _pinned.contains(g.id);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(g.name, style: const TextStyle(fontWeight: FontWeight.w700))),
            ListTile(
              leading: Icon(on ? Icons.push_pin_outlined : Icons.push_pin),
              title: Text(on ? t.unpinGroup : t.pinGroup),
              onTap: () {
                Navigator.pop(c);
                _togglePin(g.id);
              },
            ),
          ],
        ),
      ),
    );
  }

  /// ترتيب المجموعات بالسحب (والتثبيت من نفس المكان).
  Future<void> _reorderSheet(List<MyGroup> groups) async {
    final list = _sorted(groups);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, setSheet) {
          final t = AppLocalizations.of(c);
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(c).height * 0.7,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
                    child: Row(
                      children: [
                        Expanded(child: Text(t.groupsReorderTitle, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17))),
                        TextButton(onPressed: () => Navigator.pop(c), child: Text(t.personalReorderDone)),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ReorderableListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      buildDefaultDragHandles: false,
                      itemCount: list.length,
                      onReorderItem: (oldIndex, newIndex) {
                        // newIndex جاي مظبوط بعد شيل البند من مكانه.
                        final g = list.removeAt(oldIndex);
                        list.insert(newIndex.clamp(0, list.length), g);
                        setSheet(() {});
                        setState(() => _order = [for (final x in list) x.id]);
                        Prefs.instance.setGroupsOrder(_order);
                      },
                      itemBuilder: (c, k) {
                        final g = list[k];
                        final on = _pinned.contains(g.id);
                        return Padding(
                          key: ValueKey('go-${g.id}'),
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Container(
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              children: [
                                ReorderableDragStartListener(
                                  index: k,
                                  child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Icon(Icons.drag_handle, color: AppColors.textMuted),
                                  ),
                                ),
                                Expanded(child: Text(g.name, style: const TextStyle(fontWeight: FontWeight.w600))),
                                IconButton(
                                  tooltip: on ? t.unpinGroup : t.pinGroup,
                                  icon: Icon(on ? Icons.push_pin : Icons.push_pin_outlined, color: on ? AppColors.accent : AppColors.textMuted),
                                  onPressed: () {
                                    _togglePin(g.id);
                                    setSheet(() {});
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
  final _kStats = GlobalKey(), _kCard = GlobalKey(), _kRead = GlobalKey(), _kNew = GlobalKey();

  @override
  void initState() {
    super.initState();
    Tour.schedule(context, 'home', () => [
          TourStep(_kStats, tourText(context, 'home.stats')),
          TourStep(_kCard, tourText(context, 'home.card')),
          TourStep(_kRead, tourText(context, 'home.read')),
          TourStep(_kNew, tourText(context, 'home.newGroup')),
          TourStep(shellNavKey, tourText(context, 'home.nav'), padding: 0, radius: 0),
        ], delay: const Duration(milliseconds: 1400));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final authName = AuthService.instance.user?.displayName ?? '';
    return Scaffold(
      body: SafeArea(
        // مش ListView: القايمة الكسولة كانت بتشيل الكروت اللي برا الشاشة وترجع تحمّلها من الأول.
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // التحية والاسم، وجنبهم الرسائل والإشعارات.
            Row(
              key: const ValueKey('greeting'),
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.greeting, style: TextStyle(color: AppColors.textMuted)),
                      StreamBuilder<UserStats>(
                        stream: _stats,
                        builder: (context, snap) {
                          final full = (snap.data?.name.isNotEmpty ?? false) ? snap.data!.name : authName;
                          final name = full.split(' ').first;
                          return Text(name.isEmpty ? t.defaultUserName : name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700));
                        },
                      ),
                    ],
                  ),
                ),
                const MessagesButton(),
                const NotificationBell(),
              ],
            ),
            const SizedBox(height: 16),
            StreamBuilder<UserStats>(
              key: const ValueKey('stats'),
              stream: _stats,
              builder: (context, snap) {
                final s = snap.data ?? UserStats.fromMap(null);
                return Container(
                  key: _kStats,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: AppColors.navy, borderRadius: BorderRadius.circular(20)),
                  child: Row(
                    children: [
                      Expanded(child: StatTile(value: '${s.streak}', label: t.streakCycles, onDark: true)),
                      Expanded(child: StatTile(value: '${s.points}', label: t.pointsWord, onDark: true)),
                      Expanded(child: StatTile(value: s.commitment == null ? '—' : '${s.commitment}%', label: t.commitment, onDark: true)),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
            const NextPrayerTile(),
            // الخانة دي بتفضل موجودة حتى بعد ما الكارت يتقفل، عشان اللي تحتها ميتحركش ويتبني من الأول
            // (بيانات "وردك الحالي" اشتراك بيتعمل مرة واحدة، ولو اتبنى من جديد كان بيفضل يحمّل).
            const KeyedSubtree(key: ValueKey('updateCard'), child: UpdateBanner()),
            // اللي مالوش اسم: كارت يكتب منه اسمه، وبيختفي أول ما يكتبه.
            KeyedSubtree(
              key: const ValueKey('nameCard'),
              child: StreamBuilder<UserStats>(
                stream: _stats,
                builder: (context, snap) {
                  final name = snap.data?.name.trim();
                  if (name == null || (name.isNotEmpty && name != '—')) return const SizedBox.shrink();
                  return const Padding(padding: EdgeInsets.only(top: 12), child: _NameCard());
                },
              ),
            ),
            // ملخص السنة اللي فاتت: في يناير بس، ولو عنده قراءة فيها.
            const KeyedSubtree(key: ValueKey('recapCard'), child: RecapHomeCard()),
            KeyedSubtree(
              key: const ValueKey('guideCard'),
              child: Prefs.instance.guideCardDone
                  ? const SizedBox.shrink()
                  : Padding(padding: const EdgeInsets.only(top: 12), child: _GuideCard(onDone: () => setState(() {}))),
            ),
            const Padding(padding: EdgeInsets.only(top: 12), child: _PersonalWardCard()),
            const SizedBox(height: 20),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SectionTitle(t.yourPortions),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton.icon(onPressed: () => showJoinWithCode(context), icon: const Icon(Icons.link), label: Text(t.joinCodeShort)),
                    TextButton.icon(
                        key: _kNew, onPressed: () => context.push('/create-group'), icon: const Icon(Icons.add), label: Text(t.newGroup)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            StreamBuilder<List<MyGroup>>(
              key: const ValueKey('groups'),
              stream: _groups,
              builder: (context, snap) {
                if (!snap.hasData) return const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()));
                final groups = snap.data!;
                if (groups.isEmpty) {
                  return AppCard(
                    child: Column(
                      children: [
                        Text(t.homeNoGroups, textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMuted)),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: () => context.go('/explore'), child: Text(t.explore)),
                      ],
                    ),
                  );
                }
                final key = normalizeArabic(_query.trim().toLowerCase());
                final sorted = _sorted(groups);
                final shown = key.isEmpty ? sorted : [for (final g in sorted) if (normalizeArabic(g.name.toLowerCase()).contains(key)) g];
                return Column(
                  children: [
                    // البحث بيظهر لما المجموعات تبقى أكتر من ٣.
                    if (groups.length > 3 || _query.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TextField(
                          controller: _search,
                          onChanged: (v) => setState(() => _query = v),
                          decoration: InputDecoration(
                            hintText: t.searchMyGroups,
                            prefixIcon: const Icon(Icons.search),
                            isDense: true,
                            suffixIcon: _query.isEmpty
                                ? null
                                : IconButton(
                                    icon: const Icon(Icons.close),
                                    onPressed: () => setState(() {
                                      _query = '';
                                      _search.clear();
                                    })),
                          ),
                        ),
                      ),
                    // الترتيب بالسحب (لو فيه أكتر من مجموعة). والتثبيت بدوسة طويلة على الكارت.
                    if (groups.length > 1 && _query.isEmpty)
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton.icon(
                          onPressed: () => _reorderSheet(groups),
                          icon: const Icon(Icons.swap_vert, size: 18),
                          label: Text(t.personalReorder),
                          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                        ),
                      ),
                    if (shown.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(t.noGroupsMatch, style: TextStyle(color: AppColors.textMuted)),
                      ),
                    for (final (i, g) in shown.indexed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        // المفتاح بالمجموعة: لو الترتيب اتغيّر، كل كارت يفضل بحالته وبياناته.
                        child: _HomeGroupCard(
                          key: ValueKey(g.id),
                          groupId: g.id,
                          cardKey: i == 0 ? _kCard : null,
                          readKey: i == 0 ? _kRead : null,
                          pinned: _pinned.contains(g.id),
                          onLongPress: () => _pinSheet(g),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
          ),
        ),
      ),
    );
  }
}

/// وردي الشخصي: التقدم النهارده، وبالضغط تفتح الصفحة الكاملة.
class _PersonalWardCard extends StatefulWidget {
  const _PersonalWardCard();

  @override
  State<_PersonalWardCard> createState() => _PersonalWardCardState();
}

class _PersonalWardCardState extends State<_PersonalWardCard> {
  final _ward = PersonalWard.instance;
  late final Future<QuranData> _quran = QuranRepository.instance.load();

  @override
  void initState() {
    super.initState();
    _ward.addListener(_changed);
    _ward.loadAdhkar();
    _ward.sync();
  }

  @override
  void dispose() {
    _ward.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final en = Localizations.localeOf(context).languageCode == 'en';
    final today = _ward.today();
    final done = _ward.doneCount;
    final left = [for (final i in today) if (!_ward.isDone(i)) i];
    return FutureBuilder<QuranData>(
      future: _quran,
      builder: (context, snap) {
        final names = [for (final i in left.take(3)) personalItemTitle(t, i, snap.data, _ward.adhkarCategories, en)];
        return InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () async {
            await context.push('/personal-ward');
            if (mounted) setState(() {});
          },
          child: AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(t.personalWard, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                    if (today.isNotEmpty)
                      Text(t.personalProgress(done, today.length), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.statusDone)),
                    Icon(Icons.chevron_right, color: AppColors.textMuted),
                  ],
                ),
                const SizedBox(height: 6),
                if (today.isNotEmpty) ...[
                  ProgressLine(value: done / today.length),
                  const SizedBox(height: 6),
                ],
                Text(
                  today.isEmpty ? t.personalWardSub : (left.isEmpty ? t.personalProgress(done, today.length) : t.personalLeft(names.join(' · '))),
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HomeGroupCard extends StatefulWidget {
  const _HomeGroupCard({super.key, required this.groupId, this.cardKey, this.readKey, this.pinned = false, this.onLongPress});

  final String groupId;

  /// مثبّتة فوق (بتبان بدبوس)، ودوسة طويلة للتثبيت.
  final bool pinned;
  final VoidCallback? onLongPress;

  /// مفاتيح الجولة التعريفية (لأول كارت بس).
  final GlobalKey? cardKey, readKey;

  @override
  State<_HomeGroupCard> createState() => _HomeGroupCardState();
}

class _HomeGroupCardState extends State<_HomeGroupCard> {
  late final Stream<Group?> _group = GroupsService.instance.group(widget.groupId);

  // ورد الدورة الحالية: اشتراك واحد لكل دورة، مش جديد مع كل تحديث في المجموعة.
  int? _cycleN;
  Stream<Assignment?>? _mine;

  // أوراده الثابتة التانية في الدورة (للمجموعات اللي بتسمح بأكتر من ورد بس).
  Stream<List<Portion>>? _seats;

  Stream<Assignment?> _mineFor(Group g) {
    if (_cycleN != g.currentCycle || _mine == null) {
      _cycleN = g.currentCycle;
      _mine = GroupsService.instance.myAssignment(g.id, g.currentCycle);
      _seats = g.seatLimit > 1 ? GroupsService.instance.mySeatPortions(g.id, g.currentCycle) : null;
    }
    return _mine!;
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return KeyedSubtree(
      key: widget.cardKey,
      child: StreamBuilder<Group?>(
      stream: _group,
      builder: (context, gSnap) {
        final g = gSnap.data;
        if (g == null) return const SizedBox.shrink();
        final subtitle = '${g.isPrivate ? t.typePrivateShort : t.typePublicShort} · ${wardLabel(t, g.wardQuarters)}';
        return InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => context.push('/group/${g.id}'),
          onLongPress: widget.onLongPress,
          child: AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (widget.pinned) ...[Icon(Icons.push_pin, size: 16, color: AppColors.accent), const SizedBox(width: 6)],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(g.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                          Text(subtitle, style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
                        ],
                      ),
                    ),
                    if (g.isActive && g.nextCycleAt != null) TimeLeftChip(endsAt: g.nextCycleAt!),
                  ],
                ),
                const SizedBox(height: 12),
                if (!g.isActive)
                  Text(t.khatmaNotStarted, style: TextStyle(color: AppColors.accent, fontWeight: FontWeight.w600))
                else
                  StreamBuilder<Assignment?>(
                    stream: _mineFor(g),
                    builder: (context, aSnap) {
                      final a = aSnap.data;
                      // لسه بيحمّل: مكان فاضي بدل "ملكش ورد" اللي كان بيظهر لحظة.
                      if (a == null && aSnap.connectionState == ConnectionState.waiting) return const SizedBox(height: 60);
                      // ويدجت "وردي" على الشاشة الرئيسية للموبايل.
                      HomeWidgets.instance.setWard(g, a);
                      final single = a == null
                          ? Text(t.noPortionThisCycle, style: TextStyle(color: AppColors.textMuted))
                          : null;
                      // معاه أكتر من ورد ثابت: كل الأوراد في سطور مضغوطة، زي صفحة المجموعة.
                      if (_seats != null) {
                        return StreamBuilder<List<Portion>>(
                          stream: _seats,
                          builder: (context, sSnap) {
                            final seats = sSnap.data ?? const <Portion>[];
                            if (seats.isEmpty && a == null) return single!;
                            if (seats.isEmpty) return _single(context, t, g, a!);
                            return WardRows(group: g, assignment: a, seats: seats);
                          },
                        );
                      }
                      if (a == null) return single!;
                      return _single(context, t, g, a);
                    },
                  ),
              ],
            ),
          ),
        );
      },
      ),
    );
  }

  /// ورد واحد: الشكل المعتاد.
  Widget _single(BuildContext context, AppLocalizations t, Group g, Assignment a) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Text(rangeLabel(t, a.fromQuarter, a.toQuarter),
                                  style: Theme.of(context).textTheme.titleLarge?.copyWith(color: AppColors.accent, fontWeight: FontWeight.w700)),
                              const Spacer(),
                              if (a.isDone) StatusPill(label: t.portionDone, color: AppColors.statusDone),
                            ],
                          ),
                          RangeAyahsText(from: a.fromQuarter, to: a.toQuarter),
                          const SizedBox(height: 10),
                          ProgressLine(value: a.progress),
                          const SizedBox(height: 6),
                          Text(t.quartersProgress(a.quartersRead, a.quarterCount), style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                          PendingSyncNote(groupId: g.id),
                          if (!a.isDone && !a.closed) ...[
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              key: widget.readKey,
                              onPressed: () => context.push('/read', extra: ReadRequest.regular(group: g, assignment: a)),
                              icon: const Icon(Icons.menu_book_outlined),
                              label: Text(a.quartersRead > 0 ? t.continueReading : t.readNow),
                            ),
                            const SizedBox(height: 8),
                            FinishAllButton(groupId: g.id, assignment: a),
                          ],
                        ],
                      );
  }
}

/// كارت للمستخدم الجديد: بيفتح دليل الاستخدام، وبيختفي بعد ما يتفتح أو يتقفل.
/// كارت للي مالوش اسم: أعضاء مجموعته مش هيعرفوه غير لما يكتب اسمه.
class _NameCard extends StatelessWidget {
  const _NameCard();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    Future<void> edit() async {
      final name = await showNameDialog(context, title: t.editName);
      if (name == null || !context.mounted) return;
      await runAction(context, () => UserService.instance.updateName(name), success: t.nameUpdated);
    }

    return Material(
      color: AppColors.goldTint,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: edit,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              Icon(Icons.badge_outlined, color: AppColors.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t.nameCardTitle, style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(t.nameCardBody, style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 16)),
                onPressed: edit,
                child: Text(t.nameCardButton),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GuideCard extends StatelessWidget {
  const _GuideCard({required this.onDone});

  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Material(
      color: AppColors.goldTint,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () async {
          context.push('/guide');
          await Prefs.instance.setGuideCardDone();
          onDone();
        },
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 4, 12),
          child: Row(
            children: [
              Icon(Icons.menu_book_outlined, color: AppColors.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t.guideCardTitle, style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(t.guideCardBody, style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
                  ],
                ),
              ),
              IconButton(
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                icon: const Icon(Icons.close, size: 20),
                onPressed: () async {
                  await Prefs.instance.setGuideCardDone();
                  onDone();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
