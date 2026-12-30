// إنشاء المجموعات وإدارتها: الإعدادات، والأدوار، والخروج، والحذف.
import { getAuth } from 'firebase-admin/auth';
import { FieldValue } from 'firebase-admin/firestore';
import { HttpsError, onCall } from 'firebase-functions/v2/https';

import {
  assignmentRef, cycleRef, db, groupData, groupRef, MemberDoc, memberRef, requireManager, requireMember,
  requireString, requireUid, Role, userDisplay, userGroupIndexRef,
} from './common';
import { applyAssignmentProgress, applyPortionProgress, releaseMemberWork, rescheduleCurrentCycle } from './cycles';
import { notifyUsers } from './notify';
import { rangeLabel, seatCap, seatsOf, segmentFor, segmentRange, slotForSegment } from './rotation';
import { cleanDisplayName, CYCLE_UNITS, LATE_POLICIES, parseNewGroup, parseSegment, ValidationError } from './validation';

/** حد أقصى لعدد المجموعات اللي المستخدم الواحد يقدر يعملها، ضد الإساءة. */
const MAX_GROUPS_CREATED_PER_USER = 20;

function asInvalid(e: unknown): never {
  if (e instanceof ValidationError) throw new HttpsError('invalid-argument', e.message);
  throw e;
}

export const createGroup = onCall(async (request) => {
  const uid = requireUid(request);
  let input;
  let startSegment = 0;
  // أقصى أوراد ثابتة للعضو (الافتراضي ١)، وأوراد الأدمن الزيادة لو اختار أكتر من ورد.
  let maxSeats = 1;
  const extraSlots: number[] = [];
  try {
    input = parseNewGroup(request.data);
    // الأدمن بيختار الجزء اللي هيبدأ بيه (مثلًا لو جاي من ختمة شغالة على الواتساب).
    startSegment = parseSegment(request.data?.startSegment, input.slots) ?? 0;
    const cap = seatCap(input.wardQuarters);
    const rawMax = request.data?.maxSeats;
    if (rawMax !== undefined && rawMax !== null) {
      if (typeof rawMax !== 'number' || !Number.isInteger(rawMax) || rawMax < 1 || rawMax > cap) {
        throw new ValidationError(`maxSeats must be 1 to ${cap}`);
      }
      maxSeats = rawMax;
    }
    const rawExtra: unknown[] = Array.isArray(request.data?.extraSegments) ? request.data.extraSegments : [];
    const primary = slotForSegment(startSegment, 1, input.slots);
    for (const x of rawExtra) {
      const seg = parseSegment(x, input.slots);
      if (seg === null) continue;
      const s = slotForSegment(seg, 1, input.slots);
      if (s !== primary && !extraSlots.includes(s)) extraSlots.push(s);
    }
    if (extraSlots.length + 1 > maxSeats) throw new ValidationError('Too many portions for the admin');
  } catch (e) {
    asInvalid(e);
  }

  const created = await db.collection('groups').where('adminId', '==', uid).count().get();
  if (created.data().count >= MAX_GROUPS_CREATED_PER_USER) {
    throw new HttpsError('resource-exhausted', 'Too many groups created.');
  }

  const me = await userDisplay(uid);
  const ref = db.collection('groups').doc();
  const now = FieldValue.serverTimestamp();
  const batch = db.batch();
  batch.set(ref, {
    ...input,
    adminId: uid,
    memberCount: 1 + extraSlots.length,
    hasFreeSlots: input.slots > 1 + extraSlots.length,
    ...(maxSeats > 1 ? { maxSeats } : {}),
    status: 'forming',
    currentCycle: 0,
    khatmasCompleted: 0,
    isOpen: true,
    createdAt: now,
  });
  batch.set(ref.collection('members').doc(uid), {
    role: 'admin', slot: slotForSegment(startSegment, 1, input.slots), joinedAt: now, name: me.name, points: 0, readCount: 0,
    ...(extraSlots.length ? { extraSlots } : {}),
    ...(me.photoUrl ? { photoUrl: me.photoUrl } : {}),
  });
  batch.set(userGroupIndexRef(uid, ref.id), {
    name: input.name, type: input.type, role: 'admin', wardQuarters: input.wardQuarters, joinedAt: now,
  });
  await batch.commit();
  return { groupId: ref.id };
});

