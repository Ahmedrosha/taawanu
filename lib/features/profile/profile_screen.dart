import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../app.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../services/reading_time.dart';
import '../../services/recitation_player.dart';
import '../../services/tafsir_repository.dart';
import '../../services/auth_service.dart';
import '../../services/user_service.dart';
import '../../theme/app_colors.dart';
import '../../services/prefs.dart';
import '../../widgets/name_dialog.dart';
import '../../widgets/tour.dart';
import '../../widgets/tour_texts.dart';
import '../../widgets/ui.dart';
import '../recap/recap_cards.dart';
import 'mushaf_settings.dart';
import '../../widgets/digits.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final Stream<UserStats> _stats = UserService.instance.stats();
  final _kName = GlobalKey(), _kPoints = GlobalKey(), _kGuide = GlobalKey(), _kMushaf = GlobalKey(), _kReplay = GlobalKey();

  @override
  void initState() {
    super.initState();
    Tour.schedule(context, 'profile', () => [
          TourStep(_kName, tourText(context, 'profile.name'), radius: 24),
          TourStep(_kPoints, tourText(context, 'profile.points')),
          TourStep(_kGuide, tourText(context, 'profile.guide')),
          TourStep(_kMushaf, tourText(context, 'profile.mushaf')),
          TourStep(_kReplay, tourText(context, 'profile.replay')),
        ]);
  }

  Future<void> _editName(BuildContext context, String current) async {
    final t = AppLocalizations.of(context);
    final name = await showNameDialog(context, title: t.editName, current: current);
    if (name == null || !context.mounted) return;
    await runAction(context, () => UserService.instance.updateName(name), success: t.nameUpdated);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final user = AuthService.instance.user;
    return Scaffold(
      appBar: AppBar(title: Text(t.tabProfile, style: const TextStyle(fontWeight: FontWeight.w700))),
      body: StreamBuilder<UserStats>(
        stream: _stats,
        builder: (context, snap) {
          final s = snap.data ?? UserStats.fromMap(null);
          final name = s.name.isNotEmpty ? s.name : (user?.displayName ?? t.defaultUserName);
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
            children: [
              Row(
                children: [
                  Avatar(name: name, photoUrl: user?.photoURL, size: 60),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(name, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                            ),
                            IconButton(
                              key: _kName,
                              tooltip: t.editName,
                              visualDensity: VisualDensity.compact,
                              icon: Icon(Icons.edit_outlined, size: 20, color: AppColors.accent),
                              onPressed: () => _editName(context, name),
                            ),
                          ],
                        ),
                        if (user?.email != null) Text(user!.email!, style: TextStyle(color: AppColors.textMuted)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Container(
                key: _kPoints,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: AppColors.navy, borderRadius: BorderRadius.circular(20)),
                child: Row(
                  children: [
                    Expanded(child: StatTile(value: '${s.points}', label: t.totalPoints, onDark: true)),
                    Expanded(child: StatTile(value: '${s.streak}', label: t.streakCycles, onDark: true)),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.5,
                children: [
                  _Kpi(title: t.commitment, value: s.commitment == null ? '—' : '${s.commitment}%', note: t.onTimeOf(s.onTimeCycles, s.totalCycles)),
                  _Kpi(title: t.longestStreakTitle, value: '${s.longestStreak}', note: t.streakCycles),
                  _Kpi(title: t.quartersReadLabel, value: '${s.quartersRead}', note: t.juzEquivalent((s.quartersRead / 8).toStringAsFixed(s.quartersRead % 8 == 0 ? 0 : 1))),
                  _Kpi(title: t.khatmasLabel, value: '${s.khatmasGroup + s.khatmasPersonal}', note: '${t.groupKhatmas(s.khatmasGroup)} · ${t.personalKhatmas(s.khatmasPersonal)}'),
                ],
              ),
              const SizedBox(height: 12),
              const _ReadingTimeCard(),
              const RecapProfileTile(),
              const SizedBox(height: 22),
              SectionTitle(t.badges),
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final b in _badgeDefs(t)) _Badge(icon: b.$2, label: b.$3, earned: s.badges.contains(b.$1)),
                ],
              ),
              const SizedBox(height: 22),
              Material(
                color: AppColors.surface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: AppColors.border)),
                child: ListTile(
                  leading: Icon(Icons.notifications_active_outlined, color: AppColors.accent),
                  title: Text(t.notificationSettings, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(t.notificationSettingsSub),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/notification-settings'),
                ),
              ),
              const SizedBox(height: 10),
              Material(
                color: AppColors.surface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: AppColors.border)),
                child: ListTile(
                  leading: Icon(Icons.calculate_outlined, color: AppColors.accent),
                  title: Text(t.zakatTitle, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(t.zakatSubtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/zakat'),
                ),
              ),
              const SizedBox(height: 10),
              Material(
                key: _kGuide,
                color: AppColors.surface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: AppColors.border)),
                child: ListTile(
                  leading: Icon(Icons.menu_book_outlined, color: AppColors.accent),
                  title: Text(t.guideTitle, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(t.guideSubtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/guide'),
                ),
              ),
              const SizedBox(height: 10),
              Material(
                key: _kReplay,
                color: AppColors.surface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: AppColors.border)),
                child: ListTile(
                  leading: Icon(Icons.tour_outlined, color: AppColors.accent),
                  title: Text(t.replayTours, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(t.replayToursHint),
                  onTap: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    await Prefs.instance.resetTours();
                    messenger.showSnackBar(SnackBar(content: Text(t.replayToursDone)));
                  },
                ),
              ),
              const SizedBox(height: 10),
              Material(
                color: AppColors.surface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: AppColors.border)),
                child: ListTile(
                  leading: Icon(Icons.info_outline, color: AppColors.accent),
                  title: Text(t.creditsTitle, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(t.creditsSubtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showCredits(context),
                ),
              ),
              const SizedBox(height: 28),
              KeyedSubtree(
                key: _kMushaf,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionTitle(t.mushafSettings),
                    const SizedBox(height: 10),
                    const MushafSettings(),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              SectionTitle(t.appearance),
              const SizedBox(height: 10),
              ValueListenableBuilder<ThemeMode>(
                valueListenable: themeModeNotifier,
                builder: (context, mode, _) => SegmentedButton<ThemeMode>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(value: ThemeMode.system, label: Text(t.themeSystem), icon: const Icon(Icons.brightness_auto_outlined)),
                    ButtonSegment(value: ThemeMode.light, label: Text(t.themeLight), icon: const Icon(Icons.light_mode_outlined)),
                    ButtonSegment(value: ThemeMode.dark, label: Text(t.themeDark), icon: const Icon(Icons.dark_mode_outlined)),
                  ],
                  selected: {mode},
                  onSelectionChanged: (sel) => setAppThemeMode(sel.first),
                ),
              ),
              const SizedBox(height: 28),
              SectionTitle(t.language),
              const SizedBox(height: 10),
              ValueListenableBuilder<Locale>(
                valueListenable: localeNotifier,
                builder: (context, locale, _) => SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'ar', label: Text(t.arabic)),
                    ButtonSegment(value: 'en', label: Text(t.english)),
                  ],
                  selected: {locale.languageCode},
                  onSelectionChanged: (sel) => setAppLocale(Locale(sel.first)),
                ),
              ),
              const SizedBox(height: 28),
              OutlinedButton.icon(
                onPressed: () => AuthService.instance.signOut(),
                icon: const Icon(Icons.logout),
                label: Text(t.signOut),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () async {
                  final ok = await confirmDialog(context, title: t.deleteAccount, body: t.deleteAccountConfirm, destructive: true);
                  if (!ok || !context.mounted) return;
                  final done = await runAction(context, () => UserService.instance.deleteAccount());
                  if (done) await AuthService.instance.signOut();
                },
                child: Text(t.deleteAccount, style: TextStyle(color: AppColors.statusLate)),
              ),
              // رقم الإصدار والبناء، عشان نعرف أنهي نسخة متنزّلة بالظبط.
              FutureBuilder<PackageInfo>(
                future: PackageInfo.fromPlatform(),
                builder: (context, snap) => snap.data == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 8, bottom: 16),
                        child: Text(
                          t.appVersion(snap.data!.version, snap.data!.buildNumber),
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<(String, IconData, String)> _badgeDefs(AppLocalizations t) => [
        ('first_khatma', Icons.menu_book, t.badgeFirstKhatma),
        ('streak_4', Icons.local_fire_department_outlined, t.badgeStreak4),
        ('streak_12', Icons.whatshot, t.badgeStreak12),
        ('starter', Icons.star_outline, t.badgeStarter),
        ('rescuer', Icons.volunteer_activism_outlined, t.badgeRescuer),
        ('personal_khatma', Icons.workspace_premium_outlined, t.badgePersonal),
      ];
}

