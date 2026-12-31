// بدء الختمة، والدورات، وتسجيل التقدم، والأوراد المتأخرة (portions)، والنقاط.
import { FieldValue, Timestamp, Transaction } from 'firebase-admin/firestore';
import { logger } from 'firebase-functions/v2';
import { HttpsError, onCall } from 'firebase-functions/v2/https';
import { onSchedule } from 'firebase-functions/v2/scheduler';

import {
  assignmentRef, cycleRef, db, groupData, GroupDoc, groupRef, MemberDoc, memberRef,
  requireManager, requireMember, requireString, requireUid, Segment,
} from './common';
import { notifyUsers } from './notify';
import {
  BADGES, KHATMA_BONUS, PERSONAL_KHATMA_BONUS, POINTS_PER_QUARTER, regularPoints, RESCUE_POINTS_PER_QUARTER,
} from './points';
import {
  QuarterRange, quarterCount, rangeLabel, seatsOf, segmentFor, segmentRange, slotForSegment, splitRange, TOTAL_QUARTERS,
} from './rotation';
import { CycleSettings, firstCycleEnd, lastCallTime, midpoint, nextCycleEnd, rescheduledEnd } from './schedule';

// seat: ورد مقعد ثابت إضافي لعضو (له أكتر من ورد): بيتسلّم له من أول الدورة، وoriginalUid = صاحب المقعد.
type PortionOrigin = 'empty' | 'carry' | 'distribute' | 'volunteer' | 'ask' | 'left' | 'seat';

interface PortionDoc extends QuarterRange {
  cycle: number;
  quarterCount: number;
  assignee: string | null;
  /** pending = ورد متأخر مستني قرار الأدمن (إعداد "اسألني كل مرة"): محدش يقدر ياخده لحد ما يقرر، أو لحد نص الدورة. */
  status: 'open' | 'assigned' | 'done' | 'closed' | 'pending';
  origin: PortionOrigin;
  originalUid?: string;
  /** ورد مقعد ثابت ما خلصش في دورته (خانته على الخريطة "متأخر"، ولما يخلص "اتأخر واتكمّل"). */
  late?: boolean;
}

interface AssignmentDoc extends QuarterRange {
  segment: number;
  quarterCount: number;
  quartersRead: number;
  status: 'pending' | 'in_progress' | 'done' | 'late';
  closed: boolean;
  completedAt?: Timestamp;
  /** لو الأدمن أو المساعد هو اللي سجّل: من غير نقاط، ومش بيتحسب في الالتزام. */
  recordedBy?: string | null;
}

interface CycleDoc {
  number: number;
  startedAt: Timestamp;
  endsAt: Timestamp;
  midAt: Timestamp;
  segments: Segment[];
  remainingQuarters: number;
  khatmaComplete: boolean;
  firstFinisher?: string | null;
}

function settingsOf(g: GroupDoc): CycleSettings {
  return {
    cycleCount: g.cycleCount, cycleUnit: g.cycleUnit, cycleStartDay: g.cycleStartDay,
    cycleStartHour: g.cycleStartHour, cycleStartDayOfMonth: g.cycleStartDayOfMonth,
    utcOffsetMinutes: g.utcOffsetMinutes,
  };
}

export function portionsCol(groupId: string) {
  return groupRef(groupId).collection('portions');
}

// ---------------------------------------------------------------------------
// فتح دورة جديدة

async function openCycle(groupId: string, g: GroupDoc, cycleNo: number, start: Date, end: Date): Promise<void> {
  const membersSnap = await groupRef(groupId).collection('members').get();
  const bySlot = new Map<number, string>();
  // المقاعد الإضافية (عضو له أكتر من ورد ثابت).
  const extraBySlot = new Map<number, string>();
  membersSnap.forEach((m) => {
    const d = m.data() as MemberDoc;
    bySlot.set(d.slot, m.id);
    for (const s of seatsOf(d).slice(1)) if (!bySlot.has(s)) extraBySlot.set(s, m.id);
  });

  const segments: Segment[] = [];
  const writer = db.bulkWriter();
  for (let seg = 0; seg < g.slots; seg++) {
    const slot = slotForSegment(seg, cycleNo, g.slots);
    const seatOwner = bySlot.has(slot) ? null : extraBySlot.get(slot) ?? null;
    const uid = bySlot.get(slot) ?? seatOwner;
    const range = segmentRange(seg, g.wardQuarters);
    segments.push({ seg, uid, status: uid ? 'pending' : 'open' });
    if (seatOwner) {
      // مقعد ثابت إضافي: ورده متسلّم لصاحبه من أول الدورة (بيتقري من الأوراد الإضافية).
      const p: PortionDoc = {
        ...range, cycle: cycleNo, quarterCount: g.wardQuarters, assignee: seatOwner, status: 'assigned', origin: 'seat',
        originalUid: seatOwner,
      };
      writer.set(portionsCol(groupId).doc(), { ...p, createdAt: FieldValue.serverTimestamp() });
    } else if (uid) {
      const a: AssignmentDoc = {
        ...range, segment: seg, quarterCount: g.wardQuarters, quartersRead: 0, status: 'pending', closed: false,
      };
      writer.set(assignmentRef(groupId, cycleNo, uid), a);
    } else {
      // خانة فاضية: الورد بتاعها متاح لأي متطوع.
      const p: PortionDoc = { ...range, cycle: cycleNo, quarterCount: g.wardQuarters, assignee: null, status: 'open', origin: 'empty' };
      writer.set(portionsCol(groupId).doc(), { ...p, createdAt: FieldValue.serverTimestamp() });
    }
  }
  const mid = midpoint(start, end);
  writer.set(cycleRef(groupId, cycleNo), {
    number: cycleNo,
    startedAt: Timestamp.fromDate(start),
    endsAt: Timestamp.fromDate(end),
    midAt: Timestamp.fromDate(mid),
    segments,
    remainingQuarters: TOTAL_QUARTERS,
    khatmaComplete: false,
    firstFinisher: null,
  });
  writer.update(groupRef(groupId), {
    status: 'active',
    currentCycle: cycleNo,
    cycleStartedAt: Timestamp.fromDate(start),
    nextCycleAt: Timestamp.fromDate(end),
    // أول تذكير: نص الدورة.
    nextReminderAt: Timestamp.fromDate(mid),
    reminderStage: 'mid',
  });
  await writer.close();

  // إشعار بداية الدورة لكل عضو بورده.
  // العضو اللي معاه أكتر من ورد ثابت: الإشعار بيذكر أوراده كلها، بترتيب المصحف.
  const wardsByUid = new Map<string, QuarterRange[]>();
  for (const s of segments) {
    if (!s.uid) continue;
    wardsByUid.set(s.uid, [...(wardsByUid.get(s.uid) ?? []), segmentRange(s.seg, g.wardQuarters)]);
  }
  await notifyUsers([...wardsByUid.keys()], (uid) => {
    const rs = wardsByUid.get(uid)!.sort((a, b) => a.fromQuarter - b.fromQuarter);
    const many = rs.length > 1;
    return {
      ar: { title: g.name, body: `دورة جديدة بدأت. ${many ? 'أورادك' : 'وردك'}: ${rs.map((r) => rangeLabel(r, 'ar')).join('، ')}` },
      en: { title: g.name, body: `A new cycle started. Your portion${many ? 's' : ''}: ${rs.map((r) => rangeLabel(r, 'en')).join(', ')}` },
    };
  }, { groupId, type: 'cycle_start' });
}

