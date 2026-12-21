// Tests for the Phase 25 part of ../firestore.rules: locking a pay period
// and wage payments. Run with the other two files by npm test; its own
// project ID keeps its data apart, so they run at the same time.
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  collection,
  deleteDoc,
  deleteField,
  doc,
  getDoc,
  getDocs,
  serverTimestamp,
  setDoc,
  updateDoc,
  writeBatch,
} from 'firebase/firestore';

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-daily-attendance-periods',
    firestore: { rules: readFileSync('../firestore.rules', 'utf8') },
  });
});
after(() => env.cleanup());

const P = {
  boss: '+919000000001',
  boss2: '+919000000002', // another firm
  partner: '+919000000003', // Same as director
  ravi: '+919000000011', // supervisor, team t1
  acct: '+919000000101', // records wages and advances
  hr: '+919000000102', // corrects attendance, records advances, not wages
  gone: '+919000000103', // director access, deactivated
};

const as = (phone) =>
  env.authenticatedContext(`uid-${phone}`, { phone_number: phone }).firestore();
const c1 = (db, ...path) => doc(db, 'companies', 'c1', ...path);
const by = (phone) => ({ byPhone: phone, byName: 'Someone', at: serverTimestamp() });
const old = (phone) => ({ byPhone: phone, byName: 'Someone', at: new Date(0) });

/** Today in India, and the period it is in (never over yet). */
const today = new Date(Date.now() + 330 * 60000).toISOString().slice(0, 10);
const current = `${today.slice(0, 7)}-${Number(today.slice(8)) <= 15 ? 1 : 2}`;

// Locked: 2026-11-1. Closed but not saved: 2026-10-2. Unlocked again:
// 2026-10-1. Never locked: 2026-11-2.
const workers = {
  E1: { name: 'Asha', rate: 550, dihadi: 10, earned: 5500, advance: 500, balance: 5000 },
  E2: { name: 'Bala', dihadi: 2, advance: 0 },
};

const closing = (phone, id = 'h9', extra = {}) => ({
  locked: true,
  saving: true,
  history: { [id]: { kind: 'locked', ...by(phone), ...extra } },
  lastEventId: id,
});
const unlocking = (phone, id = 'h9', extra = {}) => ({
  locked: false,
  saving: false,
  [`history.${id}`]: { kind: 'unlocked', reason: 'Wrong day', ...by(phone), ...extra },
  lastEventId: id,
});

const sheet = (phone, date) => ({
  teamId: 't1',
  date,
  entries: { E1: { status: 'present' } },
  markedBy: phone,
  updatedAt: serverTimestamp(),
});
const saveSheet = (phone, date) =>
  setDoc(c1(as(phone), 'attendance', `t1_${date}`), sheet(phone, date));

const advance = (phone, date) => ({
  empId: 'E1', empName: 'Asha', date, amount: 100, ...by(phone),
});
const addAdvance = (phone, date) =>
  setDoc(doc(collection(as(phone), 'companies', 'c1', 'advances')), advance(phone, date));

