import 'package:cloud_firestore/cloud_firestore.dart';

int _int(Object? v, [int fallback = 0]) => (v as num?)?.toInt() ?? fallback;
DateTime? _date(Object? v) => v is Timestamp ? v.toDate() : null;

class Group {
  const Group({
    required this.id,
    required this.name,
    required this.type,
    required this.wardQuarters,
    required this.slots,
    required this.cycleCount,
    required this.cycleUnit,
    required this.cycleStartDay,
    required this.cycleStartHour,
    required this.cycleStartDayOfMonth,
    required this.lateDefault,
    this.formerNames = const {},
    required this.adminId,
    required this.memberCount,
    required this.status,
    required this.currentCycle,
    required this.isOpen,
    this.maxClaims = 0,
    this.maxSeats = 1,
    required this.khatmasCompleted,
    this.nextCycleAt,
    this.createdAt,
  });

  final String id;
  final String name;
  final String type;
  final int wardQuarters;
  final int slots;
  final int cycleCount;
  final String cycleUnit;
  final int cycleStartDay;
  final int cycleStartHour;
  final int cycleStartDayOfMonth;
  final String lateDefault;

  /// أسامي الأعضاء اللي خرجوا (للخرايط القديمة).
  final Map<String, String> formerNames;
  final String adminId;
  final int memberCount;
  final String status;
  final int currentCycle;
  final bool isOpen;

  /// أقصى عدد أوراد إضافية العضو يتطوع بيها ولسه ماخلّصهاش (٠ = من غير حد).
  final int maxClaims;

  /// أقصى عدد أوراد ثابتة للعضو (الأدمن بيحدده، والافتراضي ١).
  final int maxSeats;

  /// الحد الفعلي: إعداد الأدمن جوه سقف الـ٦ أجزاء.
  int get seatLimit => maxSeats.clamp(1, seatCap(wardQuarters));
  final int khatmasCompleted;
  final DateTime? nextCycleAt;
  final DateTime? createdAt;

  bool get isPrivate => type == 'private';
  bool get isActive => status == 'active';
  bool get isFull => memberCount >= slots;

  factory Group.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return Group(
      id: doc.id,
      name: (d['name'] as String?) ?? '',
      type: (d['type'] as String?) ?? 'private',
      wardQuarters: _int(d['wardQuarters'], 8),
      slots: _int(d['slots'], 30),
      cycleCount: _int(d['cycleCount'], 1),
      cycleUnit: (d['cycleUnit'] as String?) ?? 'week',
      cycleStartDay: _int(d['cycleStartDay'], 5),
      cycleStartHour: _int(d['cycleStartHour'], 6),
      cycleStartDayOfMonth: _int(d['cycleStartDayOfMonth'], 1),
      lateDefault: (d['lateDefault'] as String?) ?? 'ask',
      formerNames: {
        for (final e in ((d['formerNames'] as Map?) ?? const {}).entries)
          if (e.key is String && e.value is String) e.key as String: e.value as String,
      },
      adminId: (d['adminId'] as String?) ?? '',
      memberCount: _int(d['memberCount'], 1),
      status: (d['status'] as String?) ?? 'forming',
      currentCycle: _int(d['currentCycle']),
      isOpen: (d['isOpen'] as bool?) ?? true,
      maxClaims: _int(d['maxClaims']),
      maxSeats: _int(d['maxSeats'], 1),
      khatmasCompleted: _int(d['khatmasCompleted']),
      nextCycleAt: _date(d['nextCycleAt']),
      createdAt: _date(d['createdAt']),
    );
  }
}

class Member {
  const Member({
    required this.uid,
    required this.role,
    required this.slot,
    this.extraSlots = const [],
    required this.name,
    this.photoUrl,
    required this.points,
    this.joinedAt,
    this.nowSegCycle,
    this.nowSeg,
  });

  final String uid;
  final String role;
  final int slot;

  /// مقاعد ثابتة إضافية (عضو له أكتر من ورد كل دورة).
  final List<int> extraSlots;

  /// مقاعده كلها: الأساسي وبعده الإضافية.
  List<int> get seats => [slot, for (final s in extraSlots) if (s != slot) s];