/** الأدمن أو المساعد بيبدأ الختمة. */
export const startKhatma = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  await requireManager(groupId, uid);
  const g = groupData(await groupRef(groupId).get());
  if (g.status !== 'forming') throw new HttpsError('failed-precondition', 'Khatma already started.');
  const now = new Date();
  await openCycle(groupId, g, 1, now, firstCycleEnd(now, settingsOf(g)));
  return { ok: true };
});

// ---------------------------------------------------------------------------
// تغيير المواعيد والختمة شغالة

/**
 * الأدمن غيّر يوم البداية أو الساعة أو المدة: نهاية الدورة الحالية بتتحسب من جديد على الإعدادات الجديدة،
 * والدورات اللي بعدها بتمشي عليها. لو الدورة خلاص خلصت (مستنية القفل) مفيش تغيير.
 */
export async function rescheduleCurrentCycle(groupId: string): Promise<Date | null> {
  return db.runTransaction(async (tx) => {
    const gSnap = await tx.get(groupRef(groupId));
    const g = groupData(gSnap) as GroupDoc & { reminderStage?: string };
    if (g.status !== 'active' || !g.currentCycle) return null;
    const cRef = cycleRef(groupId, g.currentCycle);
    const cSnap = await tx.get(cRef);
    if (!cSnap.exists) return null;
    const c = cSnap.data() as CycleDoc;
    const now = new Date();
    const oldEnd = c.endsAt.toDate();
    if (oldEnd <= now) return null;
    const start = c.startedAt.toDate();
    const end = rescheduledEnd(start, now, settingsOf(g));
    if (end.getTime() === oldEnd.getTime()) return null;
    const mid = midpoint(start, end);
    tx.update(cRef, { endsAt: Timestamp.fromDate(end), midAt: Timestamp.fromDate(mid) });
    const stage = g.reminderStage ?? 'mid';
    const reminder = stage === 'mid'
      ? { nextReminderAt: Timestamp.fromDate(mid) }
      : stage === 'last'
        ? { nextReminderAt: Timestamp.fromDate(lastCallTime(start, end)) }
        : {};
    tx.update(groupRef(groupId), { nextCycleAt: Timestamp.fromDate(end), ...reminder });
    return end;
  });
}

// ---------------------------------------------------------------------------
// إغلاق الدورة والانتقال للي بعدها (بالجدولة)

async function closeCycle(groupId: string, g: GroupDoc): Promise<void> {
  const n = g.currentCycle;
  const cRef = cycleRef(groupId, n);
  const cycleSnap = await cRef.get();
  if (!cycleSnap.exists) return;
  const cycle = cycleSnap.data() as CycleDoc;
  const endsAt = cycle.endsAt.toDate();

  const assignments = await cRef.collection('assignments').get();
  const finishers: string[] = [];
  const late: { uid: string; a: AssignmentDoc }[] = [];
  assignments.forEach((d) => {
    const a = d.data() as AssignmentDoc;
    if (a.status === 'done') finishers.push(d.id);
    else if (!a.closed) late.push({ uid: d.id, a });
  });

  const writer = db.bulkWriter();
  let readFromLate = 0;
  const segments = cycle.segments.map((s) => ({ ...s }));

  for (const { uid, a } of late) {
    readFromLate += a.quartersRead;
    writer.update(assignmentRef(groupId, n, uid), { closed: true, status: 'late' });
    const seg = segments.find((s) => s.seg === a.segment);
    if (seg) seg.status = 'late';
    const rest: QuarterRange = { fromQuarter: a.fromQuarter + a.quartersRead, toQuarter: a.toQuarter };
    if (rest.fromQuarter > rest.toQuarter) continue;

    const base = { cycle: n, originalUid: uid };
    if (g.lateDefault === 'carry') {
      writer.set(portionsCol(groupId).doc(), {
        ...rest, ...base, quarterCount: quarterCount(rest), assignee: uid, status: 'assigned', origin: 'carry',
        createdAt: FieldValue.serverTimestamp(),
      });
    } else if (g.lateDefault === 'distribute' && finishers.length > 0) {
      const pieces = splitRange(rest, finishers.length);
      pieces.forEach((piece, i) => writer.set(portionsCol(groupId).doc(), {
        ...piece, ...base, quarterCount: quarterCount(piece), assignee: finishers[i], status: 'assigned', origin: 'distribute',
        createdAt: FieldValue.serverTimestamp(),
      }));
    } else if (g.lateDefault === 'ask') {
      // "اسألني كل مرة": الورد واقف لحد ما الأدمن يقرر (decideLate)، أو يتفتح للتطوع في نص الدورة الجديدة.
      writer.set(portionsCol(groupId).doc(), {
        ...rest, ...base, quarterCount: quarterCount(rest), assignee: null, status: 'pending', origin: 'ask',
        createdAt: FieldValue.serverTimestamp(),
      });
    } else {
      // volunteer، أو توزيع ومفيش حد خلص.
      writer.set(portionsCol(groupId).doc(), {
        ...rest, ...base, quarterCount: quarterCount(rest), assignee: null, status: 'open',
        origin: 'volunteer', createdAt: FieldValue.serverTimestamp(),
      });
    }
  }

  // أوراد المقاعد الثابتة اللي ما خلصتش: خانتها "متأخر". بالترحيل بتفضل مع صاحبها، ومع "اسألني" بتقف
  // لحد قرار الأدمن، وغير كده بتتفتح للتطوع.
  const seatSnap = await portionsCol(groupId).where('cycle', '==', n).where('origin', '==', 'seat').get();
  let lateSeats = 0;
  for (const d of seatSnap.docs) {
    const p = d.data() as PortionDoc;
    if (p.status !== 'assigned') continue;
    lateSeats++;
    writer.update(d.ref, {
      late: true,
      ...(g.lateDefault === 'carry' ? {} : { assignee: null, status: g.lateDefault === 'ask' ? 'pending' : 'open' }),
    });
    const seg = segments.find((s) => s.seg === Math.floor((p.fromQuarter - 1) / g.wardQuarters));
    if (seg) seg.status = 'late';
  }

  writer.update(cRef, {
    segments,
    remainingQuarters: FieldValue.increment(-readFromLate),
  });

  // السلسلة والالتزام لكل عضو كان عليه ورد في الدورة دي.
  const onTime = new Set(
    assignments.docs
      .filter((d) => {
        const a = d.data() as AssignmentDoc;
        return a.status === 'done' && !a.recordedBy && a.completedAt && a.completedAt.toDate() <= endsAt;
      })
      .map((d) => d.id),
  );
  const uids = assignments.docs.map((d) => d.id);
  if (uids.length) {
    const users = await db.getAll(...uids.map((u) => db.collection('users').doc(u)));
    for (const u of users) {
      const d = u.data() ?? {};
      const ok = onTime.has(u.id);
      const streak = ok ? (Number(d.streak) || 0) + 1 : 0;
      const update: Record<string, unknown> = {
        streak,
        longestStreak: Math.max(streak, Number(d.longestStreak) || 0),
        totalCycles: FieldValue.increment(1),
      };
      if (ok) update.onTimeCycles = FieldValue.increment(1);
      const badges: string[] = [];
      if (streak >= 4) badges.push(BADGES.streak4);
      if (streak >= 12) badges.push(BADGES.streak12);
      if (badges.length) update.badges = FieldValue.arrayUnion(...badges);
      writer.set(u.ref, update, { merge: true });
    }
  }
  await writer.close();

  // لو القراءة الجزئية كمّلت الختمة (نادر)، اتأكد.
  await maybeCompleteKhatma(groupId, n);

  // الدورة الجديدة بالإعدادات الحالية (لو الأدمن غيّر المدة، بتتطبق من هنا).
  const fresh = groupData(await groupRef(groupId).get());
  await openCycle(groupId, fresh, n + 1, endsAt, nextCycleEnd(endsAt, settingsOf(fresh)));

  const lateCount = late.length + lateSeats;
  if (lateCount && (g.lateDefault === 'ask' || g.lateDefault === 'volunteer')) {
    const managers = await groupRef(groupId).collection('members').where('role', 'in', ['admin', 'assistant']).get();
    await notifyUsers(managers.docs.map((d) => d.id), () => (g.lateDefault === 'ask'
      ? {
        ar: { title: g.name, body: `فيه ${lateCount} ورد متأخر من الدورة اللي فاتت مستني قرارك.` },
        en: { title: g.name, body: `${lateCount} unfinished portion(s) from last cycle are waiting for your decision.` },
      }
      : {
        ar: { title: g.name, body: `فيه ${lateCount} ورد متأخر من الدورة اللي فاتت ومتاح للتطوع.` },
        en: { title: g.name, body: `${lateCount} unfinished portion(s) from last cycle are open for volunteers.` },
      }), { groupId, type: 'late' });
  }
}