const payment = (phone, extra = {}) => ({
  period: '2026-11-1',
  empId: 'E1',
  empName: 'Asha',
  date: '2026-11-18',
  amount: 5000,
  method: 'cash',
  ...by(phone),
  ...extra,
});
const pay = (phone, extra) =>
  setDoc(
    doc(collection(as(phone), 'companies', 'c1', 'wagePayments')),
    payment(phone, extra),
  );

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    const batch = writeBatch(db);
    const settings = {
      officeStart: '09:30', officeEnd: '18:30', lateAfter: '09:45',
      halfDayBelowHours: 4, supervisorEditDays: 31,
    };
    batch.set(doc(db, 'companies', 'c1'), { name: 'c1', createdBy: P.boss, settings });
    batch.set(doc(db, 'companies', 'c2'), { name: 'c2', createdBy: P.boss2, settings });
    const person = (phone, companyId, role, extra = {}) =>
      batch.set(doc(db, 'users', phone), {
        companyId, role, name: 'Someone', phone, teamIds: [], active: true, ...extra,
      });
    person(P.boss, 'c1', 'director');
    person(P.partner, 'c1', 'director', { designationId: 'partner', perms: [] });
    person(P.gone, 'c1', 'director', { active: false });
    person(P.boss2, 'c2', 'director');
    person(P.ravi, 'c1', 'supervisor', { teamIds: ['t1'] });
    person(P.acct, 'c1', 'accountant', { perms: ['wages.record', 'advances.add'] });
    person(P.hr, 'c1', 'accountant', { perms: ['attendance.edit', 'advances.add'] });
    batch.set(c1(db, 'teams', 't1'), { name: 'Sector 122' });
    batch.set(c1(db, 'employees', 'E1'), { empId: 'E1', name: 'Asha', active: true });
    batch.set(c1(db, 'payPeriods', '2026-11-1'), {
      locked: true, saving: false, workers,
      history: { h1: { kind: 'locked', ...old(P.boss) } }, lastEventId: 'h1',
    });
    batch.set(c1(db, 'payPeriods', '2026-10-2'), {
      locked: true, saving: true,
      history: { h1: { kind: 'locked', ...old(P.boss) } }, lastEventId: 'h1',
    });
    batch.set(c1(db, 'payPeriods', '2026-10-1'), {
      locked: false, saving: false, workers,
      history: {
        h1: { kind: 'locked', ...old(P.boss) },
        h2: { kind: 'unlocked', reason: 'Wrong day', ...old(P.boss) },
      },
      lastEventId: 'h2',
    });
    for (const date of ['2026-11-07', '2026-11-20']) {
      batch.set(c1(db, 'attendance', `t1_${date}`), { teamId: 't1', date, entries: {} });
      batch.set(c1(db, 'advances', date), { ...advance(P.boss, date), ...old(P.boss) });
    }
    batch.set(c1(db, 'wagePayments', 'w1'), { ...payment(P.acct), ...old(P.acct) });
    await batch.commit();
  });
});

describe('what a locked pay period stops (Phase 25)', () => {
  test('nobody changes its attendance, director access included', async () => {
    for (const phone of [P.boss, P.partner, P.hr]) {
      await assertFails(saveSheet(phone, '2026-11-07')); // a saved sheet
      await assertFails(saveSheet(phone, '2026-11-01')); // a new one
      await assertFails(saveSheet(phone, '2026-11-15'));
      await assertSucceeds(saveSheet(phone, '2026-11-16'));
      await assertSucceeds(saveSheet(phone, '2026-11-20'));
    }
  });

  test('closed for locking stops it already; unlocked allows it again', async () => {
    await assertFails(saveSheet(P.boss, '2026-10-31'));
    await assertSucceeds(saveSheet(P.boss, '2026-10-15'));
  });

  test('a supervisor inside their edit window is stopped too', async () => {
    await assertSucceeds(saveSheet(P.ravi, today));
    await env.withSecurityRulesDisabled((ctx) =>
      setDoc(c1(ctx.firestore(), 'payPeriods', current), { locked: true, saving: false }),
    );
    await assertFails(saveSheet(P.ravi, today));
  });

  test('nobody adds or deletes its advances; a note is still allowed', async () => {
    for (const phone of [P.boss, P.acct]) {
      await assertFails(addAdvance(phone, '2026-11-07'));
      await assertSucceeds(addAdvance(phone, '2026-11-16'));
    }
    await assertFails(deleteDoc(c1(as(P.boss), 'advances', '2026-11-07')));
    await assertSucceeds(deleteDoc(c1(as(P.boss), 'advances', '2026-11-20')));
    await assertSucceeds(
      updateDoc(c1(as(P.acct), 'advances', '2026-11-07'), {
        'notes.n1': { text: 'Checked', ...by(P.acct) },
        lastNoteId: 'n1',
      }),
    );
  });
});