/** تعديل إعدادات المجموعة (الأدمن والمساعد). الورد والنوع مبيتغيروش. */
export const updateGroupSettings = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  await requireManager(groupId, uid);
  const d = request.data ?? {};
  const update: Record<string, unknown> = {};

  if (d.name !== undefined) {
    const name = typeof d.name === 'string' ? d.name.trim() : '';
    if (name.length < 1 || name.length > 60) throw new HttpsError('invalid-argument', 'name must be 1 to 60 characters');
    update.name = name;
  }
  const ints: [string, number, number][] = [
    ['cycleCount', 1, 30], ['cycleStartDay', 0, 6], ['cycleStartHour', 0, 23],
    ['cycleStartDayOfMonth', 1, 28], ['utcOffsetMinutes', -720, 840],
  ];
  for (const [field, min, max] of ints) {
    if (d[field] === undefined) continue;
    const v = d[field];
    if (typeof v !== 'number' || !Number.isInteger(v) || v < min || v > max) {
      throw new HttpsError('invalid-argument', `${field} out of range`);
    }
    update[field] = v;
  }
  if (d.cycleUnit !== undefined) {
    if (!(CYCLE_UNITS as readonly string[]).includes(d.cycleUnit)) throw new HttpsError('invalid-argument', 'cycleUnit');
    update.cycleUnit = d.cycleUnit;
  }
  if (d.lateDefault !== undefined) {
    if (!(LATE_POLICIES as readonly string[]).includes(d.lateDefault)) throw new HttpsError('invalid-argument', 'lateDefault');
    update.lateDefault = d.lateDefault;
  }
  if (d.isOpen !== undefined) {
    if (typeof d.isOpen !== 'boolean') throw new HttpsError('invalid-argument', 'isOpen');
    update.isOpen = d.isOpen;
  }
  if (d.maxClaims !== undefined) {
    const v = d.maxClaims;
    if (typeof v !== 'number' || !Number.isInteger(v) || v < 0 || v > 10) throw new HttpsError('invalid-argument', 'maxClaims');
    update.maxClaims = v;
  }
  const before = (await groupRef(groupId).get()).data() ?? {};
  if (d.maxSeats !== undefined) {
    // أقصى عدد أوراد ثابتة للعضو: من ١ لحد ما يساوي ٦ أجزاء على حسب حجم الورد.
    const v = d.maxSeats;
    const cap = seatCap(Number(before.wardQuarters) || 8);
    if (typeof v !== 'number' || !Number.isInteger(v) || v < 1 || v > cap) {
      throw new HttpsError('invalid-argument', 'maxSeats', { max: cap });
    }
    update.maxSeats = v;
  }
  if (Object.keys(update).length === 0) return { ok: true };

  await groupRef(groupId).update(update);
  // تغيير المواعيد بيعدّل نهاية الدورة الحالية (مش بس اللي بعدها).
  const scheduleFields = ['cycleCount', 'cycleUnit', 'cycleStartDay', 'cycleStartHour', 'cycleStartDayOfMonth', 'utcOffsetMinutes'];
  let cycleEndsAt: string | null = null;
  if (scheduleFields.some((f) => update[f] !== undefined && update[f] !== before[f])) {
    const end = await rescheduleCurrentCycle(groupId);
    cycleEndsAt = end ? end.toISOString() : null;
  }
  if (update.name) {
    const members = await groupRef(groupId).collection('members').get();
    const writer = db.bulkWriter();
    members.forEach((m) => writer.set(userGroupIndexRef(m.id, groupId), { name: update.name }, { merge: true }));
    await writer.close();
  }
  return { ok: true, cycleEndsAt };
});