/** تذكير اللي لسه مخلصش (نص الدورة، وقبل النهاية). */
async function sendReminder(groupId: string, g: GroupDoc, stage: string): Promise<void> {
  const cRef = cycleRef(groupId, g.currentCycle);
  const cycleSnap = await cRef.get();
  if (!cycleSnap.exists) return;
  const cycle = cycleSnap.data() as CycleDoc;
  // نص الدورة: الأوراد المتأخرة اللي الأدمن ما قررش فيها بتتفتح للتطوع، عشان الختمة ما تقفش.
  if (stage === 'mid') await openPendingLate(groupId);
  const pending = await cRef.collection('assignments').where('status', 'in', ['pending', 'in_progress']).get();
  const targetSet = new Set(pending.docs
    .filter((d) => (stage === 'mid' ? (d.data() as AssignmentDoc).status === 'pending' : true))
    .map((d) => d.id));
  // واللي عليه ورد مقعد ثابت لسه ما خلصش (في نص الدورة: اللي ما بدأش فيه).
  const seatPending = await portionsCol(groupId)
    .where('cycle', '==', g.currentCycle).where('origin', '==', 'seat').where('status', '==', 'assigned').get();
  for (const d of seatPending.docs) {
    const p = d.data() as PortionState;
    if (p.assignee && (stage !== 'mid' || !(p.quartersRead ?? 0))) targetSet.add(p.assignee);
  }
  const targets = [...targetSet];
  await notifyUsers(targets, () => (stage === 'mid'
    ? { ar: { title: g.name, body: 'نص الدورة عدى، وردك لسه مستنيك.' }, en: { title: g.name, body: "Halfway through the cycle — your portion is waiting." } }
    : { ar: { title: g.name, body: 'الدورة قربت تخلص، كمّل وردك.' }, en: { title: g.name, body: 'The cycle ends soon — finish your portion.' } }),
  { groupId, type: 'reminder' });

  const next = stage === 'mid'
    ? { nextReminderAt: Timestamp.fromDate(lastCallTime(cycle.startedAt.toDate(), cycle.endsAt.toDate())), reminderStage: 'last' }
    : { nextReminderAt: null, reminderStage: 'none' };
  await groupRef(groupId).update(next);
}

/** الأوراد المتأخرة اللي مستنية قرار الأدمن بتتفتح للتطوع. بيرجّع عددها. */
async function openPendingLate(groupId: string): Promise<number> {
  const snap = await portionsCol(groupId).where('status', '==', 'pending').get();
  if (snap.empty) return 0;
  const writer = db.bulkWriter();
  for (const d of snap.docs) writer.update(d.ref, { status: 'open', assignee: null });
  await writer.close();
  return snap.size;
}

/**
 * قرار الأدمن أو المساعد في الأوراد المتأخرة الواقفة (إعداد "اسألني كل مرة"):
 * carry = تفضل مع صاحبها، volunteer = تتفتح للتطوع، distribute = تتوزّع على اللي خلصوا دورتها،
 * assign = كلها لعضو واحد (uid). بيتطبق على كل الواقف في المجموعة.
 */
export const decideLate = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const action = requireString(request.data?.action, 'action');
  if (!['carry', 'volunteer', 'distribute', 'assign'].includes(action)) throw new HttpsError('invalid-argument', 'Bad action.');
  const target = action === 'assign' ? requireString(request.data?.uid, 'uid') : null;
  await requireManager(groupId, uid);
  if (target) await requireMember(groupId, target);
  const g = groupData(await groupRef(groupId).get());
  const snap = await portionsCol(groupId).where('status', '==', 'pending').get();
  if (snap.empty) return { decided: 0 };

  const members = new Set((await groupRef(groupId).collection('members').get()).docs.map((d) => d.id));
  const finishersOf = new Map<number, string[]>();
  const finishers = async (cycle: number): Promise<string[]> => {
    if (!finishersOf.has(cycle)) {
      const done = await cycleRef(groupId, cycle).collection('assignments').where('status', '==', 'done').get();
      finishersOf.set(cycle, done.docs.map((d) => d.id).filter((id) => members.has(id)));
    }
    return finishersOf.get(cycle)!;
  };

  const writer = db.bulkWriter();
  const notify = new Set<string>();
  let opened = 0;
  for (const d of snap.docs) {
    const p = d.data() as PortionDoc;
    const owner = p.originalUid && members.has(p.originalUid) ? p.originalUid : null;
    if (action === 'assign' || (action === 'carry' && owner)) {
      const to = action === 'assign' ? target! : owner!;
      writer.update(d.ref, { assignee: to, status: 'assigned', ...(p.origin === 'ask' && action === 'carry' ? { origin: 'carry' } : {}) });
      notify.add(to);
    } else if (action === 'distribute' && p.origin !== 'seat' && (await finishers(p.cycle)).length > 0) {
      // زي إعداد التوزيع: الباقي بيتقسم على اللي خلصوا، والورد الواقف نفسه بيتبدّل بالقطع.
      const who = await finishers(p.cycle);
      const rest: QuarterRange = { fromQuarter: p.fromQuarter + ((p as PortionState).quartersRead ?? 0), toQuarter: p.toQuarter };
      splitRange(rest, who.length).forEach((piece, i) => {
        writer.set(portionsCol(groupId).doc(), {
          ...piece, cycle: p.cycle, originalUid: p.originalUid ?? null, quarterCount: quarterCount(piece),
          assignee: who[i], status: 'assigned', origin: 'distribute', createdAt: FieldValue.serverTimestamp(),
        });
        notify.add(who[i]);
      });
      writer.delete(d.ref);
    } else {
      // تطوع، أو مفيش صاحب/مفيش حد خلص: يتفتح.
      writer.update(d.ref, { assignee: null, status: 'open' });
      opened++;
    }
  }
  await writer.close();
  notify.delete(uid);
  await notifyUsers([...notify], () => ({
    ar: { title: g.name, body: 'الأدمن حدّد لك ورد متأخر من الدورة اللي فاتت.' },
    en: { title: g.name, body: 'The admin gave you an unfinished portion from last cycle.' },
  }), { groupId, type: 'portion' });
  return { decided: snap.size, opened };
});

