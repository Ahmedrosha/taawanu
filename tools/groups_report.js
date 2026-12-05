// تقرير المجموعات لصاحب التطبيق: بيتكتب في ملف بس (بيتشفّر بعدها)، ومفيش منه حاجة في السجل.
// من غير أسماء أعضاء ولا إيميلات ولا UIDs: أعداد بس.
const fs = require('fs');
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');

initializeApp({ projectId: 'taawanu-4ca70' });
const db = getFirestore();
const iso = (t) => (t && t.toDate ? t.toDate().toISOString() : null);

(async () => {
  const groups = await db.collection('groups').get();
  const out = [];
  for (const g of groups.docs) {
    const d = g.data();
    const cur = d.currentCycle || 0;
    let cycle = null;
    let last = g.updateTime;
    if (cur > 0) {
      const c = await g.ref.collection('cycles').doc(String(cur)).get();
      if (c.exists) {
        const cd = c.data();
        cycle = {
          number: cur,
          remainingQuarters: cd.remainingQuarters ?? null,
          startedAt: iso(cd.startedAt),
          endsAt: iso(cd.endsAt),
        };
        if (c.updateTime && c.updateTime.toMillis() > last.toMillis()) last = c.updateTime;
      }
    }
    out.push({
      name: d.name || '',
      type: d.type || 'private',
      status: d.status || 'forming',
      isOpen: d.isOpen ?? true,
      memberCount: d.memberCount || 0,
      slots: d.slots || 0,
      wardQuarters: d.wardQuarters || 0,
      cycleEvery: `${d.cycleCount || 1} ${d.cycleUnit || 'week'}`,
      khatmasCompleted: d.khatmasCompleted || 0,
      createdAt: g.createTime.toDate().toISOString(),
      lastActivity: last.toDate().toISOString(),
      cycle,
    });
  }
  fs.writeFileSync(process.env.REPORT_OUT, JSON.stringify(out));
  console.log(`::notice title=Groups report::done (${out.length})`);
})().catch((e) => { console.error(e.message); process.exit(1); });