  /// لو الأدمن غيّر ورد العضو بعد ما بدأ يقرا: الورد الحالي لحد آخر الدورة دي.
  final int? nowSegCycle;
  final int? nowSeg;
  final String name;
  final String? photoUrl;
  final int points;

  /// تاريخ الانضمام للمجموعة.
  final DateTime? joinedAt;

  /// العضو مالوش اسم (دخل بحساب مخفي الاسم).
  bool get hasNoName => name.trim().isEmpty || name.trim() == '—';

  bool get isAdmin => role == 'admin';
  bool get isManager => role == 'admin' || role == 'assistant';

  factory Member.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return Member(
      uid: doc.id,
      role: (d['role'] as String?) ?? 'member',
      slot: _int(d['slot']),
      extraSlots: [for (final s in (d['extraSlots'] as List?) ?? const []) if (s is num) s.toInt()],
      name: (d['name'] as String?) ?? '—',
      photoUrl: d['photoUrl'] as String?,
      points: _int(d['points']),
      joinedAt: (d['joinedAt'] as Timestamp?)?.toDate(),
      nowSegCycle: ((d['nowSegment'] as Map?)?['cycle'] as num?)?.toInt(),
      nowSeg: ((d['nowSegment'] as Map?)?['seg'] as num?)?.toInt(),
    );
  }
}

class Segment {
  const Segment({required this.seg, required this.uid, required this.status, this.read});

  final int seg;
  final String? uid;
  final String status; // pending | in_progress | done | late | open

  /// الأرباع اللي اتقرت من الورد (null في البيانات القديمة).
  final int? read;
}

class Cycle {
  const Cycle({
    required this.number,
    required this.startedAt,
    required this.endsAt,
    required this.segments,
    required this.remainingQuarters,
    required this.khatmaComplete,
  });

  final int number;
  final DateTime? startedAt;
  final DateTime? endsAt;
  final List<Segment> segments;
  final int remainingQuarters;
  final bool khatmaComplete;

  int get doneSegments => segments.where((s) => s.status == 'done').length;

  factory Cycle.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    final raw = (d['segments'] as List?) ?? const [];
    return Cycle(
      number: _int(d['number']),
      startedAt: _date(d['startedAt']),
      endsAt: _date(d['endsAt']),
      segments: [
        for (final s in raw)
          if (s is Map)
            Segment(seg: _int(s['seg']), uid: s['uid'] as String?, status: (s['status'] as String?) ?? 'pending',
                read: (s['read'] as num?)?.toInt()),
      ],
      remainingQuarters: _int(d['remainingQuarters'], 240),
      khatmaComplete: (d['khatmaComplete'] as bool?) ?? false,
    );
  }
}

class Assignment {
  const Assignment({
    required this.fromQuarter,
    required this.toQuarter,
    required this.quarterCount,
    required this.quartersRead,
    required this.status,
    required this.closed,
    this.recordedBy,
  });

  final int fromQuarter;
  final int toQuarter;
  final int quarterCount;
  final int quartersRead;
  final String status;
  final bool closed;
  /// لو الأدمن أو المساعد هو اللي سجّل التقدم.
  final String? recordedBy;

  bool get isDone => status == 'done';
  double get progress => quarterCount == 0 ? 0 : quartersRead / quarterCount;

  /// نفس الورد بقراءة اتسجلت على الموبايل ولسه ما اتبعتتش (من غير نت).
  Assignment withRead(int q) => Assignment(
        fromQuarter: fromQuarter,
        toQuarter: toQuarter,
        quarterCount: quarterCount,
        quartersRead: q,
        status: q >= quarterCount ? 'done' : (q > 0 ? 'in_progress' : 'pending'),
        closed: closed,
        recordedBy: recordedBy,
      );

  factory Assignment.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return Assignment(
      fromQuarter: _int(d['fromQuarter'], 1),
      toQuarter: _int(d['toQuarter'], 1),
      quarterCount: _int(d['quarterCount'], 1),
      quartersRead: _int(d['quartersRead']),
      status: (d['status'] as String?) ?? 'pending',
      closed: (d['closed'] as bool?) ?? false,
      recordedBy: d['recordedBy'] as String?,
    );
  }
}