/** كل ١٥ دقيقة: بيقفل الدورات اللي خلصت وبيبعت التذكيرات. */
export const cycleTick = onSchedule({ schedule: 'every 15 minutes', timeZone: 'UTC' }, async () => {
  const now = Timestamp.now();
  const due = await db.collection('groups').where('status', '==', 'active').where('nextCycleAt', '<=', now).limit(50).get();
  for (const d of due.docs) {
    try {
      await closeCycle(d.id, d.data() as GroupDoc);
    } catch (e) {
      logger.error('closeCycle failed', d.id, e);
    }
  }
  const reminders = await db.collection('groups').where('status', '==', 'active').where('nextReminderAt', '<=', now).limit(100).get();
  for (const d of reminders.docs) {
    const g = d.data() as GroupDoc & { reminderStage?: string; nextCycleAt?: Timestamp };
    if (g.nextCycleAt && g.nextCycleAt.toMillis() <= now.toMillis()) continue; // اتقفلت فوق
    try {
      await sendReminder(d.id, g, g.reminderStage ?? 'mid');
    } catch (e) {
      logger.error('sendReminder failed', d.id, e);
    }
  }
});

// ---------------------------------------------------------------------------
// اكتمال الختمة

async function maybeCompleteKhatma(groupId: string, cycleNo: number): Promise<void> {
  const cRef = cycleRef(groupId, cycleNo);
  const completed = await db.runTransaction(async (tx) => {
    const snap = await tx.get(cRef);
    const c = snap.data() as CycleDoc | undefined;
    if (!c || c.khatmaComplete || c.remainingQuarters > 0) return false;
    tx.update(cRef, { khatmaComplete: true, completedAt: FieldValue.serverTimestamp() });
    tx.update(groupRef(groupId), { khatmasCompleted: FieldValue.increment(1) });
    tx.set(groupRef(groupId).collection('khatmas').doc(String(cycleNo)), {
      cycle: cycleNo, completedAt: FieldValue.serverTimestamp(),
    });
    return true;
  });
  if (!completed) return;

  const g = groupData(await groupRef(groupId).get());
  const members = await groupRef(groupId).collection('members').get();
  const writer = db.bulkWriter();
  for (const m of members.docs) {
    writer.update(m.ref, { points: FieldValue.increment(KHATMA_BONUS) });
    writer.set(db.collection('users').doc(m.id), {
      points: FieldValue.increment(KHATMA_BONUS),
      khatmasGroup: FieldValue.increment(1),
      badges: FieldValue.arrayUnion(BADGES.firstKhatma),
    }, { merge: true });
  }
  await writer.close();
  // ختمة دورة فاتت اكتملت بقراية متأخرة: نقول رقمها عشان محدش يفتكرها الدورة الحالية.
  const old = cycleNo !== g.currentCycle;
  const ar = String(cycleNo).replace(/\d/g, (x) => '٠١٢٣٤٥٦٧٨٩'[Number(x)]);
  await notifyUsers(members.docs.map((m) => m.id), () => ({
    ar: { title: g.name, body: old ? `الحمد لله، ختمة الدورة ${ar} اكتملت. تقبل الله منكم.` : 'الحمد لله، الختمة اكتملت. تقبل الله منكم.' },
    en: {
      title: g.name,
      body: old
        ? `Alhamdulillah, the cycle ${cycleNo} khatma is complete. May Allah accept it from you.`
        : 'Alhamdulillah, the khatma is complete. May Allah accept it from you.',
    },
  }), { groupId, type: 'khatma' });
}

// ---------------------------------------------------------------------------
// تسجيل التقدم: الورد العادي والأوراد الإضافية، من العضو نفسه أو من الأدمن/المساعد.
// - العضو بياخد نقاطه لما يخلّص بنفسه، ولو تراجع النقاط دي بتتشال بنفس الرقم.
// - تسجيل الأدمن/المساعد لورد حد تاني: من غير نقاط، ومش بيتحسب في الالتزام.
// - بعد ما الختمة تكتمل مفيش تراجع (مكافأة الختمة اتوزعت خلاص).

export interface Actor {
  uid: string;
  manager: boolean;
}

type Awarded = { pointsAwarded?: number; personalAwarded?: boolean };

/** نقاط ورد عادي قديم اتسجّل قبل ما نحفظ النقاط الممنوحة. */
function legacyRegularPoints(a: AssignmentDoc, c: CycleDoc): number {
  const at = a.completedAt?.toDate();
  if (!at) return regularPoints(a.quarterCount, false, false);
  const onTime = at <= c.endsAt.toDate();
  const early = at <= c.midAt.toDate();
  return regularPoints(a.quarterCount, onTime, early);
}

type AssignmentOutcome =
  | { kind: 'none' | 'partial' | 'doneByManager' }
  | { kind: 'doneSelf'; points: number; bonus: number; first: boolean; personal: boolean }
  | { kind: 'undone'; refund: number; personal: boolean; selfCounted: boolean };

export async function applyAssignmentProgress(
  groupId: string, target: string, quartersRead: number, actor: Actor, opts: { readAt?: Date } = {},
) {
  const g = groupData(await groupRef(groupId).get());
  if (g.status !== 'active') throw new HttpsError('failed-precondition', 'Khatma not started.');
  const member = await requireMember(groupId, target);
  const n = g.currentCycle;
  const aRef = assignmentRef(groupId, n, target);
  const cRef = cycleRef(groupId, n);
  const byManager = actor.manager && actor.uid !== target;

  const out = await db.runTransaction(async (tx: Transaction): Promise<AssignmentOutcome> => {
    const [aSnap, cSnap] = await Promise.all([tx.get(aRef), tx.get(cRef)]);
    if (!aSnap.exists) throw new HttpsError('not-found', 'No portion this cycle.');
    const a = aSnap.data() as AssignmentDoc & Awarded;
    const c = cSnap.data() as CycleDoc;
    if (a.closed) throw new HttpsError('failed-precondition', 'Portion already closed.');
    if (quartersRead > a.quarterCount) throw new HttpsError('invalid-argument', 'Too many quarters.');
    const wasDone = a.status === 'done';
    const done = quartersRead === a.quarterCount;
    if (wasDone && done) return { kind: 'none' };
    if (wasDone && c.khatmaComplete) throw new HttpsError('failed-precondition', 'Khatma already complete.');

    const status = done ? 'done' : quartersRead > 0 ? 'in_progress' : 'pending';
    const segments = c.segments.map((s) => (s.seg === a.segment ? { ...s, status, read: quartersRead } : s));

    if (done) {
      if (byManager) {
        tx.update(aRef, {
          quartersRead, status, recordedBy: actor.uid, completedAt: FieldValue.serverTimestamp(),
          pointsAwarded: 0, personalAwarded: false,
        });
        tx.update(cRef, { segments, remainingQuarters: FieldValue.increment(-a.quarterCount) });
        return { kind: 'doneByManager' };
      }
      // قراءة من غير نت: الوقت اللي قرا فيه فعلًا (متأكدين منه في readOfflineTime).
      const now = opts.readAt ?? new Date();
      const points = regularPoints(a.quarterCount, now <= c.endsAt.toDate(), now <= c.midAt.toDate());
      const completedAt = opts.readAt ? Timestamp.fromDate(opts.readAt) : FieldValue.serverTimestamp();
      const personal = ((member.readCount ?? 0) + 1) % g.slots === 0;
      const bonus = personal ? PERSONAL_KHATMA_BONUS : 0;
      const first = !c.firstFinisher;
      tx.update(aRef, {
        quartersRead, status, recordedBy: null, completedAt,
        pointsAwarded: points + bonus, personalAwarded: personal,
      });
      tx.update(cRef, {
        segments,
        remainingQuarters: FieldValue.increment(-a.quarterCount),
        ...(first ? { firstFinisher: target } : {}),
      });
      return { kind: 'doneSelf', points, bonus, first, personal };
    }

    tx.update(aRef, {
      quartersRead, status, recordedBy: byManager ? actor.uid : null,
      ...(wasDone ? { completedAt: null, pointsAwarded: 0, personalAwarded: false } : {}),
    });
    tx.update(cRef, { segments, ...(wasDone ? { remainingQuarters: FieldValue.increment(a.quarterCount) } : {}) });
    if (!wasDone) return { kind: 'partial' };
    const selfCounted = !a.recordedBy;
    return {
      kind: 'undone',
      selfCounted,
      refund: selfCounted ? (a.pointsAwarded ?? legacyRegularPoints(a, c)) : 0,
      personal: selfCounted && (a.personalAwarded ?? false),
    };
  });

  if (out.kind === 'doneSelf') {
    const total = out.points + out.bonus;
    await memberRef(groupId, target).update({ points: FieldValue.increment(total), readCount: FieldValue.increment(1) });
    const badges: string[] = [];
    if (out.first) badges.push(BADGES.starter);
    if (out.personal) badges.push(BADGES.personalKhatma);
    await db.collection('users').doc(target).set({
      points: FieldValue.increment(total),
      quartersRead: FieldValue.increment(g.wardQuarters),
      ...(out.personal ? { khatmasPersonal: FieldValue.increment(1) } : {}),
      ...(badges.length ? { badges: FieldValue.arrayUnion(...badges) } : {}),
    }, { merge: true });
    await maybeCompleteKhatma(groupId, n);
    return { done: true, points: total };
  }
  if (out.kind === 'doneByManager') {
    await maybeCompleteKhatma(groupId, n);
    return { done: true, points: 0 };
  }
  if (out.kind === 'undone' && out.selfCounted) {
    await memberRef(groupId, target).update({ points: FieldValue.increment(-out.refund), readCount: FieldValue.increment(-1) });
    await db.collection('users').doc(target).set({
      points: FieldValue.increment(-out.refund),
      quartersRead: FieldValue.increment(-g.wardQuarters),
      ...(out.personal ? { khatmasPersonal: FieldValue.increment(-1) } : {}),
    }, { merge: true });
    return { done: false, points: -out.refund };
  }
  return { done: false, points: 0 };
}