class _Kpi extends StatelessWidget {
  const _Kpi({required this.title, required this.value, required this.note});

  final String title;
  final String value;
  final String note;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(title, style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
          Text(context.digits(value), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: AppColors.accent)),
          Text(note, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.label, required this.earned});

  final IconData icon;
  final String label;
  final bool earned;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 76,
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: earned ? AppColors.goldTint : AppColors.neutralTint,
              border: Border.all(color: earned ? AppColors.gold : AppColors.statusPending, width: 2),
            ),
            child: Icon(icon, color: earned ? AppColors.goldInk : AppColors.mutedLine),
          ),
          const SizedBox(height: 6),
          Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: earned ? AppColors.text : AppColors.textMuted)),
        ],
      ),
    );
  }
}

/// وقت التلاوة: النهارده، وآخر ٧ أيام، ورسمة لكل يوم.
class _ReadingTimeCard extends StatefulWidget {
  const _ReadingTimeCard();

  @override
  State<_ReadingTimeCard> createState() => _ReadingTimeCardState();
}

class _ReadingTimeCardState extends State<_ReadingTimeCard> {
  @override
  void initState() {
    super.initState();
    ReadingTime.instance.watch();
  }

  static String fmt(AppLocalizations t, int seconds) {
    final m = (seconds / 60).round();
    if (m < 60) return t.minutesShort(m);
    return t.hoursMinutesShort(m ~/ 60, m % 60);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    return ListenableBuilder(
      listenable: ReadingTime.instance,
      builder: (context, _) {
        final week = ReadingTime.instance.lastWeek();
        final today = week.last.$2;
        final total = week.fold(0, (a, b) => a + b.$2);
        final maxS = week.fold(0, (a, b) => b.$2 > a ? b.$2 : a);
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.timer_outlined, color: AppColors.accent, size: 20),
                  const SizedBox(width: 8),
                  Text(t.readingTimeTitle, style: const TextStyle(fontWeight: FontWeight.w700)),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _Num(value: fmt(t, today), label: t.today)),
                  Expanded(child: _Num(value: fmt(t, total), label: t.last7Days)),
                  Expanded(child: _Num(value: fmt(t, total ~/ 7), label: t.dailyAverage)),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 90,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final (d, sec) in week)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Container(
                                height: maxS == 0 ? 3 : (3 + 60 * sec / maxS),
                                decoration: BoxDecoration(
                                  color: d == week.last.$1 ? AppColors.accent : AppColors.navy.withValues(alpha: 0.5),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(DateFormat.E(locale).format(d),
                                  maxLines: 1, overflow: TextOverflow.clip, style: TextStyle(fontSize: 10, color: AppColors.textMuted)),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(t.readingTimeNote, style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
            ],
          ),
        );
      },
    );
  }
}

class _Num extends StatelessWidget {
  const _Num({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Text(value, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
        ],
      );
}

/// المصادر: المصحف والتلاوات والتفسير، وكل مصدر بيتذكر باسمه.
void showCredits(BuildContext context) {
  final t = AppLocalizations.of(context);
  final ar = Localizations.localeOf(context).languageCode == 'ar';
  final lines = [
    t.creditsMushaf,
    t.creditsAudio,
    if (RecitationPlayer.reciters.any((r) => r.id == 'deban_hadr')) t.creditsHadr,
    for (final x in TafsirRepository.tafsirs) ar ? x.sourceAr : x.sourceEn,
  ];
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        children: [
          Text(t.creditsTitle, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
          const SizedBox(height: 10),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(padding: const EdgeInsets.only(top: 7), child: Icon(Icons.circle, size: 6, color: AppColors.accent)),
                  const SizedBox(width: 10),
                  Expanded(child: Text(l, style: const TextStyle(height: 1.5))),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
