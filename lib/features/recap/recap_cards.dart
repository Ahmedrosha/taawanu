import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../models/year_recap.dart';
import '../../theme/app_colors.dart';
import 'recap_screen.dart';

/// آخر ملخص سنة لصاحب الحساب.
Stream<YearRecap?> _latestRecap() {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) return Stream.value(null);
  return FirebaseFirestore.instance
      .collection('users')
      .doc(uid)
      .collection('recaps')
      .orderBy('year', descending: true)
      .limit(1)
      .snapshots()
      .map((s) => s.docs.isEmpty ? null : YearRecap.fromMap(s.docs.first.data()));
}

/// في الرئيسية: في يناير بس.
class RecapHomeCard extends StatelessWidget {
  const RecapHomeCard({super.key});

  @override
  Widget build(BuildContext context) => _RecapTile(visible: (r) => r.showOnHome(DateTime.now()), highlighted: true);
}

/// في حسابي: طول السنة.
class RecapProfileTile extends StatelessWidget {
  const RecapProfileTile({super.key});

  @override
  Widget build(BuildContext context) => _RecapTile(visible: (_) => true, highlighted: false);
}

class _RecapTile extends StatefulWidget {
  const _RecapTile({required this.visible, required this.highlighted});

  final bool Function(YearRecap) visible;
  final bool highlighted;

  @override
  State<_RecapTile> createState() => _RecapTileState();
}

class _RecapTileState extends State<_RecapTile> {
  late final Stream<YearRecap?> _recap = _latestRecap();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return StreamBuilder<YearRecap?>(
      stream: _recap,
      builder: (context, snap) {
        final r = snap.data;
        if (r == null || !widget.visible(r)) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Material(
            color: widget.highlighted ? AppColors.goldTint : AppColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(widget.highlighted ? 20 : 14),
              side: BorderSide(color: widget.highlighted ? AppColors.gold : AppColors.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Icon(Icons.auto_stories_outlined, color: AppColors.accent),
              title: Text(t.recapTitle('${r.year}'), style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(t.recapCardSub),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context, rootNavigator: true)
                  .push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => RecapScreen(recap: r))),
            ),
          ),
        );
      },
    );
  }
}