type PortionState = PortionDoc & Awarded & { quartersRead?: number; recordedBy?: string | null };

type PortionOutcome =
  | { kind: 'none' | 'partial' }
  | { kind: 'doneByManager'; cycle: number; assignee: string | null }
  | { kind: 'doneSelf'; cycle: number; assignee: string; points: number; rescue: boolean; quarters: number }
  | { kind: 'undone'; cycle: number; assignee: string | null; refund: number; quarters: number; selfCounted: boolean };

/** [quartersRead] = 'all' معناها الورد كله. */
export async function applyPortionProgress(groupId: string, portionId: string, quartersRead: number | 'all', actor: Actor) {
  const g = groupData(await groupRef(groupId).get());
  const pRef = portionsCol(groupId).doc(portionId);

  const out = await db.runTransaction(async (tx: Transaction): Promise<PortionOutcome> => {
    const snap = await tx.get(pRef);
    const p = snap.data() as PortionState | undefined;
    if (!p) throw new HttpsError('not-found', 'Portion not found.');
    const isAssignee = p.assignee === actor.uid;
    if (!actor.manager && !isAssignee) throw new HttpsError('permission-denied', 'Not your portion.');
    if (!actor.manager && p.status === 'open') throw new HttpsError('failed-precondition', 'Take the portion first.');
    const count = p.quarterCount;
    const q = quartersRead === 'all' ? count : quartersRead;
    if (q > count) throw new HttpsError('invalid-argument', 'Too many quarters.');
    const wasDone = p.status === 'done';
    const done = q === count;
    if (wasDone && done) return { kind: 'none' };

    const cRef = cycleRef(groupId, p.cycle);
    const c = (await tx.get(cRef)).data() as CycleDoc | undefined;
    const setSegment = await segmentUpdater(tx, groupId, p);
    const setLate = await lateSegmentUpdater(tx, groupId, portionId, p);
    if (wasDone && c?.khatmaComplete) throw new HttpsError('failed-precondition', 'Khatma already complete.');
    const byManager = actor.manager && !isAssignee;
    // ورده هو (مترحّل له، أو ورد مقعده الثابت): نقاط الورد العادي، مش نقاط الإنقاذ.
    const ownCarry = (p.origin === 'carry' || p.origin === 'seat') && p.originalUid === p.assignee;

    if (done) {
      const selfDone = !byManager && p.assignee !== null;
      const points = selfDone ? count * (ownCarry ? POINTS_PER_QUARTER : RESCUE_POINTS_PER_QUARTER) : 0;
      tx.update(pRef, {
        status: 'done', quartersRead: q, completedAt: FieldValue.serverTimestamp(),
        recordedBy: byManager ? actor.uid : null, pointsAwarded: points, doneCycle: g.currentCycle,
      });
      setSegment({ status: 'done', read: q, ...(p.assignee ? { uid: p.assignee } : {}) });
      setLate(true);
      tx.update(cRef, { remainingQuarters: FieldValue.increment(-count) });
      if (selfDone) return { kind: 'doneSelf', cycle: p.cycle, assignee: p.assignee!, points, rescue: !ownCarry, quarters: count };
      return { kind: 'doneByManager', cycle: p.cycle, assignee: p.assignee };
    }

    tx.update(pRef, {
      status: p.assignee ? 'assigned' : 'open', quartersRead: q, recordedBy: byManager ? actor.uid : null,
      ...(wasDone ? { completedAt: null, pointsAwarded: 0, doneCycle: null } : {}),
    });
    setSegment({ status: q > 0 ? 'in_progress' : p.assignee ? 'pending' : 'open', read: q });
    if (wasDone) setLate(false);
    if (wasDone) tx.update(cRef, { remainingQuarters: FieldValue.increment(count) });
    if (!wasDone) return { kind: 'partial' };
    const selfCounted = !p.recordedBy && p.assignee !== null;
    return {
      kind: 'undone', cycle: p.cycle, assignee: p.assignee, quarters: count, selfCounted,
      refund: selfCounted ? (p.pointsAwarded ?? count * (ownCarry ? POINTS_PER_QUARTER : RESCUE_POINTS_PER_QUARTER)) : 0,
    };
  });

  if (out.kind === 'doneSelf') {
    await memberRef(groupId, out.assignee).update({ points: FieldValue.increment(out.points) });
    await db.collection('users').doc(out.assignee).set({
      points: FieldValue.increment(out.points),
      quartersRead: FieldValue.increment(out.quarters),
      ...(out.rescue ? { badges: FieldValue.arrayUnion(BADGES.rescuer) } : {}),
    }, { merge: true });
    await maybeCompleteKhatma(groupId, out.cycle);
    return { done: true, points: out.points, assignee: out.assignee };
  }
  if (out.kind === 'doneByManager') {
    await maybeCompleteKhatma(groupId, out.cycle);
    return { done: true, points: 0, assignee: out.assignee };
  }
  if (out.kind === 'undone' && out.selfCounted && out.assignee) {
    await memberRef(groupId, out.assignee).update({ points: FieldValue.increment(-out.refund) });
    await db.collection('users').doc(out.assignee).set({
      points: FieldValue.increment(-out.refund),
      quartersRead: FieldValue.increment(-out.quarters),
    }, { merge: true });
    return { done: false, points: -out.refund, assignee: out.assignee };
  }
  return { done: false, points: 0, assignee: out.kind === 'undone' ? out.assignee : null };
}

function readQuarters(raw: unknown): number {
  if (typeof raw !== 'number' || !Number.isInteger(raw) || raw < 0) {
    throw new HttpsError('invalid-argument', 'quartersRead must be a non-negative integer');
  }
  return raw;
}