export async function removeFromGroup(groupId: string, uid: string): Promise<void> {
  await releaseMemberWork(groupId, uid);
  await db.runTransaction(async (tx) => {
    const gSnap = await tx.get(groupRef(groupId));
    const g = groupData(gSnap);
    const m = (await tx.get(memberRef(groupId, uid))).data() as MemberDoc | undefined;
    tx.delete(memberRef(groupId, uid));
    tx.delete(userGroupIndexRef(uid, groupId));
    tx.update(groupRef(groupId), {
      // بيفضّي مقاعده كلها (الأساسي والإضافية).
      memberCount: Math.max(0, g.memberCount - (m ? seatsOf(m).length : 1)),
      hasFreeSlots: true,
      // الخرايط القديمة تفضل تعرض اسمه الحقيقي (مع "خرج").
      ...(m?.name ? { [`formerNames.${uid}`]: m.name } : {}),
    });
  });
}

/** العضو يخرج بنفسه. الأدمن لازم ينقل الأدمنية أو يحذف المجموعة الأول. */
export const leaveGroup = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const me = await requireMember(groupId, uid);
  if (me.role === 'admin') throw new HttpsError('failed-precondition', 'Transfer admin or delete the group first.');
  await removeFromGroup(groupId, uid);
  return { ok: true };
});

/** الأدمن أو المساعد يشيل عضو عادي، والأدمن بس يشيل مساعد. */
export const removeMember = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const target = requireString(request.data?.uid, 'uid');
  const me = await requireManager(groupId, uid);
  if (target === uid) throw new HttpsError('invalid-argument', 'Use leaveGroup.');
  const them = await requireMember(groupId, target);
  const allowed = them.role === 'member' || (them.role === 'assistant' && me.role === 'admin');
  if (!allowed) throw new HttpsError('permission-denied', 'Not allowed.');
  await removeFromGroup(groupId, target);
  return { ok: true };
});

/** الأدمن يرقّي عضو لمساعد أو يرجّعه عضو. */
export const setRole = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const target = requireString(request.data?.uid, 'uid');
  const role = request.data?.role as Role;
  if (role !== 'assistant' && role !== 'member') throw new HttpsError('invalid-argument', 'role');
  const me = await requireMember(groupId, uid);
  if (me.role !== 'admin') throw new HttpsError('permission-denied', 'Admin only.');
  const them = await requireMember(groupId, target);
  if (them.role === 'admin') throw new HttpsError('failed-precondition', 'Cannot change the admin.');
  const batch = db.batch();
  batch.update(memberRef(groupId, target), { role });
  batch.set(userGroupIndexRef(target, groupId), { role }, { merge: true });
  await batch.commit();
  return { ok: true };
});

/**
 * الأدمن أو المساعد بيكتب اسم لعضو (مثلًا عضو مالوش اسم). الاسم بيتغير في المجموعة دي بس،
 * ولو العضو كتب اسمه بنفسه بعد كده، اسمه هو اللي بيظهر. المساعد بيعدّل أسماء الأعضاء العاديين بس.
 */
export const setMemberName = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const target = requireString(request.data?.uid, 'uid');
  const name = cleanDisplayName(request.data?.name);
  if (!name) throw new HttpsError('invalid-argument', 'Name must be 1 to 60 characters.');
  const me = await requireManager(groupId, uid);
  const them = await requireMember(groupId, target);
  if (target !== uid && them.role === 'admin') throw new HttpsError('permission-denied', 'Cannot rename the admin.');
  if (me.role !== 'admin' && target !== uid && them.role !== 'member') {
    throw new HttpsError('permission-denied', 'Assistants can rename members only.');
  }
  await memberRef(groupId, target).update({ name });
  return { name };
});