class Portion {
  const Portion({
    required this.id,
    required this.cycle,
    required this.fromQuarter,
    required this.toQuarter,
    required this.quarterCount,
    required this.assignee,
    required this.status,
    required this.origin,
    this.quartersRead = 0,
    this.recordedBy,
    this.doneCycle,
    this.claimed = false,
    this.originalUid,
    this.late = false,
  });

  final String id;
  final int cycle;
  final int fromQuarter;
  final int toQuarter;
  final int quarterCount;
  final String? assignee;
  final String status; // open | assigned | done
  final String origin; // empty | carry | distribute | volunteer | ask | left
  final int quartersRead;
  final String? recordedBy;
  /// الدورة اللي الورد خلص فيها (عشان يفضل ظاهر لحد آخرها).
  final int? doneCycle;

  /// العضو اتطوع بيه بنفسه (مش الأدمن اللي حدده ولا اترحّل له).
  final bool claimed;

  /// صاحب الورد الأصلي (للمترحّل، ولورد المقعد الثابت).
  final String? originalUid;

  /// ورد مقعد ثابت اتأخر عن دورته.
  final bool late;

  /// ورد مقعد ثابت إضافي لعضو (ورده هو كل دورة، مش تطوع).
  bool get isSeat => origin == 'seat';

  bool get isOpen => status == 'open';
  bool get isDone => status == 'done';

  /// ورد متأخر واقف لحد ما الأدمن يقرر فيه (إعداد "اسألني كل مرة").
  bool get isPending => status == 'pending';

  /// حد اتطوع بالورد ده؟ [owner] هو صاحب الخانة في خريطة دورته.
  /// ورد عضو اتأخر وخده غيره، أو خانة فاضية العضو خدها بنفسه (السيرفر ساعتها بيكتب اسمه على الخانة
  /// كأنها ورده). الخانة الفاضية اللي الأدمن حددها لعضو مش تطوع.
  bool isVolunteered(String? owner) =>
      assignee != null && (assignee != owner || (claimed && (origin == 'empty' || origin == 'left') && assignee != originalUid));

  /// نفس الورد بقراءة اتسجلت على الموبايل ولسه ما اتبعتتش (من غير نت).
  Portion withRead(int q) => Portion(
        id: id,
        cycle: cycle,
        fromQuarter: fromQuarter,
        toQuarter: toQuarter,
        quarterCount: quarterCount,
        assignee: assignee,
        status: q >= quarterCount ? 'done' : status,
        origin: origin,
        quartersRead: q,
        recordedBy: recordedBy,
        doneCycle: doneCycle,
        claimed: claimed,
        originalUid: originalUid,
        late: late,
      );
  double get progress => quarterCount == 0 ? 0 : (isDone ? 1 : quartersRead / quarterCount);

  factory Portion.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return Portion(
      id: doc.id,
      cycle: _int(d['cycle']),
      fromQuarter: _int(d['fromQuarter'], 1),
      toQuarter: _int(d['toQuarter'], 1),
      quarterCount: _int(d['quarterCount'], 1),
      assignee: d['assignee'] as String?,
      status: (d['status'] as String?) ?? 'open',
      origin: (d['origin'] as String?) ?? 'volunteer',
      quartersRead: _int(d['quartersRead']),
      recordedBy: d['recordedBy'] as String?,
      doneCycle: (d['doneCycle'] as num?)?.toInt(),
      claimed: d['claimedAt'] != null,
      originalUid: d['originalUid'] as String?,
      late: d['late'] == true,
    );
  }
}

/// اللي اتطوع بورد الخانة دي في الدورة [cycle]، أو null لو محدش.
String? volunteerOfSegment(Segment s, int cycle, int wardQuarters, Iterable<Portion> portions) {
  final from = s.seg * wardQuarters + 1, to = (s.seg + 1) * wardQuarters;
  for (final p in portions) {
    if (p.cycle == cycle && p.fromQuarter >= from && p.fromQuarter <= to && p.isVolunteered(s.uid)) return p.assignee;
  }
  return null;
}

