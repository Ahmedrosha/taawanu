// حساب ملخص السنة لكل عضو من أوراد المجموعات (حساب بس، من غير Firestore، عشان يتختبر لوحده).

export interface RecapCycle {
  number: number;
  endsAt: Date;
  /** الدورة اتقفلت (مش الدورة الشغالة). */
  closed: boolean;
  khatmaAt: Date | null;
  assignments: {
    uid: string; done: boolean; closed: boolean; quarterCount: number; quartersRead: number;
    completedAt: Date | null; byManager: boolean;
  }[];
}

export interface RecapPortion {
  cycle: number; assignee: string | null; originalUid: string | null; quarterCount: number;
  completedAt: Date; byManager: boolean; late: boolean; origin: string;
}

export interface RecapGroup {
  utcOffsetMinutes: number;
  cycles: RecapCycle[];
  /** الأوراد الإضافية اللي خلصت بس. */
  portions: RecapPortion[];
}

export interface Recap {
  year: number;
  quarters: number;
  wards: number;
  onTime: number;
  extras: number;
  streak: number;
  khatmas: number;
  /** ١ = الاثنين … ٧ = الأحد (زي Dart)، أو null لو القراءات قليلة. */
  topWeekday: number | null;
  /** ١..١٢، أو null لو القراءة كلها في شهر واحد. */
  topMonth: number | null;
}

interface Acc {
  quarters: number; wards: number; onTime: number; extras: number; khatmas: number;
  weekdays: Map<number, number>; months: Map<number, number>;
  timeline: { at: number; ok: boolean }[];
}

/** أقل عدد أوراد معروف وقتها عشان نقول "أكتر يوم". */
const MIN_FOR_WEEKDAY = 3;

function top(m: Map<number, number>): number | null {
  let best: number | null = null;
  for (const [k, v] of [...m].sort((a, b) => a[0] - b[0])) if (best === null || v > m.get(best)!) best = k;
  return best;
}

export class RecapBuilder {
  private readonly acc = new Map<string, Acc>();

  constructor(private readonly year: number, private readonly now: Date) {}

  private of(uid: string): Acc {
    let a = this.acc.get(uid);
    if (!a) {
      a = { quarters: 0, wards: 0, onTime: 0, extras: 0, khatmas: 0, weekdays: new Map(), months: new Map(), timeline: [] };
      this.acc.set(uid, a);
    }
    return a;
  }

  addGroup(g: RecapGroup): void {
    // الوقت المحلي للمجموعة: عشان ليلة رأس السنة واليوم يتحسبوا صح.
    const local = (d: Date) => new Date(d.getTime() + g.utcOffsetMinutes * 60000);
    const inYear = (d: Date) => local(d).getUTCFullYear() === this.year;
    const bump = (m: Map<number, number>, k: number, by: number) => m.set(k, (m.get(k) ?? 0) + by);
    const count = (uid: string, at: Date, quarters: number) => {
      const a = this.of(uid);
      a.quarters += quarters;
      bump(a.months, local(at).getUTCMonth() + 1, quarters);
      return a;
    };
    // تسجيل المشرف بيتحسب قراءة، بس وقت القراءة نفسه مش معروف: مش في اليوم ولا في الميعاد.
    const day = (a: Acc, at: Date) => bump(a.weekdays, local(at).getUTCDay() || 7, 1);

    const readers = new Map<number, Set<string>>();
    const reader = (cycle: number, uid: string) => {
      if (!readers.has(cycle)) readers.set(cycle, new Set());
      readers.get(cycle)!.add(uid);
    };
    const ends = new Map(g.cycles.map((c) => [c.number, c.endsAt]));

    for (const c of g.cycles) {
      for (const x of c.assignments) {
        const onTime = x.done && !x.byManager && x.completedAt !== null && x.completedAt <= c.endsAt;
        if (x.quartersRead > 0) reader(c.number, x.uid);
        if (c.closed && inYear(c.endsAt)) this.of(x.uid).timeline.push({ at: c.endsAt.getTime(), ok: onTime });
        if (x.done && x.completedAt) {
          if (!inYear(x.completedAt)) continue;
          const a = count(x.uid, x.completedAt, x.quarterCount);
          a.wards++;
          if (onTime) a.onTime++;
          if (!x.byManager) day(a, x.completedAt);
        } else if (x.closed && x.quartersRead > 0) {
          // ورد اتقفل وجزء منه اتقرا: اللي اتقرا بيتحسب، والباقي ورد تاني لوحده.
          const at = c.endsAt < this.now ? c.endsAt : this.now;
          if (inYear(at)) count(x.uid, at, x.quartersRead);
        }
      }
    }

    for (const p of g.portions) {
      if (!p.assignee) continue;
      reader(p.cycle, p.assignee);
      if (!inYear(p.completedAt)) continue;
      const a = count(p.assignee, p.completedAt, p.quarterCount);
      if (!p.byManager) day(a, p.completedAt);
      if (p.originalUid === p.assignee) {
        // ورده هو: مقعد ثابت إضافي، أو ورد اتأخر وكمّله.
        a.wards++;
        const end = ends.get(p.cycle);
        if (p.origin === 'seat' && !p.late && !p.byManager && end && p.completedAt <= end) a.onTime++;
      } else {
        a.extras++;
      }
    }

    for (const c of g.cycles) {
      if (!c.khatmaAt || !inYear(c.khatmaAt)) continue;
      for (const uid of readers.get(c.number) ?? []) this.of(uid).khatmas++;
    }
  }

  /** ملخص كل عضو قرا حاجة في السنة (اللي ما قراش مالوش ملخص). */
  build(): Map<string, Recap> {
    const out = new Map<string, Recap>();
    for (const [uid, a] of this.acc) {
      if (a.quarters <= 0) continue;
      let run = 0, streak = 0;
      for (const t of a.timeline.sort((x, y) => x.at - y.at)) {
        run = t.ok ? run + 1 : 0;
        streak = Math.max(streak, run);
      }
      const timed = [...a.weekdays.values()].reduce((s, n) => s + n, 0);
      out.set(uid, {
        year: this.year, quarters: a.quarters, wards: a.wards, onTime: a.onTime, extras: a.extras, streak, khatmas: a.khatmas,
        topWeekday: timed >= MIN_FOR_WEEKDAY ? top(a.weekdays) : null,
        topMonth: a.months.size >= 2 ? top(a.months) : null,
      });
    }
    return out;
  }
}
