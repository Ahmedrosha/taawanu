// أكتر من ورد ثابت للعضو: المقعد الأساسي (slot) ومعاه مقاعد إضافية (extraSlots).
// ورد المقعد الإضافي في كل دورة portion متسلّم لصاحبه (origin = 'seat')، فبيتقري ويتسجّل زي الأوراد الإضافية.
import { FieldValue } from 'firebase-admin/firestore';
import { HttpsError, onCall } from 'firebase-functions/v2/https';

import {
  db, groupData, groupRef, isManager, MemberDoc, memberRef, requireMember, requireString, requireUid,
} from './common';
import { adoptEmptySeat, portionsCol, releaseAssignment, releaseSeatPortion } from './cycles';
import { notifyUsers } from './notify';
import { pickCycle, rangeLabel, seatLimit, seatsOf, segmentFor, segmentRange, slotForSegment } from './rotation';
import { parseSegment, ValidationError } from './validation';

function readSegment(raw: unknown, slots: number): number {
  try {
    const s = parseSegment(raw, slots);
    if (s === null) throw new HttpsError('invalid-argument', 'segment is required');
    return s;
  } catch (e) {
    if (e instanceof ValidationError) throw new HttpsError('invalid-argument', e.message);
    throw e;
  }
}

/** مين بيعدّل مقاعد مين: العضو لنفسه، أو الأدمن والمساعد لأي عضو. */
async function seatTarget(groupId: string, caller: string, rawUid: unknown): Promise<{ target: string; byManager: boolean }> {
  const me = await requireMember(groupId, caller);
  const target = typeof rawUid === 'string' && rawUid.length > 0 ? rawUid : caller;
  if (target === caller) return { target, byManager: false };
  if (!isManager(me.role)) throw new HttpsError('permission-denied', 'Admins only.');
  await requireMember(groupId, target);
  return { target, byManager: true };
}

/** ورد المقعد الإضافي بتاع الدورة دي يرجع متاح لو لسه ما خلصش (واللي اتقرا منه محسوب). */
async function releaseSeatOf(groupId: string, g: { currentCycle: number; wardQuarters: number }, uid: string, segment: number): Promise<void> {
  const from = segmentRange(segment, g.wardQuarters).fromQuarter;
  const snap = await portionsCol(groupId)
    .where('cycle', '==', g.currentCycle).where('origin', '==', 'seat').where('fromQuarter', '==', from).get();
  for (const d of snap.docs) {
    if (d.get('assignee') === uid && d.get('status') === 'assigned') await releaseSeatPortion(groupId, d.id);
  }
}

/**
 * العضو ياخد ورد ثابت كمان (segment = الجزء في الدورة الحالية، أو الأولى قبل البداية).
 * لو ورد الدورة دي لسه فاضي بياخده على طول، وإلا بيبدأ بيه من الدورة الجاية.
 * replace = ورد إضافي من أوراده يتبدّل بالجديد (العدد ما بيزيدش، وباقي أوراده وقرايتها زي ما هي).
 */