interface MovePlan {
  n: number;
  newSlot: number;
  oldSlot: number;
  oldSeg: number;
  other: { uid: string; name: string; read: number } | null;
  myRead: number;
  /** الخانة الجديدة فاضية بس واخدها متطوع (ورد إضافي). */
  volunteer: { uid: string; name: string; read: number; portionId: string } | null;
  segPortions: { id: string; assignee: string | null; read: number; done: boolean }[];
  quarterCount: number;
}

/** أوراد الدورة اللي جوه جزء معيّن (خانة فاضية أو ورد عضو خرج)، من غير المقفولة. */
async function segmentPortions(groupId: string, n: number, segment: number, wardQuarters: number) {
  const from = segment * wardQuarters + 1;
  const to = (segment + 1) * wardQuarters;
  const snap = await groupRef(groupId).collection('portions')
    .where('cycle', '==', n).where('origin', 'in', ['empty', 'left']).get();
  return snap.docs
    .filter((d) => d.get('status') !== 'closed' && (d.get('fromQuarter') as number) >= from && (d.get('fromQuarter') as number) <= to)
    .map((d) => ({
      id: d.id,
      assignee: (d.get('assignee') as string | null | undefined) ?? null,
      read: (d.get('quartersRead') as number | undefined) ?? 0,
      done: d.get('status') === 'done',
    }));
}

/** بنقرا الوضع الحالي: الجزء الجديد مع مين، وكل واحد قرا كام ربع. */
async function planMove(groupId: string, target: string, segment: number): Promise<MovePlan & { active: boolean; same: boolean }> {
  const g = groupData(await groupRef(groupId).get());
  const active = g.status === 'active';
  const n = active ? g.currentCycle : 1;
  const members = await groupRef(groupId).collection('members').get();
  const mine = members.docs.find((d) => d.id === target);
  if (!mine) throw new HttpsError('not-found', 'Not a member.');
  const oldSlot = mine.get('slot') as number;
  const newSlot = slotForSegment(segment, n, g.slots);
  // الجزء ده مقعد ثابت إضافي لحد (حتى العضو نفسه): النقل والتبديل مش بيمشوا عليه.
  if (members.docs.some((d) => seatsOf(d.data() as MemberDoc).slice(1).includes(newSlot))) {
    throw new HttpsError('already-exists', 'Segment taken.', { reason: 'extra-seat' });
  }
  const otherDoc = members.docs.find((d) => d.id !== target && d.get('slot') === newSlot);
  const oldSeg = segmentFor(oldSlot, n, g.slots);
  const readOf = async (uid: string) => {
    if (!active) return 0;
    const a = await assignmentRef(groupId, n, uid).get();
    return a.exists && !a.get('closed') ? ((a.get('quartersRead') as number | undefined) ?? 0) : 0;
  };
  let volunteer: MovePlan['volunteer'] = null;
  // كل الأوراد المفتوحة أو اللي اتقرت للجزء الجديد (خانة فاضية أو ورد عضو خرج). لازم تتصفّر قبل ما تتمسح.
  let segPortions: MovePlan['segPortions'] = [];
  if (active && !otherDoc) {
    segPortions = await segmentPortions(groupId, n, segment, g.wardQuarters);
    const p = segPortions.find((x) => x.assignee);
    if (p) {
      const v = members.docs.find((d) => d.id === p.assignee);
      volunteer = { uid: p.assignee!, name: (v?.get('name') as string | undefined) ?? '', read: p.read, portionId: p.id };
    }
  }
  return {
    active,
    same: oldSlot === newSlot,
    n, newSlot, oldSlot, oldSeg,
    other: otherDoc ? { uid: otherDoc.id, name: otherDoc.get('name') as string, read: await readOf(otherDoc.id) } : null,
    myRead: await readOf(target),
    volunteer,
    segPortions,
    quarterCount: g.wardQuarters,
  };
}