/** أقصى مدة بين القراءة من غير نت ووصولها للسيرفر. */
const OFFLINE_MAX_MS = 48 * 3600 * 1000;

/** وقت القراءة اللي الموبايل بعته (من غير نت): بنقبله بس لو في آخر ٤٨ ساعة ومش في المستقبل. */
function readOfflineTime(raw: unknown): Date | undefined {
  if (typeof raw !== 'number' || !Number.isFinite(raw)) return undefined;
  const now = Date.now();
  if (raw > now + 2 * 60 * 1000 || raw < now - OFFLINE_MAX_MS) return undefined;
  return new Date(Math.min(raw, now));
}

/** العضو بيسجّل (أو بيتراجع عن) ورده في الدورة الحالية. */
export const updateProgress = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const quartersRead = readQuarters(request.data?.quartersRead);
  const readAt = readOfflineTime(request.data?.readAt);
  const cycle = request.data?.cycle;
  // اتسجّل من غير نت والدورة قفلت قبل ما يوصل.
  if (readAt && typeof cycle === 'number') {
    const g = groupData(await groupRef(groupId).get());
    if (cycle < g.currentCycle) return await applyClosedCycleProgress(groupId, uid, cycle, quartersRead, readAt);
  }
  return await applyAssignmentProgress(groupId, uid, quartersRead, { uid, manager: false }, { readAt });
});

/**
 * قراءة من غير نت وصلت بعد ما الدورة قفلت.
 * لو كان خلّص قبل نهاية الدورة وباقي ورده لسه محدش بدأ فيه: بنرجّعه "خلص في الميعاد" وبنلغي الأوراد المتأخرة.
 * غير كده: اللي قراه بيتحسب على وردُه المتأخر لو لسه معاه، أو بنقوله إن حد تاني خده.
 */
async function applyClosedCycleProgress(groupId: string, uid: string, n: number, quartersRead: number, readAt: Date) {
  const member = await requireMember(groupId, uid);
  const g = groupData(await groupRef(groupId).get());
  const aRef = assignmentRef(groupId, n, uid);
  const cRef = cycleRef(groupId, n);
  const restQuery = portionsCol(groupId).where('cycle', '==', n).where('originalUid', '==', uid);

  const out = await db.runTransaction(async (tx: Transaction) => {
    const [aSnap, cSnap, rest] = await Promise.all([tx.get(aRef), tx.get(cRef), tx.get(restQuery)]);
    if (!aSnap.exists || !cSnap.exists) return { status: 'gone' as const };
    const a = aSnap.data() as AssignmentDoc & Awarded;
    const c = cSnap.data() as CycleDoc;
    if (a.status === 'done') return { status: 'already' as const };
    const finished = quartersRead >= a.quarterCount;
    const untouched = rest.docs.every((d) => {
      const p = d.data() as PortionState;
      return p.status !== 'done' && !(p.quartersRead ?? 0);
    });
    if (!finished || readAt > c.endsAt.toDate() || !untouched) {
      return { status: 'late' as const, rest: rest.docs.map((d) => ({ id: d.id, ...(d.data() as PortionState) })) };
    }
    const points = regularPoints(a.quarterCount, true, readAt <= c.midAt.toDate());
    const personal = ((member.readCount ?? 0) + 1) % g.slots === 0;
    const bonus = personal ? PERSONAL_KHATMA_BONUS : 0;
    rest.docs.forEach((d) => tx.delete(d.ref));
    tx.update(aRef, {
      quartersRead: a.quarterCount, status: 'done', recordedBy: null, completedAt: Timestamp.fromDate(readAt),
      pointsAwarded: points + bonus, personalAwarded: personal, lateSynced: true,
    });
    tx.update(cRef, {
      segments: c.segments.map((s) => (s.seg === a.segment ? { ...s, status: 'done', read: a.quarterCount } : s)),
      remainingQuarters: FieldValue.increment(-(a.quarterCount - a.quartersRead)),
    });
    return { status: 'onTime' as const, total: points + bonus, personal };
  });

  if (out.status === 'onTime') {
    await memberRef(groupId, uid).update({ points: FieldValue.increment(out.total), readCount: FieldValue.increment(1) });
    const u = (await db.collection('users').doc(uid).get()).data() ?? {};
    // الدورة اتقفلت عليه متأخر وصفّرت السلسلة؛ بنحسبها له في الميعاد.
    const streak = (Number(u.streak) || 0) + 1;
    await db.collection('users').doc(uid).set({
      points: FieldValue.increment(out.total),
      quartersRead: FieldValue.increment(g.wardQuarters),
      onTimeCycles: FieldValue.increment(1),
      streak,
      longestStreak: Math.max(streak, Number(u.longestStreak) || 0),
      ...(out.personal ? { khatmasPersonal: FieldValue.increment(1), badges: FieldValue.arrayUnion(BADGES.personalKhatma) } : {}),
    }, { merge: true });
    await maybeCompleteKhatma(groupId, n);
    return { done: true, points: out.total, synced: 'onTime' };
  }
  if (out.status === 'late') {
    // اللي قراه بعد ما الدورة قفلت: بيتحسب على باقي ورده لو لسه معاه (ترحيل).
    const own = out.rest.find((p) => p.assignee === uid && p.status !== 'done');
    const a = (await aRef.get()).data() as AssignmentDoc | undefined;
    if (own && a) {
      const extra = Math.min(own.quarterCount, Math.max(0, quartersRead - a.quartersRead - (own.fromQuarter - (a.fromQuarter + a.quartersRead))));
      if (extra > (own.quartersRead ?? 0)) {
        const r = await applyPortionProgress(groupId, own.id, extra, { uid, manager: false });
        return { done: r.done, points: r.points, synced: 'carry' };
      }
    }
    return { done: false, points: 0, synced: 'taken' };
  }
  return { done: false, points: 0, synced: out.status };
}

/** العضو بيسجّل (أو بيتراجع عن) تقدمه في ورد إضافي ربع ربع. */
export const updatePortionProgress = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const portionId = requireString(request.data?.portionId, 'portionId');
  const quartersRead = readQuarters(request.data?.quartersRead);
  await requireMember(groupId, uid);
  const r = await applyPortionProgress(groupId, portionId, quartersRead, { uid, manager: false });
  return { done: r.done, points: r.points };
});

// ---------------------------------------------------------------------------
// الأوراد الإضافية: متأخرة، أو موزعة، أو خانات فاضية

/**
 * الخانة الفاضية (empty) أو اللي صاحبها خرج (left) لون خانتها على الخريطة بيتبع الورد الإضافي.
 * بنقرا قبل أي كتابة في الـtransaction، وبنرجّع دالة تكتب التحديث.
 */
/**
 * ورد متأخر (من دورة فاتت) اتكمّل من الأوراد الإضافية: جزء صاحبه في خريطة الدورة دي بيبقى
 * "اتأخر واتكمّل" لما كل الحتت اللي اتقسم لها تخلص، ويرجع "متأخر" لو حد رجّع التسجيل.
 * كل القراية هنا قبل أي كتابة (شرط المعاملة).
 */
async function lateSegmentUpdater(tx: Transaction, groupId: string, portionId: string, p: PortionDoc) {
  const lateOrigins = ['carry', 'distribute', 'volunteer', 'ask'];
  if (!lateOrigins.includes(p.origin) || !p.originalUid) return (_done: boolean) => {};
  const a = (await tx.get(assignmentRef(groupId, p.cycle, p.originalUid))).data() as AssignmentDoc | undefined;
  const cRef = cycleRef(groupId, p.cycle);
  const c = (await tx.get(cRef)).data() as CycleDoc | undefined;
  if (!a || !c) return (_done: boolean) => {};
  const siblings = await tx.get(portionsCol(groupId).where('cycle', '==', p.cycle).where('originalUid', '==', p.originalUid));
  const othersDone = siblings.docs.every((d) => d.id === portionId || (d.data() as PortionDoc).status === 'done');
  return (done: boolean) => {
    const status = done && othersDone ? 'late_done' : 'late';
    tx.update(cRef, { segments: c.segments.map((s) => (s.seg === a.segment ? { ...s, status } : s)) });
  };
}

