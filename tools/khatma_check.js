// يطلع الختمات اللي اكتملت في آخر ساعات (من غير أسماء ولا معرّفات).
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');
initializeApp({ projectId: 'taawanu-4ca70' });
const db = getFirestore();
const HOURS = Number(process.env.HOURS || 6);
(async () => {
  const since = Date.now() - HOURS * 3600e3;
  const groups = await db.collection('groups').get();
  let n = 0;
  for (const g of groups.docs) {
    const d = g.data();
    const ks = await g.ref.collection('khatmas').get();
    for (const k of ks.docs) {
      const at = k.data().completedAt?.toDate();
      if (!at || at.getTime() < since) continue;
      n++;
      const cyc = k.data().cycle;
      const c = (await g.ref.collection('cycles').doc(String(cyc)).get()).data() || {};
      const asg = await g.ref.collection('cycles').doc(String(cyc)).collection('assignments').get();
      let last = null;
      for (const a of asg.docs) {
        const t = a.data().completedAt?.toDate();
        if (t && (!last || t > last)) last = t;
      }
      const ends = c.endsAt?.toDate();
      console.log(`::notice::khatma cycle=${cyc} | group currentCycle=${d.currentCycle} | khatmasCompleted=${d.khatmasCompleted} | members=${d.memberCount ?? '?'} | completedAt=${at.toISOString()} | cycle endsAt=${ends?.toISOString()} | last reading at=${last?.toISOString()} | remainingQuarters=${c.remainingQuarters}`);
    }
  }
  console.log(`::notice::found ${n} khatma(s) in the last ${HOURS}h`);
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
