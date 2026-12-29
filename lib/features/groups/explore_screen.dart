import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../models/group_models.dart';
import '../../models/group_options.dart';
import '../../services/groups_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/ui.dart';
import '../adhkar/adhkar_data.dart' show normalizeArabic;
import 'join_screen.dart' show showJoinWithCode;

class ExploreScreen extends StatefulWidget {
  const ExploreScreen({super.key});

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  late Future<List<Group>> _groups = GroupsService.instance.explorePublic();
  CycleUnit? _filter;
  int? _ward;

  /// 'recent' الأحدث | 'name' الاسم | 'free' خانات فاضية أكتر.
  String _sort = 'recent';

  /// عكس الترتيب (الأقدم أول، أو الاسم من الآخر، أو الخانات الأقل).
  bool _reverse = false;
  String _query = '';
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<Group> _apply(List<Group> all) {
    final key = normalizeArabic(_query.trim().toLowerCase());
    final out = [
      for (final g in all)
        if ((_filter == null || g.cycleUnit == _filter!.name) &&
            (_ward == null || g.wardQuarters == _ward) &&
            (key.isEmpty || normalizeArabic(g.name.toLowerCase()).contains(key)))
          g,
    ];
    switch (_sort) {
      case 'name':
        out.sort((a, b) => a.name.compareTo(b.name));
      case 'free':
        out.sort((a, b) => (b.slots - b.memberCount).compareTo(a.slots - a.memberCount));
      default:
        final old = DateTime(2000);
        out.sort((a, b) => (b.createdAt ?? old).compareTo(a.createdAt ?? old));
    }
    return _reverse ? out.reversed.toList() : out;
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(t.explore, style: const TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          TextButton.icon(onPressed: () => showJoinWithCode(context), icon: const Icon(Icons.link), label: Text(t.joinCodeShort)),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          setState(() => _groups = GroupsService.instance.explorePublic());
          await _groups;
        },
        child: FutureBuilder<List<Group>>(
          future: _groups,
          builder: (context, snap) {
            if (snap.hasError) return ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text(t.actionFailed))]);
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final all = snap.data!;
            final groups = _apply(all);
            final wards = all.map((g) => g.wardQuarters).toSet().toList()..sort();
            final sortLabel = switch (_sort) { 'name' => t.sortName, 'free' => t.sortFree, _ => t.sortRecent };
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                TextField(
                  controller: _search,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: t.searchGroups,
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
                const SizedBox(height: 10),
                // مدة الدورة.
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(label: Text(t.all), selected: _filter == null, onSelected: (_) => setState(() => _filter = null)),
                    for (final u in CycleUnit.values)
                      ChoiceChip(label: Text(cycleUnitLabel(t, u)), selected: _filter == u, onSelected: (_) => setState(() => _filter = u)),
                  ],
                ),
                // حجم الورد (لو فيه أكتر من حجم)، والترتيب.
                Row(
                  children: [
                    Expanded(
                      child: wards.length < 2
                          ? const SizedBox.shrink()
                          : SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final w in wards)
                                    Padding(
                                      padding: const EdgeInsetsDirectional.only(end: 8),
                                      child: ChoiceChip(
                                        label: Text(wardLabel(t, w)),
                                        selected: _ward == w,
                                        onSelected: (_) => setState(() => _ward = _ward == w ? null : w),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: t.sortBy,
                      // نفس الاختيار تاني: يعكس الترتيب.
                      onSelected: (v) => setState(() {
                        _reverse = v == _sort ? !_reverse : false;
                        _sort = v;
                      }),
                      itemBuilder: (_) => [
                        PopupMenuItem(value: 'recent', child: Text(t.sortRecent)),
                        PopupMenuItem(value: 'name', child: Text(t.sortName)),
                        PopupMenuItem(value: 'free', child: Text(t.sortFree)),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.sort, size: 18, color: AppColors.accent),
                          const SizedBox(width: 4),
                          Text(sortLabel, style: TextStyle(fontSize: 12, color: AppColors.accent, fontWeight: FontWeight.w600)),
                        ]),
                      ),
                    ),
                    IconButton(
                      tooltip: t.sortReverse,
                      visualDensity: VisualDensity.compact,
                      icon: Icon(_reverse ? Icons.arrow_upward : Icons.arrow_downward, size: 18, color: AppColors.accent),
                      onPressed: () => setState(() => _reverse = !_reverse),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (groups.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(all.isEmpty ? t.exploreEmpty : t.noGroupsMatch, textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMuted)),
                  ),
                for (final g in groups)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text(g.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                              StatusPill(label: t.freeSlots(g.slots - g.memberCount), color: AppColors.accent, light: true),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${wardLabel(t, g.wardQuarters)} · ${g.cycleCount == 1 ? '' : '${g.cycleCount} '}${cycleUnitLabel(t, CycleUnit.values.byName(g.cycleUnit))}',
                            style: TextStyle(fontSize: 13, color: AppColors.textMuted),
                          ),
                          const SizedBox(height: 10),
                          ProgressLine(value: g.memberCount / g.slots),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Text(t.membersCount(g.memberCount, g.slots), style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                              const Spacer(),
                              Text(t.khatmasCount(g.khatmasCompleted), style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                            ],
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton(onPressed: () => context.push('/public/${g.id}'), child: Text(t.detailsAndJoin)),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
