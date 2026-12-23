// Tests for the Phase 24 part of ../firestore.rules: team expenses, bills,
// categories, rentals and supervisors' money. Run with rules.test.js by
// npm test; its own project ID keeps the two files' data apart, so they run
// at the same time.
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  Bytes,
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  query,
  serverTimestamp,
  setDoc,
  updateDoc,
  where,
  writeBatch,
} from 'firebase/firestore';

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-daily-attendance-expenses',
    firestore: { rules: readFileSync('../firestore.rules', 'utf8') },
  });
});
after(() => env.cleanup());

const P = {
  boss: '+919000000001',
  boss2: '+919000000002',
  ravi: '+919000000011', // teams t1 and t2
  kiran: '+919000000012', // team t3
  off: '+919000000013', // team t1, deactivated
  acct: '+919000000101', // the Accountant set
  viewer: '+919000000102', // expenses.see only
  hr: '+919000000103', // Custom access without expenses
  left: '+919000000104', // deleted from the firm
};

const as = (phone) =>
  env.authenticatedContext(`uid-${phone}`, { phone_number: phone }).firestore();

const c1 = (name, id) => (db) => doc(db, 'companies', 'c1', name, id);
const at = (db, name) => collection(db, 'companies', 'c1', name);

const day = (offset = 0) =>
  new Date(Date.now() + offset * 86400000).toISOString().slice(0, 10);

const by = (phone) => ({ byPhone: phone, byName: 'Someone', at: serverTimestamp() });

const expense = (phone, extra = {}) => ({
  teamId: 't1',
  teamName: 'Sector 122',
  date: day(),
  item: 'Cement',
  categoryId: 'mat',
  categoryName: 'Material',
  amount: 3200,
  ...by(phone),
  ...extra,
});

const pending = (phone, extra = {}) => ({
  teamId: 't1',
  teamName: 'Sector 122',
  date: day(),
  item: 'Sand',
  categoryId: 'mat',
  categoryName: 'Material',
  amount: 9000,
  ...by(phone),
  ...extra,
});

const paidBy = (phone) => ({ paidByPhone: phone, paidByName: 'Payer' });

const rental = (phone, extra = {}) => ({
  teamId: 't1',
  teamName: 'Sector 122',
  item: 'Mixer',
  quantity: 1,
  rent: 8000,
  per: 'month',
  dueDay: 1,
  part: 'days',
  start: day(-20),
  categoryId: 'mat',
  categoryName: 'Material',
  ...by(phone),
  ...extra,
});

const money = (phone, extra = {}) => ({
  supervisorPhone: P.ravi,
  supervisorName: 'Ravi',
  kind: 'given',
  date: day(),
  amount: 5000,
  ...by(phone),
  ...extra,
});

const add = (phone, name, data) =>
  setDoc(doc(at(as(phone), name)), data);

const without = (data, key) => {
  const copy = { ...data };
  delete copy[key];
  return copy;
};

const photo = (size = 100) => Bytes.fromUint8Array(new Uint8Array(size));

const bill = (phone, size) => ({
  photo: photo(size),
  byPhone: phone,
  at: serverTimestamp(),
});