describe('locking and unlocking (Phase 25)', () => {
  const ref = (phone, id) => c1(as(phone), 'payPeriods', id);

  test('only director access locks: closing it, then saving the figures', async () => {
    for (const phone of [P.acct, P.hr, P.ravi, P.gone, P.boss2]) {
      await assertFails(setDoc(ref(phone, '2026-11-2'), closing(phone)));
    }
    await assertSucceeds(setDoc(ref(P.partner, '2026-11-2'), closing(P.partner)));
    await assertFails(updateDoc(ref(P.acct, '2026-11-2'), { workers, saving: false }));
    // Another person with director access can finish it.
    await assertSucceeds(updateDoc(ref(P.boss, '2026-11-2'), { workers, saving: false }));
    // Once saved, the figures don't change.
    await assertFails(updateDoc(ref(P.boss, '2026-11-2'), { workers: {} }));
    await assertFails(updateDoc(ref(P.boss, '2026-11-2'), { workers: {}, saving: false }));
  });

  test('not before it is over, and only a real period', async () => {
    await assertFails(setDoc(ref(P.boss, current), closing(P.boss)));
    for (const id of ['2099-01-1', '2026-11-3', '2026-13-1', '2026-11', 'x']) {
      await assertFails(setDoc(ref(P.boss, id), closing(P.boss)));
    }
    await assertSucceeds(setDoc(ref(P.boss, '2025-12-2'), closing(P.boss)));
  });

  test('a lock is stamped, and starts closed with nothing saved', async () => {
    const lock = (data) => setDoc(ref(P.boss, '2026-11-2'), data);
    await assertFails(lock(closing(P.partner)));
    await assertFails(lock(closing(P.boss, 'h9', { at: new Date(0) })));
    await assertFails(lock(closing(P.boss, 'h9', { kind: 'unlocked' })));
    await assertFails(lock({ ...closing(P.boss), saving: false }));
    await assertFails(lock({ ...closing(P.boss), workers }));
    await assertFails(lock({ ...closing(P.boss), extra: 1 }));
    await assertFails(lock({ locked: true, saving: true }));
  });

  test('only director access unlocks, with a reason', async () => {
    const id = '2026-11-1';
    for (const phone of [P.acct, P.hr, P.ravi, P.boss2]) {
      await assertFails(updateDoc(ref(phone, id), unlocking(phone)));
    }
    await assertFails(updateDoc(ref(P.boss, id), unlocking(P.boss, 'h9', { reason: ' ' })));
    const { [`history.h9`]: event, ...rest } = unlocking(P.boss);
    const { reason: _, ...without } = event;
    await assertFails(updateDoc(ref(P.boss, id), { ...rest, 'history.h9': without }));
    // The saved rates can't go with it.
    await assertFails(updateDoc(ref(P.boss, id), { ...unlocking(P.boss), workers: {} }));
    await assertSucceeds(updateDoc(ref(P.boss, id), unlocking(P.boss)));
    await assertSucceeds(saveSheet(P.boss, '2026-11-07'));
    // And locked again, keeping the history.
    const { history, ...lock } = closing(P.boss, 'h10');
    await assertSucceeds(updateDoc(ref(P.boss, id), { ...lock, 'history.h10': history.h10 }));
    await assertFails(saveSheet(P.boss, '2026-11-07'));
  });

  test('the history is never changed, and the record never deleted', async () => {
    const id = '2026-10-1';
    const { history, ...lock } = closing(P.boss);
    // Relocking that drops, or rewrites, the earlier events.
    await assertFails(updateDoc(ref(P.boss, id), { ...lock, history }));
    await assertFails(
      updateDoc(ref(P.boss, id), {
        ...lock,
        'history.h9': history.h9,
        'history.h2': deleteField(),
      }),
    );
    await assertFails(
      updateDoc(ref(P.boss, id), {
        ...lock,
        'history.h9': history.h9,
        'history.h2.reason': 'Another',
      }),
    );
    await assertFails(updateDoc(ref(P.boss, id), { 'history.h2.reason': 'Another' }));
    await assertFails(deleteDoc(ref(P.boss, id)));
  });

  test("a rate for the period changes only while it's unlocked, one worker at a time", async () => {
    const rate = (phone, id, change) => updateDoc(ref(phone, id), change);
    const e1 = { 'workers.E1.rate': 600, lastRateId: 'E1' };
    await assertSucceeds(rate(P.boss, '2026-10-1', e1));
    // Someone saved without a rate, and someone not saved at all.
    await assertSucceeds(rate(P.boss, '2026-10-1', { 'workers.E2.rate': 500, lastRateId: 'E2' }));
    await assertSucceeds(
      rate(P.boss, '2026-10-1', { 'workers.E3': { name: 'Dev', rate: 500 }, lastRateId: 'E3' }),
    );
    await assertFails(rate(P.acct, '2026-10-1', e1));
    await assertFails(rate(P.boss, '2026-11-1', e1));
    await assertFails(rate(P.boss, '2026-10-2', e1));
    for (const change of [
      { 'workers.E1.rate': 0, lastRateId: 'E1' },
      { 'workers.E1.rate': 200000, lastRateId: 'E1' },
      { 'workers.E1.rate': '700', lastRateId: 'E1' },
      { 'workers.E1.rate': 700, lastRateId: 'E2' },
      { 'workers.E1.rate': 700, 'workers.E2.rate': 700, lastRateId: 'E1' },
      { 'workers.E1.earned': 9000, 'workers.E1.rate': 700, lastRateId: 'E1' },
      { 'workers.E1': deleteField(), lastRateId: 'E1' },
    ]) {
      await assertFails(rate(P.boss, '2026-10-1', change));
    }
  });

  test('everyone in the company reads it; other firms do not', async () => {
    for (const phone of [P.boss, P.acct, P.hr, P.ravi]) {
      await assertSucceeds(getDoc(ref(phone, '2026-11-1')));
      await assertSucceeds(getDocs(collection(as(phone), 'companies', 'c1', 'payPeriods')));
    }
    await assertFails(getDoc(ref(P.boss2, '2026-11-1')));
  });
});