async function segmentUpdater(tx: Transaction, groupId: string, p: PortionDoc) {
  if (p.origin !== 'empty' && p.origin !== 'left' && p.origin !== 'seat') return () => {};
  const g = groupData(await tx.get(groupRef(groupId)));
  const cRef = cycleRef(groupId, p.cycle);
  const c = (await tx.get(cRef)).data() as CycleDoc | undefined;
  if (!c) return () => {};
  const seg = Math.floor((p.fromQuarter - 1) / g.wardQuarters);
  return (patch: Partial<Segment>) => {
    // ورد مقعد ثابت اتأخر عن دورته: الخانة تفضل "متأخر" لحد ما يخلص، وساعتها "اتأخر واتكمّل".
    const fixed = p.late && patch.status ? { ...patch, status: patch.status === 'done' ? 'late_done' as const : 'late' as const } : patch;
    tx.update(cRef, { segments: c.segments.map((s) => (s.seg === seg ? { ...s, ...fixed } : s)) });
  };
}

export const claimPortion = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const portionId = requireString(request.data?.portionId, 'portionId');
  await requireMember(groupId, uid);
  const pRef = portionsCol(groupId).doc(portionId);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(pRef);
    const p = snap.data() as PortionDoc | undefined;
    if (!p) throw new HttpsError('not-found', 'Portion not found.');
    if (p.status !== 'open') throw new HttpsError('failed-precondition', 'Portion already taken.');
    // حد التطوع: كام ورد العضو يقدر يكون واخده ولسه ماخلّصوش (٠ = من غير حد). الأوراد اللي الأدمن
    // حددها له أو اللي اترحّلت له من ورده مش بتتحسب (ملهاش claimedAt).
    const limit = Number(groupData(await tx.get(groupRef(groupId))).maxClaims ?? 0);
    if (limit > 0) {
      const held = await tx.get(portionsCol(groupId).where('assignee', '==', uid).where('status', '==', 'assigned'));
      const claimed = held.docs.filter((d) => d.get('claimedAt') != null).length;
      if (claimed >= limit) throw new HttpsError('failed-precondition', 'Claim limit reached.', { limit });
    }
    const setSegment = await segmentUpdater(tx, groupId, p);
    tx.update(pRef, { assignee: uid, status: 'assigned', claimedAt: FieldValue.serverTimestamp() });
    setSegment({ uid, status: 'pending' });
  });
  return { ok: true };
});

/** الأدمن أو المساعد بيحدد مين ياخد ورد متأخر، أو بيرجّعه للتطوع (uid = null). */
export const assignPortion = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const portionId = requireString(request.data?.portionId, 'portionId');
  const target: string | null = typeof request.data?.uid === 'string' ? request.data.uid : null;
  await requireManager(groupId, uid);
  if (target) await requireMember(groupId, target);
  const pRef = portionsCol(groupId).doc(portionId);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(pRef);
    const p = snap.data() as PortionDoc | undefined;
    if (!p) throw new HttpsError('not-found', 'Portion not found.');
    if (p.status === 'done') throw new HttpsError('failed-precondition', 'Portion already done.');
    const setSegment = await segmentUpdater(tx, groupId, p);
    tx.update(pRef, target ? { assignee: target, status: 'assigned' } : { assignee: null, status: 'open' });
    setSegment(target ? { uid: target, status: 'pending' } : { uid: null, status: 'open' });
  });
  if (target) {
    const g = groupData(await groupRef(groupId).get());
    await notifyUsers([target], () => ({
      ar: { title: g.name, body: 'الأدمن طلب منك تقرا ورد إضافي.' },
      en: { title: g.name, body: 'The admin asked you to read an extra portion.' },
    }), { groupId, type: 'portion' });
  }
  return { ok: true };
});

/** النسخ القديمة من التطبيق: "خلصت الورد ده" مرة واحدة. */
export const completePortion = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const portionId = requireString(request.data?.portionId, 'portionId');
  await requireMember(groupId, uid);
  const r = await applyPortionProgress(groupId, portionId, 'all', { uid, manager: false });
  return { points: r.points };
});

// ---------------------------------------------------------------------------
// الأدمن أو المساعد بيسجّل ورد عضو قراه برة التطبيق: من غير نقاط ولا أوسمة،
// ومش بيتحسب في الالتزام والسلسلة. والعضو يقدر يسجّل بنفسه بعدها عادي.

export const recordProgress = onCall(async (request) => {
  const managerUid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  await requireManager(groupId, managerUid);
  const g = groupData(await groupRef(groupId).get());
  if (g.status !== 'active') throw new HttpsError('failed-precondition', 'Khatma not started.');
  const actor = { uid: managerUid, manager: true };
  const portionId = typeof request.data?.portionId === 'string' ? request.data.portionId : null;

  let notifyUid: string | null;
  if (portionId) {
    // النسخ القديمة كانت بتبعت done بس.
    const raw = request.data?.quartersRead;
    const q: number | 'all' = raw === undefined ? (request.data?.done === true ? 'all' : 0) : readQuarters(raw);
    notifyUid = (await applyPortionProgress(groupId, portionId, q, actor)).assignee;
  } else {
    const target = requireString(request.data?.uid, 'uid');
    await applyAssignmentProgress(groupId, target, readQuarters(request.data?.quartersRead), actor);
    notifyUid = target;
  }

  if (notifyUid && notifyUid !== managerUid) {
    await notifyUsers([notifyUid], () => ({
      ar: { title: g.name, body: 'الأدمن حدّث تقدم وردك.' },
      en: { title: g.name, body: 'An admin updated your portion progress.' },
    }), { groupId, type: 'recorded' });
  }
  return { ok: true };
});

// ---------------------------------------------------------------------------
// مستخدمة من invites.ts و groups.ts

/**
 * عضو جديد دخل والختمة شغالة: لو القطعة بتاعته في الدورة الحالية لسه فاضية ومحدش أخدها،
 * بتبقى ورده بدل ما تفضل للتطوع.
 */
/** القطع اللي مقعدها فاضي وورد الدورة الحالية بتاعها لسه متاح كله (اللي ينضم عليها ياخده على طول). */
export async function openEmptySegments(groupId: string, g: GroupDoc): Promise<Set<number>> {
  const snap = await portionsCol(groupId).where('cycle', '==', g.currentCycle).where('origin', '==', 'empty').get();
  const out = new Set<number>();
  for (const d of snap.docs) {
    const p = d.data() as PortionDoc;
    if (p.status === 'open' && (p.fromQuarter - 1) % g.wardQuarters === 0 && p.quarterCount === g.wardQuarters) {
      out.add((p.fromQuarter - 1) / g.wardQuarters);
    }
  }
  return out;
}

