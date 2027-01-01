// ملخص السنة: بيتحسب أول يناير للسنة اللي خلصت، ويتحفظ عند صاحبه بس (users/{uid}/recaps/{year}).
import { FieldValue, Timestamp } from 'firebase-admin/firestore';
import { logger } from 'firebase-functions/v2';
import { onSchedule } from 'firebase-functions/v2/scheduler';

import { db, GroupDoc } from './common';
import { RecapBuilder, RecapCycle, RecapPortion } from './recapCalc';

const DAY = 24 * 3600 * 1000;

async function computeRecaps(year: number, now: Date): Promise<number> {
  // هامش يوم من الناحيتين لفرق التوقيت؛ الحساب نفسه بيدقق بتوقيت المجموعة.
  const from = Timestamp.fromMillis(Date.UTC(year, 0, 1) - DAY);
  const to = Timestamp.fromMillis(Date.UTC(year + 1, 0, 1) + DAY);
  const builder = new RecapBuilder(year, now);

  // كل المجموعات، مش مجموعات العضو الحالية بس: اللي ساب مجموعة قراءته فيها بتتحسب.
  // أي خطأ بيوقف الحساب كله قبل الكتابة، عشان محدش ياخد رقم ناقص.
  for (const gDoc of (await db.collection('groups').get()).docs) {
    const g = gDoc.data() as GroupDoc;
    if (!g.currentCycle) continue;
    const [cycles, portions] = await Promise.all([
      gDoc.ref.collection('cycles').where('endsAt', '>=', from).get(),
      gDoc.ref.collection('portions').where('completedAt', '>=', from).where('completedAt', '<', to).get(),
    ]);
    const list: RecapCycle[] = [];
    for (const c of cycles.docs) {
      if ((c.get('startedAt') as Timestamp).toMillis() >= to.toMillis()) continue;
      const assignments = await c.ref.collection('assignments').get();
      list.push({
        number: c.get('number') as number,
        endsAt: (c.get('endsAt') as Timestamp).toDate(),
        closed: (c.get('number') as number) < g.currentCycle,
        khatmaAt: c.get('khatmaComplete') ? ((c.get('completedAt') as Timestamp | undefined)?.toDate() ?? null) : null,
        assignments: assignments.docs.map((d) => ({
          uid: d.id,
          done: d.get('status') === 'done',
          closed: d.get('closed') === true,
          quarterCount: Number(d.get('quarterCount')) || 0,
          quartersRead: Number(d.get('quartersRead')) || 0,
          completedAt: (d.get('completedAt') as Timestamp | null | undefined)?.toDate() ?? null,
          byManager: !!d.get('recordedBy'),
        })),
      });
    }
    builder.addGroup({
      utcOffsetMinutes: g.utcOffsetMinutes ?? 120,
      cycles: list,
      portions: portions.docs.filter((d) => d.get('status') === 'done').map((d): RecapPortion => ({
        cycle: d.get('cycle') as number,
        assignee: (d.get('assignee') as string | null) ?? null,
        originalUid: (d.get('originalUid') as string | null | undefined) ?? null,
        quarterCount: Number(d.get('quarterCount')) || 0,
        completedAt: (d.get('completedAt') as Timestamp).toDate(),
        byManager: !!d.get('recordedBy'),
        late: d.get('late') === true,
        origin: String(d.get('origin') ?? ''),
      })),
    });
  }

  const recaps = [...builder.build()];
  const writer = db.bulkWriter();
  let saved = 0;
  for (let i = 0; i < recaps.length; i += 200) {
    const chunk = recaps.slice(i, i + 200);
    const users = await db.getAll(...chunk.map(([uid]) => db.collection('users').doc(uid)));
    users.forEach((u, k) => {
      if (!u.exists) return; // حساب اتحذف: ما نرجّعش أي بيانات ليه.
      writer.set(u.ref.collection('recaps').doc(String(year)), { ...chunk[k][1], at: FieldValue.serverTimestamp() });
      saved++;
    });
  }
  await writer.close();
  return saved;
}

/** كل يوم من ١ لـ١٠ يناير (بيعيد الحساب عشان القراءة اللي اتسجلت من غير نت ووصلت متأخر). */
export const yearRecap = onSchedule(
  { schedule: '0 3 1-10 1 *', timeZone: 'Africa/Cairo', timeoutSeconds: 540, memory: '512MiB', retryCount: 1 },
  async () => {
    const now = new Date();
    const saved = await computeRecaps(now.getUTCFullYear() - 1, now);
    logger.info(`yearRecap: ${saved} recaps`);
  },
);