/**
 * تغيير الجزء بتاع عضو، وبيتطبّق على طول في الدورة الحالية (أو الأولى قبل البداية).
 * - الأدمن والمساعد: في أي وقت. لو الجزء مع عضو تاني بيتبادلوا، ولو مع متطوع بيتشال منه.
 *   لو حد فيهم كان قرا منه، اللي اتقرا بيتمسح (والنقاط بترجع) وكل واحد يبدأ ورده الجديد من الأول.
 *   أول مرة بيرجع { applied: 'confirm', ... } عشان التطبيق يسأل، وبعد التأكيد بيتبعت confirm: true.
 * - العضو نفسه: لجزء فاضي بس، وقبل بداية الختمة.
 */
export const moveMember = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const target = requireString(request.data?.uid, 'uid');
  // التطبيق الجديد بيبعت confirm: false أول مرة عشان يسأل. النسخ القديمة مبتبعتهوش، فالتغيير بيتطبّق على طول.
  const askFirst = request.data?.confirm === false;
  const me = await requireMember(groupId, uid);
  const manager = me.role === 'admin' || me.role === 'assistant';
  if (!manager && target !== uid) throw new HttpsError('permission-denied', 'Admins only.');
  const g0 = groupData(await groupRef(groupId).get());
  let segment = -1;
  try {
    segment = parseSegment(request.data?.segment, g0.slots) ?? -1;
  } catch (e) {
    asInvalid(e);
  }
  if (segment < 0) throw new HttpsError('invalid-argument', 'segment is required');

  const plan = await planMove(groupId, target, segment);
  if (plan.same) return { ok: true, applied: 'none' };

  if (!manager) {
    // العضو يغيّر ورده بنفسه قبل بداية الختمة بس. بعد البداية التغيير للأدمن والمساعد.
    if (plan.active) throw new HttpsError('failed-precondition', 'Khatma already started.');
    if (plan.other || plan.volunteer) throw new HttpsError('already-exists', 'Segment taken.');
  } else if (askFirst && (plan.other || plan.volunteer || plan.myRead > 0)) {
    return {
      ok: true,
      applied: 'confirm',
      other: plan.other,
      volunteer: plan.volunteer ? { uid: plan.volunteer.uid, name: plan.volunteer.name, read: plan.volunteer.read } : null,
      myRead: plan.myRead,
      quarterCount: plan.quarterCount,
    };
  }

  if (plan.active) {
    // اللي اتقرا بيتمسح الأول (بنفس طريقة التراجع: النقاط وعدّاد الختمة بيرجعوا).
    const actor = { uid, manager: true };
    if (plan.myRead > 0) await applyAssignmentProgress(groupId, target, 0, actor);
    if (plan.other && plan.other.read > 0) await applyAssignmentProgress(groupId, plan.other.uid, 0, actor);
    // أي ورد للجزء الجديد كان اتقرا (حتى لو الأدمن سجّله من غير حد) بيتصفّر، عشان عدّاد الختمة ميتنقصش مرتين.
    for (const p of plan.segPortions) {
      if (p.read > 0 || p.done) await applyPortionProgress(groupId, p.id, 0, actor);
    }
  }

  const gRef = groupRef(groupId);
  await db.runTransaction(async (tx) => {
    const g = groupData(await tx.get(gRef));
    const { n, newSlot, oldSlot, oldSeg } = plan;
    const mineRef = memberRef(groupId, target);
    const otherRef = plan.other ? memberRef(groupId, plan.other.uid) : null;
    const [mineSnap, otherSnap] = await Promise.all([tx.get(mineRef), otherRef ? tx.get(otherRef) : Promise.resolve(null)]);
    // لو حاجة اتغيرت في النص (حد تاني نقل في نفس اللحظة) نطلب يعيد.
    if (mineSnap.get('slot') !== oldSlot || (otherSnap && otherSnap.get('slot') !== newSlot)) {
      throw new HttpsError('aborted', 'Changed meanwhile, try again.');
    }

    if (g.status !== 'active') {
      tx.update(mineRef, { slot: newSlot, nowSegment: FieldValue.delete() });
      if (otherRef) tx.update(otherRef, { slot: oldSlot, nowSegment: FieldValue.delete() });
      return;
    }

    const cRef = cycleRef(groupId, n);
    const myARef = assignmentRef(groupId, n, target);
    const otherARef = plan.other ? assignmentRef(groupId, n, plan.other.uid) : null;
    const segQuery = gRef.collection('portions').where('cycle', '==', n).where('origin', 'in', ['empty', 'left']);
    const [cSnap, myASnap, segSnap] = await Promise.all([tx.get(cRef), tx.get(myARef), tx.get(segQuery)]);
    const range = (seg: number) => ({ fromQuarter: seg * g.wardQuarters + 1, toQuarter: (seg + 1) * g.wardQuarters });
    const fresh = (seg: number) => ({
      ...range(seg), segment: seg, quarterCount: g.wardQuarters, quartersRead: 0, status: 'pending', closed: false,
    });

    tx.update(mineRef, { slot: newSlot, nowSegment: FieldValue.delete() });
    if (otherRef) tx.update(otherRef, { slot: oldSlot, nowSegment: FieldValue.delete() });
    if (!cSnap.exists) return;

    const c = cSnap.data()!;
    const segs = (c.segments as { seg: number; uid: string | null; status: string }[]).map((s) => ({ ...s }));
    const setSeg = (seg: number, owner: string | null) => {
      const s = segs.find((x) => x.seg === seg);
      if (s) {
        s.uid = owner;
        s.status = owner ? 'pending' : 'open';
      }
    };
    // العضو كان ليه ورد في الدورة دي؟ (لو دخل والجزء بتاعه كان مع متطوع، ممكن ميكونش ليه.)
    const hadPortion = myASnap.exists && !myASnap.get('closed');

    tx.set(myARef, fresh(segment));
    setSeg(segment, target);
    // الجزء الجديد كله بقى مع العضو: الأوراد اللي كانت عليه بتتمسح. ورد العضو اللي خرج كان باقي الجزء بس،
    // واللي العضو ده قراه قبل ما يخرج كان اتشال من العدّاد، فبيرجع لأن العضو الجديد هيقرا الجزء كله.
    const segFrom = segment * g.wardQuarters + 1;
    const segTo = (segment + 1) * g.wardQuarters;
    let giveBack = 0;
    for (const d of plan.other ? [] : segSnap.docs) {
      const from = d.get('fromQuarter') as number;
      if (d.get('status') === 'closed' || from < segFrom || from > segTo) continue;
      if (d.get('status') === 'done') {
        throw new HttpsError('aborted', 'Changed meanwhile, try again.');
      }
      giveBack += from - segFrom;
      tx.delete(d.ref);
    }
    if (plan.other && otherARef) {
      tx.set(otherARef, fresh(oldSeg));
      setSeg(oldSeg, plan.other.uid);
    } else if (hadPortion) {
      // جزؤه القديم بيبقى متاح للتطوع.
      setSeg(oldSeg, null);
      tx.set(gRef.collection('portions').doc(), {
        ...range(oldSeg), cycle: n, quarterCount: g.wardQuarters, assignee: null, status: 'open', origin: 'empty',
        createdAt: FieldValue.serverTimestamp(),
      });
    }
    tx.update(cRef, { segments: segs, ...(giveBack > 0 ? { remainingQuarters: FieldValue.increment(giveBack) } : {}) });
  });

  // إشعار للي ورده اتغير (غير اللي عمل التغيير).
  const g = groupData(await gRef.get());
  const changes = new Map<string, number>();
  if (target !== uid) changes.set(target, segment);
  if (plan.other && plan.other.uid !== uid) changes.set(plan.other.uid, plan.oldSeg);
  if (plan.volunteer && plan.volunteer.uid !== uid) changes.set(plan.volunteer.uid, -1);
  if (changes.size) {
    await notifyUsers([...changes.keys()], (to) => {
      const seg = changes.get(to)!;
      if (seg < 0) {
        return {
          ar: { title: g.name, body: 'الأدمن غيّر توزيع الأوراد، والورد الإضافي اللي كان معاك اتشال.' },
          en: { title: g.name, body: 'An admin rearranged the portions; the extra portion you had was removed.' },
        };
      }
      const r = segmentRange(seg, g.wardQuarters);
      return {
        ar: { title: g.name, body: `الأدمن غيّر وردك: ${rangeLabel(r, 'ar')}` },
        en: { title: g.name, body: `An admin changed your portion: ${rangeLabel(r, 'en')}` },
      };
    }, { groupId, type: 'moved' });
  }
  return { ok: true, applied: 'now' };
});