const note = (phone, id = 'n1', text = 'should be 3,000') => ({
  [`notes.${id}`]: { text, ...by(phone) },
  lastNoteId: id,
});

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    const batch = writeBatch(db);
    const company = (id, phone) =>
      batch.set(doc(db, 'companies', id), { name: id, createdBy: phone });
    company('c1', P.boss);
    company('c2', P.boss2);
    const person = (phone, companyId, role, extra = {}) =>
      batch.set(doc(db, 'users', phone), {
        companyId,
        role,
        name: 'Someone',
        phone,
        teamIds: [],
        active: true,
        ...extra,
      });
    person(P.boss, 'c1', 'director');
    person(P.boss2, 'c2', 'director');
    person(P.ravi, 'c1', 'supervisor', { teamIds: ['t1', 't2'] });
    person(P.kiran, 'c1', 'supervisor', { teamIds: ['t3'] });
    person(P.off, 'c1', 'supervisor', { teamIds: ['t1'], active: false });
    person(P.acct, 'c1', 'accountant', {
      perms: ['expenses.see', 'expenses.add', 'expenses.rentals', 'expenses.money'],
    });
    person(P.viewer, 'c1', 'accountant', { perms: ['expenses.see'] });
    person(P.hr, 'c1', 'accountant', { perms: ['employees.see', 'machinery.add'] });
    batch.set(c1('deletedPeople', P.left)(db), { name: 'Left', phone: P.left });
    for (const t of ['t1', 't2', 't3']) {
      batch.set(c1('teams', t)(db), { name: t });
    }
    const old = (phone) => ({ byPhone: phone, byName: 'Someone', at: new Date(0) });
    batch.set(c1('expenseCategories', 'mat')(db), { name: 'Material', ...old(P.boss) });
    batch.set(c1('expenseCategories', 'hid')(db), {
      name: 'Old', hidden: true, ...old(P.boss),
    });
    batch.set(c1('expenseCategories', 'del')(db), {
      name: 'Gone', deleted: true, ...old(P.boss),
    });
    batch.set(c1('expenses', 'e1')(db), {
      ...expense(P.ravi, paidBy(P.ravi)), ...old(P.ravi),
    });
    batch.set(c1('expenses', 'e3')(db), {
      ...expense(P.kiran, { teamId: 't3', bill: true }), ...old(P.kiran),
    });
    batch.set(c1('expenseBills', 'e3')(db), {
      photo: photo(), byPhone: P.kiran, at: new Date(0),
    });
    // Ravi paid this for a team that isn't theirs any more.
    batch.set(c1('expenses', 'e4')(db), {
      ...expense(P.ravi, { teamId: 't3', ...paidBy(P.ravi) }), ...old(P.ravi),
    });
    batch.set(c1('rentals', 'r1')(db), { ...rental(P.ravi), ...old(P.ravi) });
    batch.set(c1('rentals', 'rday')(db), {
      ...without(without(rental(P.ravi, { per: 'day' }), 'dueDay'), 'part'),
      ...old(P.ravi),
    });
    batch.set(c1('rentals', 'rhid')(db), {
      ...rental(P.ravi, { categoryId: 'hid' }), ...old(P.ravi),
    });
    batch.set(c1('rentals', 'r3')(db), {
      ...rental(P.kiran, { teamId: 't3' }), ...old(P.kiran),
    });
    batch.set(c1('supervisorMoney', 'm1')(db), { ...money(P.boss), ...old(P.boss) });
    batch.set(c1('supervisorMoney', 'm2')(db), {
      ...money(P.boss, { supervisorPhone: P.kiran }), ...old(P.boss),
    });
    // Goods got, to pay later: p1 with a note, p3 of Kiran's team, phid
    // under a category hidden since.
    batch.set(c1('pendingExpenses', 'p1')(db), {
      ...pending(P.ravi, { date: day(-3) }), ...old(P.ravi),
      notes: { n0: { text: 'pay Friday', ...old(P.ravi) } }, lastNoteId: 'n0',
    });
    batch.set(c1('pendingExpenses', 'p3')(db), {
      ...pending(P.kiran, { teamId: 't3' }), ...old(P.kiran),
    });
    batch.set(c1('pendingExpenses', 'phid')(db), {
      ...pending(P.ravi, { categoryId: 'hid' }), ...old(P.ravi),
    });
    await batch.commit();
  });
});