export const addSeat = onCall(async (request) => {
  const caller = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const { target, byManager } = await seatTarget(groupId, caller, request.data?.uid);
  const gRef = groupRef(groupId);
  const mRef = memberRef(groupId, target);

  const out = await db.runTransaction(async (tx) => {
    const g = groupData(await tx.get(gRef));
    const segment = readSegment(request.data?.segment, g.slots);
    const mSnap = await tx.get(mRef);
    if (!mSnap.exists) throw new HttpsError('not-found', 'Not a member.');
    const m = mSnap.data() as MemberDoc;
    const mine = seatsOf(m);
    const cycle = pickCycle(g.status, g.currentCycle, false);
    const rawReplace = request.data?.replace;
    const replaceSeg = rawReplace === undefined || rawReplace === null ? null : readSegment(rawReplace, g.slots);
    const oldSlot = replaceSeg === null ? null : slotForSegment(replaceSeg, cycle, g.slots);
    if (oldSlot !== null && !mine.slice(1).includes(oldSlot)) {
      // الأساسي بيتغيّر من moveMember.
      throw new HttpsError('invalid-argument', 'replace must be one of the extra portions.');
    }
    if (oldSlot === null) {
      const limit = seatLimit(g.maxSeats, g.wardQuarters);
      if (mine.length >= limit) throw new HttpsError('failed-precondition', 'Portion limit reached.', { limit });
      if (g.memberCount >= g.slots) throw new HttpsError('resource-exhausted', 'Group is full.');
    }
    const slot = slotForSegment(segment, cycle, g.slots);
    const members = await tx.get(gRef.collection('members'));
    if (members.docs.some((d) => seatsOf(d.data() as MemberDoc).includes(slot))) {
      throw new HttpsError('already-exists', 'Segment taken.');
    }
    if (oldSlot !== null) {
      tx.update(mRef, { extraSlots: mine.slice(1).map((s) => (s === oldSlot ? slot : s)) });
    } else {
      tx.update(mRef, { extraSlots: [...mine.slice(1), slot] });
      tx.update(gRef, { memberCount: g.memberCount + 1, hasFreeSlots: g.memberCount + 1 < g.slots });
    }
    return { slot, segment, g, replaceSeg };
  });

  if (out.replaceSeg !== null && out.g.status === 'active') await releaseSeatOf(groupId, out.g, target, out.replaceSeg);
  const now = await adoptEmptySeat(groupId, target, out.slot);
  if (byManager) {
    const r = segmentRange(out.segment, out.g.wardQuarters);
    const old = out.replaceSeg === null ? null : segmentRange(out.replaceSeg, out.g.wardQuarters);
    await notifyUsers([target], () => (old
      ? {
        ar: { title: out.g.name, body: `الأدمن بدّل ورد من أورادك الثابتة: ${rangeLabel(old, 'ar')} بقى ${rangeLabel(r, 'ar')}` },
        en: { title: out.g.name, body: `An admin changed one of your fixed portions: ${rangeLabel(old, 'en')} is now ${rangeLabel(r, 'en')}` },
      }
      : {
        ar: { title: out.g.name, body: `الأدمن ضاف لك ورد ثابت: ${rangeLabel(r, 'ar')}` },
        en: { title: out.g.name, body: `An admin gave you another fixed portion: ${rangeLabel(r, 'en')}` },
      }), { groupId, type: 'moved' });
  }
  // startsNow: ورد الدورة دي اتسلّم له. غير كده بيبدأ من الدورة الجاية.
  return { ok: true, slot: out.slot, startsNow: now || out.g.status !== 'active' };
});

/**
 * العضو يسيب ورد من أوراده الثابتة ويحتفظ بالباقي (segment = الجزء في الدورة الحالية، أو الأولى قبل البداية).
 * لو ساب الأساسي، واحد من الإضافية بيبقى هو الأساسي. آخر ورد مبيتسابش: يخرج من المجموعة.
 * ورد الدورة دي اللي لسه ما خلصش بيبقى متاح (واللي اتقرا منه محسوب).
 */
export const dropSeat = onCall(async (request) => {
  const caller = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const { target, byManager } = await seatTarget(groupId, caller, request.data?.uid);
  const gRef = groupRef(groupId);
  const mRef = memberRef(groupId, target);

  const out = await db.runTransaction(async (tx) => {
    const g = groupData(await tx.get(gRef));
    const segment = readSegment(request.data?.segment, g.slots);
    const mSnap = await tx.get(mRef);
    if (!mSnap.exists) throw new HttpsError('not-found', 'Not a member.');
    const m = mSnap.data() as MemberDoc;
    const mine = seatsOf(m);
    const slot = slotForSegment(segment, pickCycle(g.status, g.currentCycle, false), g.slots);
    if (!mine.includes(slot)) throw new HttpsError('not-found', 'Not your portion.');
    if (mine.length < 2) throw new HttpsError('failed-precondition', 'Last portion: leave the group instead.');
    const primary = slot === m.slot;
    const rest = mine.filter((s) => s !== slot);
    // ساب الأساسي: أول مقعد إضافي (بترتيب الأجزاء في الدورة دي) يبقى الأساسي.
    const cycle = pickCycle(g.status, g.currentCycle, false);
    if (primary) rest.sort((a, b) => segmentFor(a, cycle, g.slots) - segmentFor(b, cycle, g.slots));
    const newSlot = primary ? rest[0] : m.slot;
    const extra = rest.filter((s) => s !== newSlot);
    tx.update(mRef, { slot: newSlot, extraSlots: extra.length ? extra : FieldValue.delete() });
    tx.update(gRef, { memberCount: Math.max(0, g.memberCount - 1), hasFreeSlots: true });
    return { g, segment, primary };
  });

  if (out.g.status === 'active') {
    if (out.primary) {
      await releaseAssignment(groupId, target);
    } else {
      await releaseSeatOf(groupId, out.g, target, out.segment);
    }
  }
  if (byManager) {
    const r = segmentRange(out.segment, out.g.wardQuarters);
    await notifyUsers([target], () => ({
      ar: { title: out.g.name, body: `الأدمن شال من أورادك الثابتة: ${rangeLabel(r, 'ar')}` },
      en: { title: out.g.name, body: `An admin removed one of your fixed portions: ${rangeLabel(r, 'en')}` },
    }), { groupId, type: 'moved' });
  }
  return { ok: true };
});