describe('wage payments (Phase 25)', () => {
  test('the right is needed to record one', async () => {
    for (const phone of [P.acct, P.boss, P.partner]) await assertSucceeds(pay(phone));
    for (const phone of [P.hr, P.ravi, P.gone, P.boss2]) await assertFails(pay(phone));
  });

  test('locked or not, but only once the period is over', async () => {
    await assertSucceeds(pay(P.acct, { period: '2026-11-2', date: '2026-12-01' }));
    await assertFails(pay(P.acct, { period: current, date: today }));
    // Paid within the period is an advance.
    await assertFails(pay(P.acct, { date: '2026-11-15' }));
    await assertSucceeds(pay(P.acct, { date: '2026-11-16' }));
    await assertFails(pay(P.acct, { period: '2026-11-2', date: '2026-11-30' }));
  });

  test('a payment must be valid', async () => {
    await assertSucceeds(pay(P.acct, { method: 'upi', note: 'UPI 1234' }));
    for (const extra of [
      { amount: 0 }, { amount: -5 }, { amount: '5' }, { amount: 10000001 },
      { method: 'bank' }, { empId: 'e 1' }, { empName: '' }, { note: ' ' },
      { date: '2099-01-01' }, { period: '2026-11' }, { period: '2026-11-3' },
      { byPhone: P.boss }, { at: new Date(0) }, { extra: 1 },
    ]) {
      await assertFails(pay(P.acct, extra));
    }
  });

  test('300 workers are paid in one write', async () => {
    const db = as(P.acct);
    const batch = writeBatch(db);
    for (let i = 0; i < 300; i++) {
      batch.set(
        doc(collection(db, 'companies', 'c1', 'wagePayments')),
        payment(P.acct, { empId: `E${i}` }),
      );
    }
    await assertSucceeds(batch.commit());
  });

  test('never changed; notes are added; only director access deletes', async () => {
    const ref = (phone) => c1(as(phone), 'wagePayments', 'w1');
    const note = (phone) => ({
      'notes.n1': { text: 'Paid by UPI', ...by(phone) }, lastNoteId: 'n1',
    });
    await assertFails(updateDoc(ref(P.boss), { amount: 1 }));
    await assertFails(updateDoc(ref(P.ravi), note(P.ravi)));
    await assertFails(updateDoc(ref(P.hr), note(P.hr)));
    await assertSucceeds(updateDoc(ref(P.acct), note(P.acct)));
    await assertFails(deleteDoc(ref(P.acct)));
    await assertFails(deleteDoc(ref(P.boss2)));
    await assertSucceeds(deleteDoc(ref(P.partner)));
  });

  test('everyone in the company reads them; other firms do not', async () => {
    for (const phone of [P.boss, P.acct, P.ravi]) {
      await assertSucceeds(getDoc(c1(as(phone), 'wagePayments', 'w1')));
    }
    await assertFails(getDoc(c1(as(P.boss2), 'wagePayments', 'w1')));
  });
});

test('deleting the company takes locked periods and their data too (Phase 25)', async () => {
  const db = as(P.boss);
  await assertSucceeds(updateDoc(doc(db, 'companies', 'c1'), { closing: true }));
  for (const [name, id] of [
    ['attendance', 't1_2026-11-07'], ['advances', '2026-11-07'],
    ['payPeriods', '2026-11-1'], ['wagePayments', 'w1'],
  ]) {
    await assertFails(deleteDoc(c1(as(P.acct), name, id)));
    await assertSucceeds(deleteDoc(c1(db, name, id)));
  }
});