export async function adoptEmptySegment(groupId: string, uid: string): Promise<void> {
  const g = groupData(await groupRef(groupId).get());
  if (g.status !== 'active') return;
  const member = await requireMember(groupId, uid);
  const n = g.currentCycle;
  const seg = segmentFor(member.slot, n, g.slots);
  const range = segmentRange(seg, g.wardQuarters);
  const open = await portionsCol(groupId)
    .where('cycle', '==', n).where('origin', '==', 'empty').where('fromQuarter', '==', range.fromQuarter)
    .where('status', '==', 'open').limit(1).get();
  if (open.empty) return;
  const pRef = open.docs[0].ref;
  const cRef = cycleRef(groupId, n);
  await db.runTransaction(async (tx) => {
    const [pSnap, cSnap] = await Promise.all([tx.get(pRef), tx.get(cRef)]);
    if ((pSnap.data() as PortionDoc | undefined)?.status !== 'open') return;
    const c = cSnap.data() as CycleDoc;
    tx.delete(pRef);
    tx.set(assignmentRef(groupId, n, uid), {
      ...range, segment: seg, quarterCount: g.wardQuarters, quartersRead: 0, status: 'pending', closed: false,
    });
    tx.update(cRef, { segments: c.segments.map((s) => (s.seg === seg ? { ...s, uid, status: 'pending' } : s)) });
  });
}

/**
 * عضو خرج أو اتشال: الجزء اللي لسه مقراهوش من ورده الحالي، وأي ورد إضافي عليه،
 * بيبقوا متاحين للتطوع.
 */
export async function releaseMemberWork(groupId: string, uid: string): Promise<void> {
  await releaseAssignment(groupId, uid);
  const g = groupData(await groupRef(groupId).get());
  const mine = await portionsCol(groupId).where('assignee', '==', uid).where('status', '==', 'assigned').get();
  for (const d of mine.docs) {
    const p = d.data() as PortionState;
    // ورد مقعده الثابت في الدورة الحالية: بيرجع ورد خانة فاضية (أو باقي ورد عضو خرج لو كان قرا منه).
    if (p.origin === 'seat' && g.status === 'active' && p.cycle === g.currentCycle) await releaseSeatPortion(groupId, d.id);
    else await d.ref.update({ assignee: null, status: 'open' });
  }
}

/** ورد العضو الأساسي في الدورة الحالية (لو لسه ما خلصش) بيبقى متاح للتطوع: اللي قراه محسوب، والباقي ورد مفتوح. */
export async function releaseAssignment(groupId: string, uid: string): Promise<void> {
  const g = groupData(await groupRef(groupId).get());
  if (g.status !== 'active') return;
  const n = g.currentCycle;
  const aRef = assignmentRef(groupId, n, uid);
  const cRef = cycleRef(groupId, n);
  await db.runTransaction(async (tx) => {
    const [aSnap, cSnap] = await Promise.all([tx.get(aRef), tx.get(cRef)]);
    const a = aSnap.data() as AssignmentDoc | undefined;
    if (!a || a.closed || a.status === 'done' || !cSnap.exists) return;
    const c = cSnap.data() as CycleDoc;
    const rest: QuarterRange = { fromQuarter: a.fromQuarter + a.quartersRead, toQuarter: a.toQuarter };
    tx.delete(aRef);
    tx.update(cRef, {
      segments: c.segments.map((s) => (s.seg === a.segment ? { ...s, uid: null, status: 'open' } : s)),
      remainingQuarters: FieldValue.increment(-a.quartersRead),
    });
    if (rest.fromQuarter <= rest.toQuarter) {
      tx.set(portionsCol(groupId).doc(), {
        ...rest, cycle: n, quarterCount: quarterCount(rest), assignee: null, status: 'open', origin: 'left',
        originalUid: uid, createdAt: FieldValue.serverTimestamp(),
      });
    }
  });
}

/** ورد مقعد ثابت في دورته، صاحبه ساب المقعد أو خرج: بيرجع متاح (اللي اتقرا منه محسوب، والباقي مفتوح). */
export async function releaseSeatPortion(groupId: string, portionId: string): Promise<void> {
  const pRef = portionsCol(groupId).doc(portionId);
  await db.runTransaction(async (tx) => {
    const p = (await tx.get(pRef)).data() as PortionState | undefined;
    if (!p || p.origin !== 'seat' || p.status !== 'assigned') return;
    const g = groupData(await tx.get(groupRef(groupId)));
    const cRef = cycleRef(groupId, p.cycle);
    const c = (await tx.get(cRef)).data() as CycleDoc | undefined;
    const read = p.quartersRead ?? 0;
    const seg = Math.floor((p.fromQuarter - 1) / g.wardQuarters);
    if (read > 0) {
      const rest: QuarterRange = { fromQuarter: p.fromQuarter + read, toQuarter: p.toQuarter };
      tx.update(pRef, {
        ...rest, quarterCount: quarterCount(rest), quartersRead: 0, assignee: null, status: 'open', origin: 'left',
        recordedBy: null,
      });
    } else {
      tx.update(pRef, { assignee: null, status: 'open', origin: 'empty' });
    }
    if (c) {
      tx.update(cRef, {
        segments: c.segments.map((s) => (s.seg === seg ? { seg: s.seg, uid: null, status: 'open' as const } : s)),
        ...(read > 0 ? { remainingQuarters: FieldValue.increment(-read) } : {}),
      });
    }
  });
}

/**
 * عضو خد مقعد ثابت إضافي والختمة شغالة: لو ورد المقعد في الدورة الحالية لسه فاضي كله ومحدش خده،
 * بيتسلّم له على طول. غير كده بيبدأ بيه من الدورة الجاية.
 */
export async function adoptEmptySeat(groupId: string, uid: string, slot: number): Promise<boolean> {
  const g = groupData(await groupRef(groupId).get());
  if (g.status !== 'active') return false;
  const n = g.currentCycle;
  const seg = segmentFor(slot, n, g.slots);
  const range = segmentRange(seg, g.wardQuarters);
  const open = await portionsCol(groupId)
    .where('cycle', '==', n).where('origin', '==', 'empty').where('fromQuarter', '==', range.fromQuarter)
    .where('status', '==', 'open').limit(1).get();
  if (open.empty) return false;
  const pRef = open.docs[0].ref;
  const cRef = cycleRef(groupId, n);
  return db.runTransaction(async (tx) => {
    const [pSnap, cSnap] = await Promise.all([tx.get(pRef), tx.get(cRef)]);
    const p = pSnap.data() as PortionState | undefined;
    if (!p || p.status !== 'open' || p.quarterCount !== g.wardQuarters || (p.quartersRead ?? 0) > 0) return false;
    const c = cSnap.data() as CycleDoc;
    tx.update(pRef, { assignee: uid, status: 'assigned', origin: 'seat', originalUid: uid });
    tx.update(cRef, { segments: c.segments.map((s) => (s.seg === seg ? { ...s, uid, status: 'pending' } : s)) });
    return true;
  });
}

/** الأدمن أو المساعد بيقفل الأوراد اللي لسه متقرتش من دورة فاتت (بتختفي من الأوراد الإضافية،
 * وتفضل حمرا في خريطة الدورة دي). مفيش نقاط بتتخصم من حد. */
export const closeCyclePortions = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const cycle = Number(request.data?.cycle);
  if (!Number.isInteger(cycle) || cycle < 1) throw new HttpsError('invalid-argument', 'Bad cycle.');
  await requireManager(groupId, uid);
  const g = groupData(await groupRef(groupId).get());
  if (cycle >= g.currentCycle) throw new HttpsError('failed-precondition', 'Only past cycles.');
  const snap = await portionsCol(groupId).where('cycle', '==', cycle).get();
  const writer = db.bulkWriter();
  let closed = 0;
  for (const d of snap.docs) {
    const st = (d.data() as PortionDoc).status;
    if (st === 'open' || st === 'assigned' || st === 'pending') {
      writer.update(d.ref, { status: 'closed', closedBy: uid, closedAt: FieldValue.serverTimestamp() });
      closed++;
    }
  }
  await writer.close();
  return { closed };
});
