// للاختبار بس: يقدّم ميعاد نهاية الدورة الحالية في مجموعة اختبار واحدة لدلوقتي،
// فالسيرفر (cycleTick كل ربع ساعة) يقفلها ويفتح اللي بعدها لوحده.
// حماية: الاسم لازم يطابق مجموعة نشطة واحدة بس وصغيرة. مفيش أسماء ولا معرّفات في اللوج.
const { initializeApp } = require('firebase-admin/app');
const { getFirestore, Timestamp } = require('firebase-admin/firestore');
initializeApp({ projectId: 'taawanu-4ca70' });
const db = getFirestore();
(async () => {
  const name = (process.env.GROUP_NAME || '').trim();
  if (!name) throw new Error('GROUP_NAME is required');
  const snap = await db.collection('groups').where('name', '==', name).get();
  const active = snap.docs.filter((d) => d.get('status') === 'active');
  console.log(`::notice::groups with that name: ${snap.size} | active: ${active.length}`);
  if (active.length !== 1) throw new Error('need exactly one active group with that name; nothing changed');
  const g = active[0];
  const seats = g.get('memberCount') ?? 0;
  if (seats > 6) throw new Error(`group has ${seats} seats taken: not a small test group; nothing changed`);
  const n = g.get('currentCycle');
  if (process.env.CHECK === 'true') {
    // قراءة بس: الدورة الحالية وميعاد نهايتها، ومتى بدأت.
    const cur = (await g.ref.collection('cycles').doc(String(n)).get()).data() || {};
    console.log(`::notice::current cycle: ${n} | started ${cur.startedAt?.toDate().toISOString()} | ends ${cur.endsAt?.toDate().toISOString()} | now ${new Date().toISOString()}`);
    return;
  }
  const now = Timestamp.fromMillis(Date.now() - 60 * 1000);
  const cRef = g.ref.collection('cycles').doc(String(n));
  const c = (await cRef.get()).data();
  if (!c) throw new Error('current cycle doc is missing; nothing changed');
  const mid = c.midAt && c.midAt.toMillis() < now.toMillis() ? c.midAt : now;
  await cRef.update({ endsAt: now, midAt: mid });
  await g.ref.update({ nextCycleAt: now });
  console.log(`::notice::cycle ${n} now ends immediately (seats taken: ${seats}). The server closes it at its next 15-minute check.`);
})().catch((e) => { console.log(`::error::${e.message}`); process.exit(1); });