describe('team expenses (Phase 24)', () => {
  test('supervisors add for their own teams; expenses.add and director access for any', async () => {
    await assertSucceeds(add(P.ravi, 'expenses', expense(P.ravi)));
    await assertFails(add(P.ravi, 'expenses', expense(P.ravi, { teamId: 't3' })));
    for (const phone of [P.acct, P.boss]) {
      await assertSucceeds(add(phone, 'expenses', expense(phone, { teamId: 't3' })));
    }
    for (const phone of [P.viewer, P.hr, P.off, P.boss2]) {
      await assertFails(add(phone, 'expenses', expense(phone)));
    }
  });

  test('every optional field is accepted', async () => {
    await assertSucceeds(
      add(P.ravi, 'expenses', expense(P.ravi, {
        quantity: 2.5, unit: 'bags', supplier: 'Sharma', billNo: 'A-12',
        method: 'upi', note: 'urgent', ...paidBy(P.ravi),
      })),
    );
  });

  test('every payment method is accepted', async () => {
    for (const method of ['cash', 'upi', 'bank', 'card', 'cheque']) {
      await assertSucceeds(add(P.ravi, 'expenses', expense(P.ravi, { method })));
    }
  });

  test('an expense must be valid', async () => {
    const bad = [
      { amount: 0 }, { amount: -5 }, { amount: 10000001 }, { amount: '5' },
      { date: day(3) }, { date: '2026-13-01' }, { item: '' }, { teamId: 'nope' },
      { categoryId: 'nope' }, { categoryId: 'hid' }, { categoryId: 'del' },
      { method: 'gift' }, { quantity: 0 }, { note: ' ' }, { extra: 1 },
      { byPhone: P.boss }, { at: new Date(0) }, { rentalPeriod: day() },
    ];
    for (const extra of bad) {
      await assertFails(add(P.acct, 'expenses', expense(P.acct, extra)));
    }
    for (const key of ['date', 'item', 'categoryId', 'amount', 'byName']) {
      await assertFails(add(P.acct, 'expenses', without(expense(P.acct), key)));
    }
  });

  test("who paid: a supervisor can't put it on someone else's balance", async () => {
    await assertSucceeds(add(P.ravi, 'expenses', expense(P.ravi, paidBy(P.ravi))));
    await assertFails(add(P.ravi, 'expenses', expense(P.ravi, paidBy(P.kiran))));
    for (const phone of [P.kiran, P.left]) {
      await assertSucceeds(add(P.acct, 'expenses', expense(P.acct, paidBy(phone))));
    }
    // Not someone of another firm, or nobody.
    for (const phone of [P.boss2, '+919999999999']) {
      await assertFails(add(P.acct, 'expenses', expense(P.acct, paidBy(phone))));
    }
    await assertFails(
      add(P.acct, 'expenses', expense(P.acct, { paidByPhone: P.ravi })),
    );
  });

  test('who reads them', async () => {
    for (const phone of [P.boss, P.acct, P.viewer]) {
      await assertSucceeds(getDocs(at(as(phone), 'expenses')));
    }
    for (const phone of [P.hr, P.off, P.boss2, P.ravi]) {
      await assertFails(getDocs(at(as(phone), 'expenses')));
    }
    await assertSucceeds(getDoc(c1('expenses', 'e1')(as(P.ravi))));
    await assertFails(getDoc(c1('expenses', 'e3')(as(P.ravi))));
    // Paid by them, though the team isn't theirs any more.
    await assertSucceeds(getDoc(c1('expenses', 'e4')(as(P.ravi))));
    await assertSucceeds(getDoc(c1('expenses', 'gone')(as(P.ravi))));
  });

  test('the questions a supervisor’s app asks', async () => {
    const ask = (phone, ...conditions) =>
      getDocs(query(at(as(phone), 'expenses'), ...conditions));
    const dates = [where('date', '>=', day(-30)), where('date', '<=', day())];
    await assertSucceeds(ask(P.ravi, where('teamId', '==', 't1'), ...dates));
    await assertSucceeds(ask(P.ravi, where('teamId', 'in', ['t1', 't2']), ...dates));
    await assertFails(ask(P.ravi, where('teamId', '==', 't3'), ...dates));
    await assertFails(ask(P.ravi, where('teamId', 'in', ['t1', 't3']), ...dates));
    await assertSucceeds(
      ask(P.ravi, where('teamId', 'in', ['t1', 't2']), where('rentalId', '>', '')),
    );
    await assertSucceeds(ask(P.ravi, where('paidByPhone', '==', P.ravi)));
    await assertFails(ask(P.ravi, where('paidByPhone', '==', P.kiran)));
    await assertFails(ask(P.ravi, where('paidByPhone', '>', '')));
    await assertSucceeds(ask(P.acct, where('paidByPhone', '>', '')));
  });

  test('never changed; notes are only added', async () => {
    const ref = c1('expenses', 'e1');
    for (const phone of [P.ravi, P.acct, P.boss]) {
      await assertFails(updateDoc(ref(as(phone)), { amount: 1 }));
    }
    await assertSucceeds(updateDoc(ref(as(P.ravi)), note(P.ravi)));
    await assertSucceeds(updateDoc(ref(as(P.acct)), note(P.acct, 'n2')));
    await assertFails(updateDoc(ref(as(P.ravi)), note(P.ravi, 'n1', 'changed')));
    for (const phone of [P.kiran, P.viewer]) {
      await assertFails(updateDoc(ref(as(phone)), note(phone, 'n3')));
    }
  });

  test('only director access deletes', async () => {
    for (const phone of [P.ravi, P.acct, P.viewer, P.boss2]) {
      await assertFails(deleteDoc(c1('expenses', 'e1')(as(phone))));
      await assertFails(deleteDoc(c1('expenseBills', 'e3')(as(phone))));
    }
    const db = as(P.boss);
    await assertSucceeds(
      writeBatch(db)
        .delete(c1('expenseBills', 'e3')(db))
        .delete(c1('expenses', 'e3')(db))
        .commit(),
    );
  });
});