/** الأدمن ينقل الأدمنية لعضو تاني، وهو بيبقى مساعد. */
export const transferAdmin = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const target = requireString(request.data?.uid, 'uid');
  const me = await requireMember(groupId, uid);
  if (me.role !== 'admin') throw new HttpsError('permission-denied', 'Admin only.');
  await requireMember(groupId, target);
  if (target === uid) return { ok: true };
  const batch = db.batch();
  batch.update(memberRef(groupId, target), { role: 'admin' });
  batch.update(memberRef(groupId, uid), { role: 'assistant' });
  batch.set(userGroupIndexRef(target, groupId), { role: 'admin' }, { merge: true });
  batch.set(userGroupIndexRef(uid, groupId), { role: 'assistant' }, { merge: true });
  batch.update(groupRef(groupId), { adminId: target });
  await batch.commit();
  return { ok: true };
});

/** الأدمن يحذف المجموعة بكل بياناتها. */
export const deleteGroup = onCall(async (request) => {
  const uid = requireUid(request);
  const groupId = requireString(request.data?.groupId, 'groupId');
  const me = await requireMember(groupId, uid);
  if (me.role !== 'admin') throw new HttpsError('permission-denied', 'Admin only.');
  await deleteGroupData(groupId);
  return { ok: true };
});


