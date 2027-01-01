import assert from 'node:assert/strict';
import { describe, test } from 'node:test';

import { RecapBuilder, RecapCycle, RecapPortion } from './recapCalc';

const d = (s: string) => new Date(s);
const now = d('2027-01-02T01:00:00Z');
type A = RecapCycle['assignments'][number];
const done = (uid: string, at: string, o: Partial<A> = {}): A => ({
  uid, done: true, closed: false, quarterCount: 8, quartersRead: 8, completedAt: d(at), byManager: false, ...o,
});
const missed = (uid: string, read = 0): A => ({
  uid, done: false, closed: true, quarterCount: 8, quartersRead: read, completedAt: null, byManager: false,
});
const cycle = (number: number, endsAt: string, assignments: A[], o: Partial<RecapCycle> = {}): RecapCycle => ({
  number, endsAt: d(endsAt), closed: true, khatmaAt: null, assignments, ...o,
});
const portion = (o: Partial<RecapPortion>): RecapPortion => ({
  cycle: 1, assignee: 'a', originalUid: null, quarterCount: 8, completedAt: d('2026-12-10T10:00:00Z'),
  byManager: false, late: false, origin: 'empty', ...o,
});
function run(cycles: RecapCycle[], portions: RecapPortion[] = [], offset = 120) {
  const b = new RecapBuilder(2026, now);
  b.addGroup({ utcOffsetMinutes: offset, cycles, portions });
  return b.build();
}

describe('ملخص السنة', () => {
  test('الأوراد والميعاد والالتزام وأكتر يوم وشهر', () => {
    const r = run([
      cycle(1, '2026-11-13T00:00:00Z', [done('a', '2026-11-06T10:00:00Z')]),
      cycle(2, '2026-12-11T00:00:00Z', [done('a', '2026-12-04T10:00:00Z')]),
      cycle(3, '2026-12-18T00:00:00Z', [done('a', '2026-12-14T10:00:00Z')]),
    ]).get('a')!;
    assert.deepEqual(r, {
      year: 2026, quarters: 24, wards: 3, onTime: 3, extras: 0, streak: 3, khatmas: 0, topWeekday: 5, topMonth: 12,
    });
  });
  test('تسجيل المشرف بيتحسب قراءة، مش في الميعاد ولا في الالتزام ولا في اليوم', () => {
    const r = run([cycle(1, '2026-12-11T00:00:00Z', [done('a', '2026-12-04T10:00:00Z', { byManager: true })])]).get('a')!;
    assert.equal(r.quarters, 8);
    assert.equal(r.wards, 1);
    assert.equal(r.onTime, 0);
    assert.equal(r.streak, 0);
    assert.equal(r.topWeekday, null);
  });
  test('اللي ما قراش مالوش ملخص', () => {
    assert.equal(run([cycle(1, '2026-12-11T00:00:00Z', [missed('a')])]).has('a'), false);
  });
  test('ورد ناقص: اللي اتقرا بيتحسب مرة واحدة مع الباقي اللي اترحّل، والالتزام بيتقطع', () => {
    const r = run(
      [cycle(1, '2026-12-04T00:00:00Z', [done('a', '2026-12-01T10:00:00Z')]), cycle(2, '2026-12-11T00:00:00Z', [missed('a', 3)]),
        cycle(3, '2026-12-18T00:00:00Z', [done('a', '2026-12-14T10:00:00Z')])],
      [portion({ cycle: 2, originalUid: 'a', quarterCount: 5, origin: 'carry', completedAt: d('2026-12-13T10:00:00Z') })],
    ).get('a')!;
    assert.equal(r.quarters, 24);
    assert.equal(r.wards, 3);
    assert.equal(r.onTime, 2);
    assert.equal(r.extras, 0);
    assert.equal(r.streak, 1);
  });
  test('مقعد ثابت إضافي غير التطوع', () => {
    const r = run([cycle(1, '2026-12-11T00:00:00Z', [])], [
      portion({ origin: 'seat', originalUid: 'a' }), portion({ origin: 'seat', originalUid: 'b' }), portion({}),
    ]).get('a')!;
    assert.equal(r.wards, 1);
    assert.equal(r.onTime, 1);
    assert.equal(r.extras, 2);
  });
  test('حدود السنة بتوقيت المجموعة', () => {
    // ١١ بالليل بتوقيت UTC يوم ٣١ ديسمبر = ١ الصبح يوم ١ يناير في القاهرة.
    const c = [cycle(1, '2027-01-08T00:00:00Z', [done('a', '2026-12-31T23:00:00Z')], { closed: false })];
    assert.equal(run(c).has('a'), false);
    assert.equal(run(c, [], 0).get('a')!.quarters, 8);
  });
  test('الختمة الجماعية للي قرا فيها بس', () => {
    const r = run([cycle(1, '2026-12-11T00:00:00Z', [done('a', '2026-12-04T10:00:00Z'), missed('b')], { khatmaAt: d('2026-12-10T10:00:00Z') }),
      cycle(2, '2026-12-18T00:00:00Z', [done('b', '2026-12-14T10:00:00Z')])]);
    assert.equal(r.get('a')!.khatmas, 1);
    assert.equal(r.get('b')!.khatmas, 0);
  });
});