describe('bills', () => {
  const withBill = (phone, data, billData) => {
    const db = as(phone);
    const batch = writeBatch(db);
    batch.set(c1('expenses', 'new')(db), data);
    if (billData) batch.set(c1('expenseBills', 'new')(db), billData);
    return batch.commit();
  };

  test('saved with the expense, both or neither', async () => {
    await assertFails(withBill(P.ravi, expense(P.ravi, { bill: true })));
    await assertFails(withBill(P.ravi, expense(P.ravi), bill(P.ravi)));
    await assertFails(
      withBill(P.ravi, expense(P.ravi, { bill: true }), bill(P.ravi, 800 * 1024 + 1)),
    );
    await assertSucceeds(
      withBill(P.ravi, expense(P.ravi, { bill: true }), bill(P.ravi)),
    );
  });

  test('added later, never replaced', async () => {
    const later = (phone, id) => {
      const db = as(phone);
      return writeBatch(db)
        .update(c1('expenses', id)(db), { bill: true })
        .set(c1('expenseBills', id)(db), bill(phone))
        .commit();
    };
    await assertFails(updateDoc(c1('expenses', 'e1')(as(P.ravi)), { bill: true }));
    await assertFails(setDoc(c1('expenseBills', 'e1')(as(P.ravi)), bill(P.ravi)));
    await assertFails(later(P.kiran, 'e1'));
    await assertSucceeds(later(P.ravi, 'e1'));
    for (const phone of [P.ravi, P.boss]) {
      await assertFails(later(phone, 'e1'));
      await assertFails(setDoc(c1('expenseBills', 'e1')(as(phone)), bill(phone)));
    }
  });

  test('read by whoever reads the expense', async () => {
    for (const phone of [P.kiran, P.viewer, P.boss]) {
      await assertSucceeds(getDoc(c1('expenseBills', 'e3')(as(phone))));
    }
    for (const phone of [P.ravi, P.hr, P.boss2]) {
      await assertFails(getDoc(c1('expenseBills', 'e3')(as(phone))));
    }
  });
});

describe('categories', () => {
  const category = (phone, extra = {}) => ({ name: 'Food', ...by(phone), ...extra });

  test('created by everyone who can add expenses, read by the firm', async () => {
    for (const phone of [P.ravi, P.acct, P.boss]) {
      await assertSucceeds(add(phone, 'expenseCategories', category(phone)));
    }
    for (const phone of [P.viewer, P.hr, P.off, P.boss2]) {
      await assertFails(add(phone, 'expenseCategories', category(phone)));
    }
    await assertFails(add(P.ravi, 'expenseCategories', category(P.ravi, { name: ' ' })));
    await assertFails(
      add(P.ravi, 'expenseCategories', category(P.ravi, { deleted: true })),
    );
    await assertSucceeds(getDocs(at(as(P.ravi), 'expenseCategories')));
    await assertFails(getDocs(at(as(P.boss2), 'expenseCategories')));
  });

  test('renamed and hidden by the accountant; deleted by the director only', async () => {
    const mat = c1('expenseCategories', 'mat');
    await assertFails(updateDoc(mat(as(P.ravi)), { name: 'X' }));
    await assertFails(updateDoc(mat(as(P.ravi)), { hidden: true }));
    await assertSucceeds(updateDoc(mat(as(P.acct)), { name: 'Building material' }));
    await assertSucceeds(updateDoc(mat(as(P.acct)), { hidden: true }));
    await assertSucceeds(updateDoc(mat(as(P.acct)), { hidden: false }));
    await assertFails(updateDoc(mat(as(P.acct)), { deleted: true }));
    await assertFails(deleteDoc(mat(as(P.boss))));
    await assertSucceeds(updateDoc(mat(as(P.boss)), { deleted: true }));
    // For good.
    await assertFails(updateDoc(mat(as(P.boss)), { deleted: false }));
    await assertFails(updateDoc(mat(as(P.boss)), { name: 'Back' }));
  });
});