/// العضو وصل لحد التطوع في المجموعة (عنده أوراد اتطوع بيها ولسه ماخلّصهاش بعدد الحد).
bool claimLimitReached(Group g, List<Portion> portions, String? uid) =>
    g.maxClaims > 0 && portions.where((p) => p.claimed && !p.isDone && p.assignee == uid).length >= g.maxClaims;

/// ملخص مجموعة قبل الانضمام (من السيرفر).
class GroupPreview {
  const GroupPreview({
    required this.groupId,
    required this.name,
    required this.type,
    required this.wardQuarters,
    required this.slots,
    required this.memberCount,
    required this.cycleCount,
    required this.cycleUnit,
    required this.cycleStartDay,
    required this.status,
    required this.adminName,
    required this.alreadyMember,
    required this.pickCycle,
    required this.takenSegments,
    this.busySegments = const {},
    this.maxSeats = 1,
    this.code,
  });

  final String groupId;
  final String name;
  final String type;
  final int wardQuarters;
  final int slots;
  final int memberCount;
  final int cycleCount;
  final String cycleUnit;
  final int cycleStartDay;
  final String status;
  final String adminName;
  final bool alreadyMember;
  /// الدورة اللي الأجزاء المحجوزة محسوبة عليها.
  final int pickCycle;
  final Set<int> takenSegments;

  /// ختمة شغالة: مقعد فاضي بس ورد الدورة دي مش متاح (متطوع خده). اللي يختاره بيبدأ من الدورة الجاية.
  final Set<int> busySegments;

  /// أقصى عدد أوراد ثابتة العضو ياخدها في المجموعة دي.
  final int maxSeats;
  final String? code;

  /// أول جزء فاضي (الاختيار الافتراضي).
  int? get firstFreeSegment {
    for (var s = 0; s < slots; s++) {
      if (!takenSegments.contains(s) && !busySegments.contains(s)) return s;
    }
    return null;
  }

  factory GroupPreview.fromMap(Map<String, dynamic> d) => GroupPreview(
        groupId: d['groupId'] as String,
        name: (d['name'] as String?) ?? '',
        type: (d['type'] as String?) ?? 'private',
        wardQuarters: _int(d['wardQuarters'], 8),
        slots: _int(d['slots'], 30),
        memberCount: _int(d['memberCount'], 1),
        cycleCount: _int(d['cycleCount'], 1),
        cycleUnit: (d['cycleUnit'] as String?) ?? 'week',
        cycleStartDay: _int(d['cycleStartDay'], 5),
        status: (d['status'] as String?) ?? 'forming',
        adminName: (d['adminName'] as String?) ?? '',
        alreadyMember: (d['alreadyMember'] as bool?) ?? false,
        pickCycle: _int(d['pickCycle'], 1),
        takenSegments: {for (final s in (d['takenSegments'] as List?) ?? const []) _int(s)},
        busySegments: {for (final s in (d['busySegments'] as List?) ?? const []) _int(s)},
        maxSeats: _int(d['maxSeats'], 1).clamp(1, seatCap(_int(d['wardQuarters'], 8))),
        code: d['code'] as String?,
      );
}

/// أقصى حجم لأوراد العضو الثابتة: ٦ أجزاء (٤٨ ربع).
const maxMemberQuarters = 48;

/// أقصى عدد أوراد ثابتة للعضو على حسب حجم الورد (جزء: ٦، حزب: ١٢، جزءين: ٣). أقله ١.
int seatCap(int wardQuarters) {
  final n = wardQuarters <= 0 ? 1 : maxMemberQuarters ~/ wardQuarters;
  return n < 1 ? 1 : n;
}

/// الأوراد اللي هتتكرر على العضو الدورة الجاية لو خد [segments] (كل ورد بيتحرك خطوة كل دورة):
/// أوراد الدورة الجاية اللي قراها في الدورة دي.
List<int> repeatedNextCycle(Iterable<int> segments, int slots) {
  final now = segments.toSet();
  return [for (final s in now) if (now.contains((s + 1) % slots)) (s + 1) % slots]..sort();
}
