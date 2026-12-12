import 'package:flutter/material.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../services/prefs.dart';
import '../../services/recitation_player.dart';
import '../../theme/app_colors.dart';

/// شريط التلاوة تحت القارئ: القارئ، والسابق والتالي، والتشغيل، والتحميل، والإيقاف.
class RecitationBar extends StatelessWidget {
  const RecitationBar({super.key, required this.ayahs, required this.onRestart, this.reciterKey, this.downloadKey});

  /// مفاتيح الجولة التعريفية.
  final GlobalKey? reciterKey, downloadKey;

  /// الآيات اللي هتتحمّل (من الآية الحالية لآخر الربع).
  final List<(int, int)> Function() ayahs;

  /// إعادة التشغيل من الآية الحالية (بعد تغيير القارئ أو التكرار).
  final Future<void> Function({(int, int)? from}) onRestart;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final audio = RecitationPlayer.instance;
    final ar = Localizations.localeOf(context).languageCode != 'en';
    final r = audio.reciter;
    final reciterTile = InkWell(
              key: reciterKey,
              borderRadius: BorderRadius.circular(10),
              onTap: () => _settings(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.record_voice_over_outlined, size: 18, color: AppColors.accent),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(reciterName(t, r, ar),
                          overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text)),
                    ),
                    if (audio.repeat != 1) ...[
                      const SizedBox(width: 4),
                      Icon(Icons.repeat_one, size: 16, color: AppColors.accent),
                    ],
                  ],
                ),
              ),
            );
    final controls = <Widget>[
          // سرعة الاستماع: كل ضغطة السرعة اللي بعدها (١ ← ١٫٢٥ ← … ← ٢ ← ١).
          Tooltip(
            message: t.playbackSpeed,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: audio.cycleSpeed,
              child: Container(
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  _speedLabel(audio.speed, ar),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: audio.speed == 1 ? AppColors.textMuted : AppColors.accent,
                  ),
                ),
              ),
            ),
          ),
          IconButton(tooltip: t.previousAyah, onPressed: audio.previous, icon: const Icon(Icons.skip_previous), visualDensity: VisualDensity.compact),
          IconButton.filled(
            tooltip: audio.playing ? t.pause : t.listen,
            // وقفت آخر الربع: بتكمّل لوحدها بعد "خلصت الربع ده".
            onPressed: audio.waiting ? null : (audio.playing ? audio.pause : audio.resume),
            icon: Icon(audio.playing ? Icons.pause : Icons.play_arrow),
          ),
          IconButton(tooltip: t.nextAyah, onPressed: audio.next, icon: const Icon(Icons.skip_next), visualDensity: VisualDensity.compact),
          ListenableBuilder(
            listenable: Listenable.merge([audio, audio.downloadProgress]),
            builder: (context, _) {
              final p = audio.downloadProgress.value;
              return p != null
                ? SizedBox(width: 40, height: 40, child: Padding(padding: const EdgeInsets.all(10), child: CircularProgressIndicator(value: p, strokeWidth: 2.5)))
                : audio.downloadedNow(ayahs()) == true
                    // الورد كله متحمّل: علامة صح، والضغط عليها بيفكّر إنه بيشتغل من غير نت.
                    ? IconButton(
                        key: downloadKey,
                        tooltip: t.audioDownloaded,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t.audioDownloaded))),
                        icon: Icon(Icons.download_done, color: AppColors.statusDone),
                      )
                    : IconButton(
                    key: downloadKey,
                    tooltip: t.downloadPortionAudio,
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      final ok = await audio.download(ayahs());
                      messenger.showSnackBar(SnackBar(content: Text(ok ? t.audioDownloaded : t.downloadFailed)));
                    },
                    icon: const Icon(Icons.download_for_offline_outlined),
                  );
            },
          ),
          IconButton(tooltip: t.stopRecitation, onPressed: audio.stop, icon: const Icon(Icons.close), visualDensity: VisualDensity.compact),
    ];
    final bar = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      // مكان ضيق (العمود الجانبي والموبايل بالعرض): اسم القارئ فوق والأزرار تحته.
      child: LayoutBuilder(
        builder: (context, c) => c.maxWidth < 380
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  reciterTile,
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: controls),
                ],
              )
            : Row(children: [Expanded(child: reciterTile), ...controls]),
      ),
    );
    // الشاشات العريضة (الفولد مفتوح، التابلت): الشريط بعرض مناسب في النص.
    final shown = Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: bar));
    if (!audio.waiting) return shown;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(t.recitationWaiting, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: AppColors.accent, fontWeight: FontWeight.w600)),
        ),
        shown,
      ],
    );
  }

  static String _speedLabel(double s, bool ar) {
    final n = s == s.roundToDouble() ? s.toInt().toString() : s.toString();
    if (!ar) return '$n×';
    return '${n.replaceAll('.', '٫').split('').map((c) => '0123456789'.contains(c) ? '٠١٢٣٤٥٦٧٨٩'[int.parse(c)] : c).join()}×';
  }

  /// اختيار القارئ وعدد التكرار.
  Future<void> _settings(BuildContext context) async {
    final t = AppLocalizations.of(context);
    final ar = Localizations.localeOf(context).languageCode != 'en';
    final audio = RecitationPlayer.instance;
    final current = audio.reciter.id;
    Widget tile(Reciter r) => Builder(
          builder: (context) => ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(
              current == r.id ? Icons.radio_button_checked : Icons.radio_button_unchecked,
              color: current == r.id ? AppColors.navy : AppColors.textMuted,
            ),
            title: Text(
              reciterName(t, r, ar),
              style: const TextStyle(fontSize: 15),
            ),
            subtitle: r.lowQuality || r.source != null
                ? Text(
                    [if (r.source != null) t.reciterSource(r.source!), if (r.lowQuality) t.reciterLowQuality].join(' · '),
                    style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                  )
                : null,
            onTap: () async {
              await Prefs.instance.setReciterId(r.id);
              if (context.mounted) Navigator.pop(context, true);
            },
          ),
        );
    final changed = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            children: [
              Text(t.reciter, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              // القارئ الحالي فوق، وبعده القرّاء مقسمين: مرتّل، مجوّد، تعليم.
              tile(audio.reciter),
              for (final (style, label) in [
                (ReciterStyle.murattal, t.reciterMurattal),
                (ReciterStyle.mujawwad, t.reciterMujawwad),
                (ReciterStyle.teaching, t.reciterTeaching),
                (ReciterStyle.hadr, t.reciterHadr),
              ]) ...[
                if (RecitationPlayer.reciters.any((r) => r.style == style && r.id != audio.reciter.id))
                  Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 2),
                  child: Text(label, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.accent)),
                ),
                for (final r in RecitationPlayer.reciters)
                  if (r.style == style && r.id != audio.reciter.id) tile(r),
              ],
              const SizedBox(height: 8),
              Text(t.repeatAyah, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final n in const [1, 3, 5, 0])
                    ChoiceChip(
                      label: Text(n == 0 ? t.repeatForever : t.repeatTimes(n)),
                      selected: audio.repeat == n,
                      showCheckmark: false,
                      selectedColor: AppColors.navy,
                      labelStyle: TextStyle(color: audio.repeat == n ? Colors.white : AppColors.text),
                      onSelected: (_) async {
                        await Prefs.instance.setRecitationRepeat(n);
                        if (context.mounted) Navigator.pop(context, true);
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (changed == true) await onRestart(from: audio.current);
  }
}

/// اسم القارئ، و"مجوّد" جنبه عشان ما يتلخبطش مع تلاوته المرتّلة.
String reciterName(AppLocalizations t, Reciter r, bool ar) {
  final n = ar ? r.nameAr : r.nameEn;
  return switch (r.style) {
    ReciterStyle.mujawwad => '$n · ${t.reciterMujawwad}',
    ReciterStyle.hadr => '$n · ${t.reciterHadr}',
    _ => n,
  };
}