describe('rentals', () => {
  test('added for their own teams by supervisors, for any by the others', async () => {
    await assertSucceeds(add(P.ravi, 'rentals', rental(P.ravi)));
    await assertFails(add(P.ravi, 'rentals', rental(P.ravi, { teamId: 't3' })));
    await assertSucceeds(add(P.acct, 'rentals', rental(P.acct, { teamId: 't3' })));
    for (const phone of [P.viewer, P.hr, P.boss2]) {
      await assertFails(add(phone, 'rentals', rental(phone)));
    }
  });

  test('terms and details must be valid', async () => {
    const good = [
      { per: 'week', dueDay: 7, part: 'full' },
      { supplier: 'Gupta', supplierPhone: '9876543210', deposit: 2000, note: 'x' },
    ];
    for (const extra of good) {
      await assertSucceeds(add(P.acct, 'rentals', rental(P.acct, extra)));
    }
    await assertSucceeds(add(P.acct, 'rentals', without(rental(P.acct), 'dueDay')));
    const bad = [
      { per: 'year' }, { per: 'week', dueDay: 8 }, { dueDay: 32 }, { dueDay: 0 },
      { per: 'day' }, { part: 'half' }, { rent: 0 }, { quantity: 0 },
      { start: day(3) }, { categoryId: 'hid' }, { teamId: 'nope' },
      { end: day() }, { changes: {} }, { deposit: 0 },
    ];
    for (const extra of bad) {
      await assertFails(add(P.acct, 'rentals', rental(P.acct, extra)));
    }
    await assertFails(add(P.acct, 'rentals', without(rental(P.acct), 'part')));
  });

  test('read by team', async () => {
    const ask = (phone, ...c) => getDocs(query(at(as(phone), 'rentals'), ...c));
    await assertSucceeds(ask(P.viewer));
    await assertSucceeds(ask(P.ravi, where('teamId', 'in', ['t1', 't2'])));
    await assertFails(ask(P.ravi, where('teamId', '==', 't3')));
    await assertFails(ask(P.ravi));
    await assertFails(ask(P.hr));
  });

  test('a payment names a real rental of the same team', async () => {
    const pay = (phone, extra) => add(phone, 'expenses', expense(phone, extra));
    const forMonth = { rentalId: 'r1', rentalPeriod: day(-20) };
    await assertSucceeds(pay(P.ravi, forMonth));
    await assertSucceeds(pay(P.ravi, { rentalId: 'rday' }));
    // Its category was hidden since: rent can still be paid.
    await assertSucceeds(
      pay(P.ravi, { ...forMonth, rentalId: 'rhid', categoryId: 'hid' }),
    );
    const bad = [
      { rentalId: 'nope', rentalPeriod: day() },
      { rentalId: 'r3', rentalPeriod: day() },
      { rentalId: 'r1' },
      { rentalId: 'r1', rentalPeriod: day(-21) },
      { rentalId: 'r1', rentalPeriod: 'December' },
      { rentalId: 'rday', rentalPeriod: day() },
      { ...forMonth, rentalId: 'rhid' },
    ];
    for (const extra of bad) await assertFails(pay(P.ravi, extra));
  });

  const change = (phone, id = 'c1', extra = {}) => ({
    [`changes.${id}`]: { from: day(-5), rent: 9000, ...by(phone), ...extra },
    lastChangeId: id,
  });
  const end = (phone, on = day()) => ({
    end: on, endedByPhone: phone, endedByName: 'Someone', endedAt: serverTimestamp(),
  });

  test('supervisors add notes but never change the rent or end one', async () => {
    const r1 = c1('rentals', 'r1');
    await assertSucceeds(updateDoc(r1(as(P.ravi)), note(P.ravi)));
    await assertFails(updateDoc(r1(as(P.ravi)), change(P.ravi)));
    await assertFails(updateDoc(r1(as(P.ravi)), end(P.ravi)));
    await assertFails(updateDoc(r1(as(P.viewer)), end(P.viewer)));
  });

  test('a rent change is only added; an end is final', async () => {
    const r1 = c1('rentals', 'r1');
    await assertSucceeds(updateDoc(r1(as(P.acct)), change(P.acct)));
    await assertFails(updateDoc(r1(as(P.acct)), change(P.acct, 'c1', { rent: 1 })));
    await assertFails(
      updateDoc(r1(as(P.acct)), change(P.acct, 'c2', { from: day(-21) })),
    );
    await assertFails(updateDoc(r1(as(P.acct)), { rent: 1 }));
    await assertFails(updateDoc(r1(as(P.acct)), end(P.acct, day(-21))));
    await assertFails(updateDoc(r1(as(P.acct)), end(P.acct, day(3))));
    await assertSucceeds(updateDoc(r1(as(P.acct)), end(P.acct)));
    await assertFails(updateDoc(r1(as(P.boss)), end(P.boss, day(-1))));
    await assertFails(updateDoc(r1(as(P.acct)), change(P.acct, 'c3')));
  });

  test('only director access deletes one', async () => {
    for (const phone of [P.ravi, P.acct]) {
      await assertFails(deleteDoc(c1('rentals', 'r1')(as(phone))));
    }
    await assertSucceeds(deleteDoc(c1('rentals', 'r1')(as(P.boss))));
  });
});