export async function deleteGroupData(groupId: string): Promise<void> {
  const members = await groupRef(groupId).collection('members').get();
  const invites = await db.collection('invites').where('groupId', '==', groupId).get();
  const writer = db.bulkWriter();
  members.forEach((m) => writer.delete(userGroupIndexRef(m.id, groupId)));
  invites.forEach((i) => writer.delete(i.ref));
  await writer.close();
  await db.recursiveDelete(groupRef(groupId));
}

/**
 * حذف الحساب (مطلوب من Apple وGoogle): بيخرج المستخدم من كل مجموعاته،
 * ولو هو أدمن بينقل الأدمنية لمساعد أو لأكتر عضو نقاطًا، ولو لوحده بيحذف المجموعة.
 * وبعدها بيمسح ملفه وحسابه.
 */
export const deleteAccount = onCall(async (request) => {
  const uid = requireUid(request);
  const index = await db.collection('users').doc(uid).collection('groups').get();
  for (const entry of index.docs) {
    const groupId = entry.id;
    const meSnap = await memberRef(groupId, uid).get();
    if (!meSnap.exists) continue;
    if (meSnap.get('role') === 'admin') {
      const others = (await groupRef(groupId).collection('members').get()).docs.filter((d) => d.id !== uid);
      if (others.length === 0) {
        await deleteGroupData(groupId);
        continue;
      }
      const next = others.find((d) => d.get('role') === 'assistant')
        ?? others.sort((a, b) => (b.get('points') ?? 0) - (a.get('points') ?? 0))[0];
      const batch = db.batch();
      batch.update(memberRef(groupId, next.id), { role: 'admin' });
      batch.set(userGroupIndexRef(next.id, groupId), { role: 'admin' }, { merge: true });
      batch.update(groupRef(groupId), { adminId: next.id });
      await batch.commit();
    }
    await removeFromGroup(groupId, uid);
  }
  await db.recursiveDelete(db.collection('users').doc(uid));
  await getAuth().deleteUser(uid);
  return { ok: true };
});