describe("supervisors' money", () => {
  test('recorded by expenses.money and director access, not supervisors', async () => {
    for (const phone of [P.acct, P.boss]) {
      await assertSucceeds(add(phone, 'supervisorMoney', money(phone)));
      await assertSucceeds(
        add(phone, 'supervisorMoney', money(phone, { kind: 'returned', note: 'x' })),
      );
    }
    for (const phone of [P.ravi, P.kiran, P.viewer, P.hr, P.boss2]) {
      await assertFails(add(phone, 'supervisorMoney', money(phone)));
    }
    // To someone deleted from the firm: their balance may need settling.
    await assertSucceeds(
      add(P.acct, 'supervisorMoney', money(P.acct, { supervisorPhone: P.left })),
    );
  });

  test('an entry must be valid', async () => {
    const bad = [
      { amount: 0 }, { amount: -5 }, { kind: 'gift' }, { date: day(3) },
      { supervisorPhone: P.boss2 }, { supervisorPhone: P.acct }, { extra: 1 },
      { kind: 'opening' },
    ];
    for (const extra of bad) {
      await assertFails(add(P.acct, 'supervisorMoney', money(P.acct, extra)));
    }
  });

  test('one opening balance each, either way', async () => {
    const opening = (phone, amount) =>
      setDoc(
        c1('supervisorMoney', `opening_${phone}`)(as(P.acct)),
        money(P.acct, { supervisorPhone: phone, kind: 'opening', amount }),
      );
    await assertSucceeds(opening(P.ravi, 1500));
    await assertFails(opening(P.ravi, 1600));
    await assertSucceeds(opening(P.kiran, -800));
    await assertFails(opening(P.left, 0));
    await assertFails(
      setDoc(
        c1('supervisorMoney', `opening_${P.left}`)(as(P.acct)),
        money(P.acct, { supervisorPhone: P.left }),
      ),
    );
  });

  test('a supervisor reads only their own', async () => {
    const ask = (phone, ...c) =>
      getDocs(query(at(as(phone), 'supervisorMoney'), ...c));
    await assertSucceeds(ask(P.ravi, where('supervisorPhone', '==', P.ravi)));
    await assertFails(ask(P.ravi, where('supervisorPhone', '==', P.kiran)));
    await assertFails(ask(P.ravi));
    await assertSucceeds(ask(P.viewer));
    await assertFails(ask(P.hr));
    // The app looks whether an opening balance is there.
    await assertSucceeds(
      getDoc(c1('supervisorMoney', `opening_${P.left}`)(as(P.acct))),
    );
  });

  test('never changed; notes added; only director access deletes', async () => {
    const m1 = c1('supervisorMoney', 'm1');
    await assertFails(updateDoc(m1(as(P.boss)), { amount: 1 }));
    await assertSucceeds(updateDoc(m1(as(P.acct)), note(P.acct)));
    await assertFails(updateDoc(m1(as(P.ravi)), note(P.ravi, 'n2')));
    await assertFails(deleteDoc(m1(as(P.acct))));
    await assertFails(deleteDoc(m1(as(P.ravi))));
    await assertSucceeds(deleteDoc(m1(as(P.boss))));
  });
});

test('designations can be given the four rights', async () => {
  const save = (perms, access = 'accountant') =>
    setDoc(c1('designations', 'd1')(as(P.boss)), { name: 'Site', access, perms });
  await assertSucceeds(
    save(['expenses.see', 'expenses.add', 'expenses.rentals', 'expenses.money']),
  );
  await assertFails(save(['expenses.delete']));
  await assertFails(save(['expenses.add'], 'supervisor'));
});

describe('pending payments', () => {
  // Read as the rules see it once seeded: notes keep their saved time.
  const seeded = async (id) => {
    let data;
    await env.withSecurityRulesDisabled(async (ctx) => {
      data = (await getDoc(c1('pendingExpenses', id)(ctx.firestore()))).data();
    });
    return data;
  };

  // The expense it becomes, as the app saves it.
  const paidFrom = (p, phone, extra = {}) => {
    const data = {
      teamId: p.teamId,
      teamName: p.teamName,
      date: day(),
      item: p.item,
      categoryId: p.categoryId,
      categoryName: p.categoryName,
      amount: 8800,
      received: p.date,
      receivedByPhone: p.byPhone,
      receivedByName: p.byName,
      ...(p.notes ? { notes: p.notes, lastNoteId: p.lastNoteId } : {}),
      ...by(phone),
    };
    return { ...data, ...extra };
  };

  const pay = (phone, id, data, { remove = true } = {}) => {
    const db = as(phone);
    const batch = writeBatch(db).set(c1('expenses', id)(db), data);
    if (remove) batch.delete(c1('pendingExpenses', id)(db));
    return batch.commit();
  };

  test('added like expenses: supervisors for their own teams', async () => {
    await assertSucceeds(add(P.ravi, 'pendingExpenses', pending(P.ravi)));
    await assertFails(
      add(P.ravi, 'pendingExpenses', pending(P.ravi, { teamId: 't3' })),
    );
    for (const phone of [P.acct, P.boss]) {
      await assertSucceeds(
        add(phone, 'pendingExpenses', pending(phone, { teamId: 't3' })),
      );
    }
    for (const phone of [P.viewer, P.hr, P.off, P.boss2]) {
      await assertFails(add(phone, 'pendingExpenses', pending(phone)));
    }
    await assertSucceeds(
      add(P.ravi, 'pendingExpenses', pending(P.ravi, {
        quantity: 3, unit: 'trolleys', supplier: 'Sharma', billNo: 'C-7',
        note: 'challan only',
      })),
    );
  });

  test('a pending one must be valid, with no payer or method', async () => {
    const bad = [
      { amount: 0 }, { date: day(3) }, { item: '' }, { teamId: 'nope' },
      { categoryId: 'hid' }, { categoryId: 'del' }, { method: 'cash' },
      { ...paidBy(P.ravi) }, { bill: true }, { rentalId: 'r1' },
      { received: day() }, { byPhone: P.boss }, { extra: 1 },
    ];
    for (const extra of bad) {
      await assertFails(add(P.ravi, 'pendingExpenses', pending(P.ravi, extra)));
    }
  });

  test('who reads them', async () => {
    for (const phone of [P.boss, P.acct, P.viewer]) {
      await assertSucceeds(getDocs(at(as(phone), 'pendingExpenses')));
    }
    for (const phone of [P.hr, P.off, P.boss2, P.ravi]) {
      await assertFails(getDocs(at(as(phone), 'pendingExpenses')));
    }
    const ask = (phone, ...conditions) =>
      getDocs(query(at(as(phone), 'pendingExpenses'), ...conditions));
    await assertSucceeds(ask(P.ravi, where('teamId', 'in', ['t1', 't2'])));
    await assertFails(ask(P.ravi, where('teamId', 'in', ['t1', 't3'])));
    await assertSucceeds(getDoc(c1('pendingExpenses', 'p1')(as(P.ravi))));
    await assertFails(getDoc(c1('pendingExpenses', 'p3')(as(P.ravi))));
    await assertSucceeds(getDoc(c1('pendingExpenses', 'gone')(as(P.ravi))));
  });

  test('never changed; notes are only added', async () => {
    const ref = c1('pendingExpenses', 'p1');
    await assertFails(updateDoc(ref(as(P.ravi)), { amount: 1 }));
    await assertFails(updateDoc(ref(as(P.boss)), { date: day() }));
    await assertSucceeds(updateDoc(ref(as(P.ravi)), note(P.ravi, 'n1')));
    await assertFails(updateDoc(ref(as(P.kiran)), note(P.kiran, 'n2')));
  });

  test('marked as paid: the expense under its ID, and it goes in one write', async () => {
    const p = await seeded('p1');
    // By the supervisor, off their balance, a few days after the goods came.
    await assertSucceeds(pay(P.ravi, 'p1', paidFrom(p, P.ravi, {
      ...paidBy(P.ravi), method: 'cash', billNo: 'B-1',
    })));
    // Only once.
    await assertFails(pay(P.ravi, 'p1', paidFrom(p, P.ravi)));
  });

  test('the accountant pays for the firm, also under a category hidden since', async () => {
    await assertSucceeds(pay(P.acct, 'phid', paidFrom(await seeded('phid'), P.acct)));
    await assertSucceeds(pay(P.acct, 'p3', paidFrom(await seeded('p3'), P.acct)));
  });

  test('paying must match what was pending', async () => {
    const p = await seeded('p1');
    const bad = [
      { item: 'Gravel' }, { teamId: 't2' }, { categoryId: 'hid' },
      { received: day(-4) }, { date: day(-4) }, { receivedByName: 'Other' },
      { receivedByPhone: P.kiran }, { notes: {} }, { lastNoteId: 'x' },
      { rentalId: 'r1' }, { ...paidBy(P.kiran) },
    ];
    for (const extra of bad) {
      await assertFails(pay(P.ravi, 'p1', paidFrom(p, P.ravi, extra)));
    }
    const noNotes = paidFrom(p, P.ravi);
    delete noNotes.notes;
    delete noNotes.lastNoteId;
    await assertFails(pay(P.ravi, 'p1', noNotes));
    // Not of a team that isn't theirs, nor kept pending as well.
    await assertFails(pay(P.ravi, 'p3', paidFrom(await seeded('p3'), P.ravi)));
    await assertFails(pay(P.ravi, 'p1', paidFrom(p, P.ravi), { remove: false }));
    // Under another ID, or with no pending one.
    await assertFails(pay(P.ravi, 'p9', paidFrom(p, P.ravi)));
  });

  test('the received fields are only for one that was pending', async () => {
    for (const extra of [
      { received: day() }, { receivedByName: 'Ravi' }, { notes: {} },
    ]) {
      await assertFails(add(P.ravi, 'expenses', expense(P.ravi, extra)));
    }
  });

  test('only director access deletes one, except by paying it', async () => {
    for (const phone of [P.ravi, P.acct, P.viewer, P.boss2]) {
      await assertFails(deleteDoc(c1('pendingExpenses', 'p1')(as(phone))));
    }
    await assertSucceeds(deleteDoc(c1('pendingExpenses', 'p1')(as(P.boss))));
  });
});
