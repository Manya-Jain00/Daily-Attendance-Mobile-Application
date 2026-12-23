// Tests for ../firestore.rules, run against the local Firestore emulator.
// Run with:  npm test   (from this folder; needs Java on PATH)
import assert from 'node:assert/strict';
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
  deleteField,
  doc,
  getDoc,
  getDocs,
  query,
  runTransaction,
  where,
  serverTimestamp,
  setDoc,
  updateDoc,
  deleteDoc,
  writeBatch,
} from 'firebase/firestore';

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-daily-attendance',
    firestore: { rules: readFileSync('../firestore.rules', 'utf8') },
  });
});
after(() => env.cleanup());
beforeEach(() => env.clearFirestore());

const settings = {
  officeStart: '09:30',
  officeEnd: '18:30',
  lateAfter: '09:45',
  halfDayBelowHours: 4,
  supervisorEditDays: 7,
};

/** The test people, by mobile number (E.164), which is how profiles are kept. */
const P = {
  ceo1: '+919000000001',
  ceo2: '+919000000002',
  sup1: '+919000000011',
  sup2: '+919000000012',
  sup3: '+919000000013',
  gone1: '+919000000021',
  intruder: '+919000000031',
  new: '+919000000041',
  new1: '+919000000042',
  newsup: '+919000000051',
  nobody: '+919000000061',
  victim: '+919000000071',
  owner: '+919000000081',
  rival: '+919000000082',
  'm-ravi': '+919000000091',
  'm-sita': '+919000000092',
  acc1: '+919000000101',
  newacc: '+919000000102',
};

/** What View only access saw: a Custom designation without perms means it. */
const SEE_ONLY = [
  'attendance.see',
  'employees.see',
  'teams.see',
  'people.see',
  'settings.see',
  'reports.see',
];

/** Firestore as someone logged in by phone (SMS code) with this number. */
const as = (phone) =>
  env.authenticatedContext(`uid-${phone}`, { phone_number: phone }).firestore();

/** The batch the app writes when a director sets up a new company. */
function signUpBatch(db, phone, companyId, overrides = {}) {
  const batch = writeBatch(db);
  batch.set(doc(db, 'companies', companyId), {
    name: 'Acme',
    createdBy: phone,
    createdAt: serverTimestamp(),
    settings,
    ...overrides.company,
  });
  batch.set(doc(db, 'users', phone), {
    companyId,
    role: 'director',
    name: 'Boss',
    phone,
    teamIds: [],
    active: true,
    createdAt: serverTimestamp(),
    ...overrides.user,
  });
  return batch;
}

/**
 * Turns an active employee off the way the app does (Phase 10): the change
 * and a note for the director in one batch. [fields] has active: false (and
 * deleted: true to delete).
 */
function turnOff(db, phone, empId, fields, { companyId = 'c1', name = 'Asha' } = {}) {
  const batch = writeBatch(db);
  const note = doc(collection(db, 'companies', companyId, 'notes'));
  batch.set(note, {
    kind: fields.deleted ? 'deleted' : 'deactivated',
    empId,
    empName: name,
    byPhone: phone,
    byName: 'Someone',
    at: serverTimestamp(),
  });
  batch.update(doc(db, 'companies', companyId, 'employees', empId), {
    ...fields,
    noteId: note.id,
  });
  return batch.commit();
}

/** Seeds data directly, bypassing the rules. */
async function seed(fn) {
  await env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));
}

async function seedCompany() {
  await seed(async (db) => {
    await setDoc(doc(db, 'companies', 'c1'), {
      name: 'Acme',
      createdBy: P.ceo1,
      settings,
    });
    await setDoc(doc(db, 'companies', 'c2'), {
      name: 'Other firm',
      createdBy: P.ceo2,
      settings,
    });
    const user = (companyId, role, extra = {}) => ({
      companyId,
      role,
      name: 'Someone',
      teamIds: [],
      active: true,
      ...extra,
    });
    const add = (id, companyId, role, extra = {}) =>
      setDoc(doc(db, 'users', id), { ...user(companyId, role, extra), phone: id });
    await add(P.ceo1, 'c1', 'director');
    await add(P.sup1, 'c1', 'supervisor');
    await add(P.gone1, 'c1', 'supervisor', { active: false });
    await add(P.ceo2, 'c2', 'director');
    await add(P.sup2, 'c2', 'supervisor');
    await setDoc(doc(db, 'companies', 'c1', 'teams', 't1'), { name: 'Sales' });
    // The designations people are added under (Settings > Personnel).
    for (const companyId of ['c1', 'c2']) {
      const des = (id, data) =>
        setDoc(doc(db, 'companies', companyId, 'designations', id), data);
      await des('supervisor', { name: 'Supervisor', access: 'supervisor', perms: [] });
      await des('accountant', { name: 'Accountant', access: 'accountant' });
      await des('partner', { name: 'Partner', access: 'director', perms: [] });
    }
  });
}

describe('company set-up by a new director', () => {
  test('a new login can create a company with itself as director', async () => {
    await assertSucceeds(signUpBatch(as(P.new), P.new, 'newco').commit());
  });

  test('the company alone, without the director profile, is refused', async () => {
    const db = as(P.new);
    await assertFails(
      setDoc(doc(db, 'companies', 'newco'), {
        name: 'Acme',
        createdBy: P.new,
        createdAt: serverTimestamp(),
        settings,
      }),
    );
  });

  test('a director profile alone, without a company, is refused', async () => {
    const db = as(P.new);
    await assertFails(
      setDoc(doc(db, 'users', P.new), {
        companyId: 'newco',
        role: 'director',
        name: 'Boss',
        phone: P.new,
        teamIds: [],
        active: true,
        createdAt: serverTimestamp(),
      }),
    );
  });

  test("can't join an existing company as its director", async () => {
    await seedCompany();
    const db = as(P.intruder);
    await assertFails(
      setDoc(doc(db, 'users', P.intruder), {
        companyId: 'c1',
        role: 'director',
        name: 'Intruder',
        phone: P.intruder,
        teamIds: [],
        active: true,
        createdAt: serverTimestamp(),
      }),
    );
    // Not even by rewriting the company in the same batch.
    await assertFails(signUpBatch(db, P.intruder, 'c1').commit());
  });

  test('someone already in a company cannot create a second one', async () => {
    await seedCompany();
    await assertFails(signUpBatch(as(P.sup1), P.sup1, 'newco').commit());
  });

  test('the profile must be under the login’s own number', async () => {
    await assertFails(
      signUpBatch(as(P.new), P.new, 'newco', {
        user: { phone: P.new1 },
      }).commit(),
    );
    const db = as(P.new);
    const batch = signUpBatch(db, P.new, 'newco');
    batch.set(doc(db, 'users', P.victim), {
      companyId: 'newco',
      role: 'director',
      name: 'X',
      phone: P.victim,
      teamIds: [],
      active: true,
      createdAt: serverTimestamp(),
    });
    await assertFails(batch.commit());
  });

  test('cannot sign up as a supervisor or with teams', async () => {
    await assertFails(
      signUpBatch(as(P.new), P.new, 'newco', {
        user: { role: 'supervisor' },
      }).commit(),
    );
    await assertFails(
      signUpBatch(as(P.new), P.new, 'newco', {
        user: { teamIds: ['t1'] },
      }).commit(),
    );
  });

  test('the company must start with valid settings', async () => {
    await assertFails(
      signUpBatch(as(P.new1), P.new1, 'cNew', {
        company: { settings: { ...settings, supervisorEditDays: 400 } },
      }).commit(),
    );
    await assertFails(
      signUpBatch(as(P.new1), P.new1, 'cNew', { company: { settings: {} } }).commit(),
    );
  });

  test('only phone logins count: an email login can do nothing', async () => {
    await seedCompany();
    const emailOnly = env
      .authenticatedContext('someone', { email: 'boss@test.com' })
      .firestore();
    await assertFails(signUpBatch(emailOnly, P.new, 'newco').commit());
    await assertFails(getDoc(doc(emailOnly, 'companies', 'c1')));
  });

  test('logged-out visitors can do nothing', async () => {
    const db = env.unauthenticatedContext().firestore();
    await assertFails(signUpBatch(db, P.new, 'newco').commit());
  });
});

describe('reading profiles', () => {
  beforeEach(seedCompany);

  test('everyone can read their own profile', async () => {
    await assertSucceeds(getDoc(doc(as(P.sup1), 'users', P.sup1)));
    await assertSucceeds(getDoc(doc(as(P.gone1), 'users', P.gone1)));
  });

  test('a login with no profile can check its own (missing) profile', async () => {
    await assertSucceeds(getDoc(doc(as(P.nobody), 'users', P.nobody)));
  });

  test('a director can read profiles in their company only', async () => {
    await assertSucceeds(getDoc(doc(as(P.ceo1), 'users', P.sup1)));
    await assertFails(getDoc(doc(as(P.ceo1), 'users', P.sup2)));
  });

  test("a supervisor can't read other people's profiles", async () => {
    await assertFails(getDoc(doc(as(P.sup1), 'users', P.ceo1)));
  });
});

describe('accountants (Phase 9)', () => {
  beforeEach(seedCompany);

  const newAccountant = (companyId, extra = {}) => ({
    companyId,
    role: 'accountant',
    name: 'New accountant',
    phone: P.newacc,
    teamIds: [],
    active: true,
    createdAt: serverTimestamp(),
    designationId: 'accountant',
    perms: SEE_ONLY,
    ...extra,
  });

  test('a director adds an accountant to their company, without teams', async () => {
    const db = as(P.ceo1);
    await assertFails(
      setDoc(doc(db, 'users', P.newacc), newAccountant('c1', { teamIds: ['t1'] })),
    );
    await assertFails(setDoc(doc(db, 'users', P.newacc), newAccountant('c2')));
    await assertSucceeds(setDoc(doc(db, 'users', P.newacc), newAccountant('c1')));
    // Supervisors can't add one.
    await assertFails(
      setDoc(doc(as(P.sup1), 'users', P.nobody), {
        ...newAccountant('c1'),
        phone: P.nobody,
      }),
    );
  });

  test('a director renames and deactivates an accountant', async () => {
    const db = as(P.ceo1);
    await assertSucceeds(setDoc(doc(db, 'users', P.newacc), newAccountant('c1')));
    const ref = doc(db, 'users', P.newacc);
    await assertSucceeds(updateDoc(ref, { name: 'Meena', active: false }));
    // View only access has no teams.
    await assertFails(updateDoc(ref, { teamIds: ['t1'] }));
    await assertFails(updateDoc(ref, { canSeePay: 'yes' }));
    await assertFails(updateDoc(ref, { companyId: 'c2' }));
  });

  test("an accountant reads the firm's profiles and data", async () => {
    await seed((db) =>
      setDoc(doc(db, 'users', P.acc1), {
        companyId: 'c1',
        role: 'accountant',
        name: 'Accountant',
        phone: P.acc1,
        teamIds: [],
        active: true,
      }),
    );
    const db = as(P.acc1);
    await assertSucceeds(getDoc(doc(db, 'companies', 'c1')));
    await assertSucceeds(
      getDocs(query(collection(db, 'users'), where('companyId', '==', 'c1'))),
    );
    await assertSucceeds(getDocs(collection(db, 'companies', 'c1', 'attendance')));
    await assertFails(getDoc(doc(db, 'companies', 'c2')));
  });
});

describe('supervisors (Phase 3)', () => {
  beforeEach(seedCompany);

  const newSupervisor = (companyId, phone = P.newsup) => ({
    companyId,
    role: 'supervisor',
    name: 'New supervisor',
    phone,
    teamIds: ['t1'],
    active: true,
    createdAt: serverTimestamp(),
    designationId: 'supervisor',
  });

  test('a person is always added under a designation', async () => {
    const { designationId, ...none } = newSupervisor('c1');
    await assertFails(setDoc(doc(as(P.ceo1), 'users', P.newsup), none));
    await assertFails(
      setDoc(doc(as(P.ceo1), 'users', P.newsup), {
        ...newSupervisor('c1'),
        designationId: '',
      }),
    );
  });

  test('a director can add a supervisor to their company', async () => {
    await assertSucceeds(
      setDoc(doc(as(P.ceo1), 'users', P.newsup), newSupervisor('c1')),
    );
  });

  test("a director can't add a supervisor to another company", async () => {
    await assertFails(
      setDoc(doc(as(P.ceo1), 'users', P.newsup), newSupervisor('c2')),
    );
  });

  test('the profile is kept under a valid mobile number', async () => {
    const db = as(P.ceo1);
    // The number field must match the document it is saved under.
    await assertFails(
      setDoc(doc(db, 'users', P.newsup), newSupervisor('c1', P.nobody)),
    );
    for (const bad of ['9876543210', '+91 98765 43210', 'ravi']) {
      await assertFails(setDoc(doc(db, 'users', bad), newSupervisor('c1', bad)));
    }
    const { phone, ...noPhone } = newSupervisor('c1');
    await assertFails(setDoc(doc(db, 'users', P.newsup), noPhone));
  });

  test('a number already in the app (any firm) cannot be added again', async () => {
    const db = as(P.ceo1);
    await assertFails(setDoc(doc(db, 'users', P.sup2), newSupervisor('c1', P.sup2)));
    await assertFails(setDoc(doc(db, 'users', P.ceo2), newSupervisor('c1', P.ceo2)));
    await assertFails(setDoc(doc(db, 'users', P.sup1), newSupervisor('c1', P.sup1)));
  });

  test('the added supervisor can log in and read their profile and firm', async () => {
    await assertSucceeds(
      setDoc(doc(as(P.ceo1), 'users', P.newsup), newSupervisor('c1')),
    );
    const sup = as(P.newsup);
    await assertSucceeds(getDoc(doc(sup, 'users', P.newsup)));
    await assertSucceeds(getDoc(doc(sup, 'companies', 'c1')));
  });

  test("a director can't change a supervisor's number", async () => {
    await assertFails(
      updateDoc(doc(as(P.ceo1), 'users', P.sup1), { phone: P.nobody }),
    );
  });

  test("a director can give someone director access; supervisors can't add anyone", async () => {
    // Director access has no teams.
    await assertFails(
      setDoc(doc(as(P.ceo1), 'users', P.newsup), {
        ...newSupervisor('c1'),
        role: 'director',
        designationId: 'partner',
      }),
    );
    await assertSucceeds(
      setDoc(doc(as(P.ceo1), 'users', P.newsup), {
        ...newSupervisor('c1'),
        role: 'director',
        designationId: 'partner',
        teamIds: [],
      }),
    );
    await assertFails(
      setDoc(doc(as(P.sup1), 'users', P.nobody), newSupervisor('c1', P.nobody)),
    );
  });

  test('a director can change a supervisor’s teams and deactivate them', async () => {
    await assertSucceeds(
      updateDoc(doc(as(P.ceo1), 'users', P.sup1), {
        teamIds: ['t1', 't2'],
        active: false,
      }),
    );
  });

  test("a director can't move a supervisor to another company", async () => {
    await assertFails(
      updateDoc(doc(as(P.ceo1), 'users', P.sup1), { companyId: 'c2' }),
    );
    await assertFails(
      updateDoc(doc(as(P.ceo1), 'users', P.sup2), { active: false }),
    );
  });

  test("users can't change their own profile or delete any", async () => {
    await assertFails(
      updateDoc(doc(as(P.sup1), 'users', P.sup1), { role: 'director' }),
    );
    await assertFails(
      updateDoc(doc(as(P.sup1), 'users', P.sup1), { teamIds: ['t9'] }),
    );
    await assertFails(deleteDoc(doc(as(P.ceo1), 'users', P.sup1)));
  });

  test('a deactivated director loses their powers', async () => {
    await seed((db) => updateDoc(doc(db, 'users', P.ceo1), { active: false }));
    await assertFails(
      setDoc(doc(as(P.ceo1), 'users', P.newsup), newSupervisor('c1')),
    );
    await assertFails(getDoc(doc(as(P.ceo1), 'companies', 'c1')));
  });
});

describe('companies and their data', () => {
  beforeEach(seedCompany);

  test('active members can read their own company only', async () => {
    await assertSucceeds(getDoc(doc(as(P.ceo1), 'companies', 'c1')));
    await assertSucceeds(getDoc(doc(as(P.sup1), 'companies', 'c1')));
    await assertFails(getDoc(doc(as(P.gone1), 'companies', 'c1')));
    await assertFails(getDoc(doc(as(P.ceo1), 'companies', 'c2')));
    await assertFails(getDoc(doc(as(P.nobody), 'companies', 'c1')));
  });

  test('the director can rename the company and change settings', async () => {
    await assertSucceeds(
      updateDoc(doc(as(P.ceo1), 'companies', 'c1'), {
        name: 'Acme Pvt Ltd',
        'settings.lateAfter': '10:00',
      }),
    );
  });

  test('settings must have the fields and limits of the Settings screen', async () => {
    const ref = doc(as(P.ceo1), 'companies', 'c1');
    const save = (extra) =>
      updateDoc(ref, { name: 'Acme', settings: { ...settings, ...extra } });
    // What the app writes: the whole settings map, including half hours.
    await assertSucceeds(save({ halfDayBelowHours: 4.5, supervisorEditDays: 0 }));
    await assertSucceeds(save({ halfDayBelowHours: 12, supervisorEditDays: 31 }));
    // Out of range, wrong type, bad time, missing or extra fields.
    await assertFails(save({ supervisorEditDays: 32 }));
    await assertFails(save({ supervisorEditDays: -1 }));
    await assertFails(save({ supervisorEditDays: '7' }));
    await assertFails(save({ supervisorEditDays: 7.5 }));
    await assertFails(save({ halfDayBelowHours: 0 }));
    await assertFails(save({ halfDayBelowHours: 13 }));
    await assertFails(save({ lateAfter: '9:45' }));
    await assertFails(save({ officeEnd: '24:00' }));
    await assertFails(save({ note: 'x' }));
    const { supervisorEditDays, ...missing } = settings;
    await assertFails(updateDoc(ref, { settings: missing }));
    await assertFails(updateDoc(ref, { settings: 'none' }));
  });

  test("settings may hold the company's own role names", async () => {
    const ref = doc(as(P.ceo1), 'companies', 'c1');
    const save = (roleNames) =>
      updateDoc(ref, { name: 'Acme', settings: { ...settings, roleNames } });
    await assertSucceeds(save({ supervisor: 'Foreman', employee: 'Worker' }));
    await assertSucceeds(
      save({ director: 'Owner', supervisor: 'Mistri', accountant: 'Munim', employee: 'Karigar' }),
    );
    await assertSucceeds(save({}));
    await assertFails(save({ supervisor: '' }));
    await assertFails(save({ supervisor: '   ' }));
    await assertFails(save({ supervisor: 'x'.repeat(31) }));
    await assertFails(save({ supervisor: 5 }));
    await assertFails(save({ manager: 'Boss' }));
    await assertFails(save('Foreman'));
    // Only the director renames.
    await assertFails(
      updateDoc(doc(as(P.sup1), 'companies', 'c1'), {
        name: 'Acme',
        settings: { ...settings, roleNames: { director: 'Boss' } },
      }),
    );
  });

  test('settings may hold the office location and flag distance', async () => {
    const ref = doc(as(P.ceo1), 'companies', 'c1');
    const save = (extra) =>
      updateDoc(ref, { name: 'Acme', settings: { ...settings, ...extra } });
    const office = { lat: 28.6139, lng: 77.209 };
    await assertSucceeds(save({ office, officeRadiusM: 200 }));
    // Without an office (not set yet, or removed).
    await assertSucceeds(save({ officeRadiusM: 2000 }));
    await assertFails(save({ office, officeRadiusM: 50 }));
    await assertFails(save({ office, officeRadiusM: 2100 }));
    await assertFails(save({ office, officeRadiusM: 200.5 }));
    await assertFails(save({ office: { lat: 91, lng: 77 } }));
    await assertFails(save({ office: { lat: 28, lng: -181 } }));
    await assertFails(save({ office: { lat: '28', lng: 77 } }));
    await assertFails(save({ office: { lat: 28 } }));
    await assertFails(save({ office: { lat: 28, lng: 77, note: 'x' } }));
    // A supervisor can't move the office.
    await assertFails(
      updateDoc(doc(as(P.sup1), 'companies', 'c1'), {
        name: 'Acme',
        settings: { ...settings, office },
      }),
    );
  });

  test("supervisors can't change the company; nobody can change its creator", async () => {
    await assertFails(
      updateDoc(doc(as(P.sup1), 'companies', 'c1'), { name: 'Mine now' }),
    );
    await assertFails(
      updateDoc(doc(as(P.ceo1), 'companies', 'c1'), { createdBy: P.sup1 }),
    );
    await assertFails(deleteDoc(doc(as(P.ceo1), 'companies', 'c1')));
  });
});

describe('teams', () => {
  beforeEach(seedCompany);

  const team = (name) => ({ name, createdAt: serverTimestamp() });

  test('the director adds, renames and deletes teams', async () => {
    const db = as(P.ceo1);
    const ref = doc(db, 'companies', 'c1', 'teams', 't2');
    await assertSucceeds(getDoc(doc(db, 'companies', 'c1', 'teams', 't1')));
    await assertSucceeds(setDoc(ref, team('Legal')));
    await assertSucceeds(updateDoc(ref, { name: 'Legal & Compliance' }));
    await assertSucceeds(deleteDoc(ref));
  });

  test('a team is just a valid name', async () => {
    const ref = doc(as(P.ceo1), 'companies', 'c1', 'teams', 't2');
    await assertFails(setDoc(ref, team('')));
    await assertFails(setDoc(ref, team('x'.repeat(101))));
    await assertFails(setDoc(ref, { ...team('Legal'), supervisorIds: [P.sup1] }));
    await assertFails(setDoc(ref, { name: 'Legal' })); // no createdAt
    await assertFails(
      updateDoc(doc(as(P.ceo1), 'companies', 'c1', 'teams', 't1'), {
        extra: 1,
      }),
    );
  });

  test('the director sets and removes where a team works', async () => {
    const ref = doc(as(P.ceo1), 'companies', 'c1', 'teams', 't1');
    await assertSucceeds(updateDoc(ref, { location: { lat: 28.61, lng: 77.2 } }));
    await assertSucceeds(updateDoc(ref, { location: deleteField() }));
    await assertFails(updateDoc(ref, { location: { lat: 91, lng: 77 } }));
    await assertFails(updateDoc(ref, { location: { lat: '28', lng: 77 } }));
    await assertFails(
      updateDoc(ref, { location: { lat: 28, lng: 77, accuracy: 5 } }),
    );
    // Only the director: not a supervisor of that team, not an accountant.
    for (const who of [P.sup1, P.acc1]) {
      await assertFails(
        updateDoc(doc(as(who), 'companies', 'c1', 'teams', 't1'), {
          location: { lat: 28.61, lng: 77.2 },
        }),
      );
    }
  });

  test('deleting a team and taking it off its supervisors in one batch', async () => {
    await seed((db) =>
      updateDoc(doc(db, 'users', P.sup1), { teamIds: ['t1', 't9'] }),
    );
    const db = as(P.ceo1);
    const batch = writeBatch(db);
    batch.delete(doc(db, 'companies', 'c1', 'teams', 't1'));
    batch.update(doc(db, 'users', P.sup1), { teamIds: ['t9'] });
    await assertSucceeds(batch.commit());
  });

  test("supervisors can't change teams (yet)", async () => {
    const db = as(P.sup1);
    await assertFails(
      setDoc(doc(db, 'companies', 'c1', 'teams', 't2'), team('Mine')),
    );
    await assertFails(deleteDoc(doc(db, 'companies', 'c1', 'teams', 't1')));
  });

  test('the director can list the company’s supervisors', async () => {
    const { collection, getDocs, query, where } = await import(
      'firebase/firestore'
    );
    const db = as(P.ceo1);
    await assertSucceeds(
      getDocs(
        query(
          collection(db, 'users'),
          where('companyId', '==', 'c1'),
          where('role', '==', 'supervisor'),
        ),
      ),
    );
    // ...but not everyone's.
    await assertFails(getDocs(collection(db, 'users')));
    await assertFails(
      getDocs(query(collection(db, 'users'), where('companyId', '==', 'c2'))),
    );
  });

  test("another firm's director can't touch them", async () => {
    const db = as(P.ceo2);
    await assertFails(getDoc(doc(db, 'companies', 'c1', 'teams', 't1')));
    await assertFails(
      setDoc(doc(db, 'companies', 'c1', 'teams', 't2'), team('Hack')),
    );
    await assertFails(deleteDoc(doc(db, 'companies', 'c1', 'teams', 't1')));
  });

  test('top-level collections other than users are closed', async () => {
    await assertFails(setDoc(doc(as(P.ceo1), 'attendance', 'a1'), { x: 1 }));
  });
});

describe('employees and monthly lists (Phase 4)', () => {
  /** 'YYYY-MM' for this month (UTC, as the rules see it) plus [offset]. */
  const monthKey = (offset = 0) => {
    const now = new Date();
    const d = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + offset, 1));
    return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}`;
  };

  beforeEach(async () => {
    await seedCompany();
    await seed(async (db) => {
      // sup1 looks after Sales (t1) and Accounts (t2); sup3 only Legal (t3).
      await setDoc(doc(db, 'companies', 'c1', 'teams', 't2'), {
        name: 'Accounts',
      });
      await setDoc(doc(db, 'companies', 'c1', 'teams', 't3'), {
        name: 'Legal',
      });
      await updateDoc(doc(db, 'users', P.sup1), { teamIds: ['t1', 't2'] });
      await setDoc(doc(db, 'users', P.sup3), {
        companyId: 'c1',
        companyCode: 'ACME22',
        role: 'supervisor',
        name: 'Other supervisor',
        teamIds: ['t3'],
        active: true,
      });
      await updateDoc(doc(db, 'users', P.gone1), { teamIds: ['t1'] });
      await setDoc(doc(db, 'companies', 'c1', 'employees', 'E1'), {
        empId: 'E1',
        name: 'Asha',
        designation: 'Clerk',
        active: true,
      });
      await setDoc(doc(db, 'companies', 'c1', 'rosters', `t3_${monthKey()}`), {
        teamId: 't3',
        month: monthKey(),
        empIds: ['E1'],
      });
    });
  });

  const employee = (empId, extra = {}) => ({
    empId,
    name: 'New person',
    designation: 'Helper',
    active: true,
    createdAt: serverTimestamp(),
    ...extra,
  });
  const empRef = (db, id) => doc(db, 'companies', 'c1', 'employees', id);

  const roster = (teamId, month, empIds = ['E1'], extra = {}) => ({
    teamId,
    month,
    empIds,
    updatedAt: serverTimestamp(),
    ...extra,
  });
  const rosterRef = (db, teamId, month) =>
    doc(db, 'companies', 'c1', 'rosters', `${teamId}_${month}`);

  test('every member can read the teams, staff list and monthly lists', async () => {
    const { collection, getDocs, query, where } = await import(
      'firebase/firestore'
    );
    for (const uid of [P.sup1, P.sup3, P.ceo1]) {
      const db = as(uid);
      await assertSucceeds(getDocs(collection(db, 'companies', 'c1', 'teams')));
      await assertSucceeds(
        getDocs(collection(db, 'companies', 'c1', 'employees')),
      );
      await assertSucceeds(
        getDocs(
          query(
            collection(db, 'companies', 'c1', 'rosters'),
            where('month', '>=', monthKey(-12)),
            where('month', '<=', monthKey()),
          ),
        ),
      );
    }
  });

  test('only the director adds, edits and deactivates employees', async () => {
    const edit = { name: 'Asha Rao', designation: 'Senior clerk', active: false };
    // Supervisors can't, not even on their own teams.
    await assertFails(setDoc(empRef(as(P.sup3), 'E2'), employee('E2')));
    await assertFails(updateDoc(empRef(as(P.sup3), 'E1'), edit));
    await assertFails(updateDoc(empRef(as(P.sup1), 'E1'), { active: false }));
    // Nor a director of another company.
    await assertFails(setDoc(empRef(as(P.ceo2), 'E2'), employee('E2')));
    const db = as(P.ceo1);
    await assertSucceeds(setDoc(empRef(db, 'E2'), employee('E2')));
    await assertSucceeds(turnOff(db, P.ceo1, 'E1', edit));
  });

  test('an employee record must be valid', async () => {
    const db = as(P.ceo1);
    // The Emp ID is the document id, upper case.
    await assertFails(setDoc(empRef(db, 'E2'), employee('E3')));
    await assertFails(setDoc(empRef(db, 'e2'), employee('e2')));
    await assertFails(setDoc(empRef(db, '-2'), employee('-2')));
    await assertFails(setDoc(empRef(db, 'E2'), employee('E2', { name: '' })));
    await assertFails(
      setDoc(empRef(db, 'E2'), employee('E2', { designation: 5 })),
    );
    await assertFails(
      setDoc(empRef(db, 'E2'), employee('E2', { active: false })),
    );
    await assertFails(
      setDoc(empRef(db, 'E2'), employee('E2', { teamIds: ['t1'] })),
    );
    const { createdAt, ...noDate } = employee('E2');
    await assertFails(setDoc(empRef(db, 'E2'), noDate));
    // The Emp ID never changes; an existing record can't be overwritten.
    await assertFails(updateDoc(empRef(db, 'E1'), { empId: 'E9' }));
    await assertFails(setDoc(empRef(db, 'E1'), employee('E1')));
  });

  test('nobody deletes employees or lists', async () => {
    await assertFails(deleteDoc(empRef(as(P.sup1), 'E1')));
    await assertFails(deleteDoc(empRef(as(P.ceo1), 'E1')));
    await assertFails(deleteDoc(rosterRef(as(P.sup3), 't3', monthKey())));
    await assertFails(deleteDoc(rosterRef(as(P.ceo1), 't3', monthKey())));
  });

  test("a supervisor saves their own teams' lists for this month or next", async () => {
    const db = as(P.sup1);
    await assertSucceeds(setDoc(rosterRef(db, 't1', monthKey()), roster('t1', monthKey())));
    await assertSucceeds(
      setDoc(rosterRef(db, 't2', monthKey(1)), roster('t2', monthKey(1), [])),
    );
    // Changing a saved list.
    await assertSucceeds(
      setDoc(rosterRef(db, 't1', monthKey()), roster('t1', monthKey(), ['E1', 'E2'])),
    );
    // Not another supervisor's team.
    await assertFails(setDoc(rosterRef(db, 't3', monthKey()), roster('t3', monthKey())));
    // Not long past or far ahead.
    await assertFails(setDoc(rosterRef(db, 't1', monthKey(-3)), roster('t1', monthKey(-3))));
    await assertFails(setDoc(rosterRef(db, 't1', monthKey(3)), roster('t1', monthKey(3))));
  });

  test('a list must be valid', async () => {
    const db = as(P.sup1);
    const m = monthKey();
    // The id must be {teamId}_{month}.
    await assertFails(setDoc(rosterRef(db, 't1', m), roster('t2', m)));
    await assertFails(setDoc(doc(db, 'companies', 'c1', 'rosters', 'x'), roster('t1', m)));
    await assertFails(setDoc(rosterRef(db, 't1', '2026-1'), roster('t1', '2026-1')));
    await assertFails(setDoc(rosterRef(db, 't1', m), roster('t1', m, 'E1')));
    await assertFails(
      setDoc(rosterRef(db, 't1', m), roster('t1', m, Array(501).fill('E1'))),
    );
    await assertFails(setDoc(rosterRef(db, 't1', m), roster('t1', m, ['E1'], { note: 1 })));
    const { updatedAt, ...noDate } = roster('t1', m);
    await assertFails(setDoc(rosterRef(db, 't1', m), noDate));
  });

  test('only the director adds a new employee and puts them on a list in one batch', async () => {
    const addAndList = (db) => {
      const batch = writeBatch(db);
      batch.set(empRef(db, 'E5'), employee('E5'));
      batch.set(rosterRef(db, 't1', monthKey()), roster('t1', monthKey(), ['E5']));
      return batch.commit();
    };
    // Adding employees is director-only (Phase 9), so a supervisor's batch is
    // refused as a whole: the list isn't saved either.
    await assertFails(addAndList(as(P.sup1)));
    await assertSucceeds(addAndList(as(P.ceo1)));
  });

  test('the director can correct any list, any month', async () => {
    const db = as(P.ceo1);
    await assertSucceeds(setDoc(rosterRef(db, 't3', monthKey(-5)), roster('t3', monthKey(-5))));
    await assertSucceeds(setDoc(rosterRef(db, 't1', monthKey()), roster('t1', monthKey())));
    // The team must exist.
    await assertFails(setDoc(rosterRef(db, 'nope', monthKey()), roster('nope', monthKey())));
    const { collection, getDocs, query, where } = await import(
      'firebase/firestore'
    );
    // The check the app makes before deleting a team.
    await assertSucceeds(
      getDocs(
        query(
          collection(db, 'companies', 'c1', 'rosters'),
          where('teamId', '==', 't1'),
        ),
      ),
    );
  });

  test('deactivated supervisors and other firms are kept out', async () => {
    const m = monthKey();
    await assertFails(getDoc(empRef(as(P.gone1), 'E1')));
    await assertFails(setDoc(empRef(as(P.gone1), 'E2'), employee('E2')));
    await assertFails(updateDoc(empRef(as(P.gone1), 'E1'), { name: 'X' }));
    await assertFails(setDoc(rosterRef(as(P.gone1), 't1', m), roster('t1', m)));
    await assertFails(getDoc(empRef(as(P.ceo2), 'E1')));
    await assertFails(setDoc(empRef(as(P.ceo2), 'E2'), employee('E2')));
    await assertFails(getDoc(rosterRef(as(P.ceo2), 't3', m)));
    await assertFails(setDoc(rosterRef(as(P.ceo2), 't1', m), roster('t1', m)));
    await assertFails(getDoc(empRef(as(P.sup2), 'E1')));
    await assertFails(
      getDoc(doc(as(P.sup2), 'companies', 'c1', 'teams', 't1')),
    );
  });
});

describe('daily attendance (Phase 5)', () => {
  /** 'YYYY-MM-DD' for today (UTC, as the rules see it) plus [offset] days. */
  const dayKey = (offset = 0) => {
    const d = new Date(Date.now() + offset * 86400000);
    return d.toISOString().slice(0, 10);
  };

  beforeEach(async () => {
    await seedCompany();
    await seed(async (db) => {
      // sup1 looks after Sales (t1); sup3 only Legal (t3).
      await setDoc(doc(db, 'companies', 'c1', 'teams', 't3'), {
        name: 'Legal',
      });
      await updateDoc(doc(db, 'users', P.sup1), { teamIds: ['t1'] });
      await updateDoc(doc(db, 'users', P.gone1), { teamIds: ['t1'] });
      await setDoc(doc(db, 'users', P.sup3), {
        companyId: 'c1',
        companyCode: 'ACME22',
        role: 'supervisor',
        name: 'Other supervisor',
        teamIds: ['t3'],
        active: true,
      });
      await setDoc(
        doc(db, 'companies', 'c1', 'attendance', `t3_${dayKey()}`),
        { teamId: 't3', date: dayKey(), entries: {}, markedBy: P.sup3 },
      );
    });
  });

  // A supervisor's save carries them as the day's owner (Phase 20); the
  // director's doesn't.
  const sheet = (uid, teamId, date, extra = {}) => ({
    teamId,
    date,
    entries: {
      E1: { status: 'present', inTime: '09:30', outTime: '18:30', minutes: 540, late: false },
      E2: { status: 'absent', workingIn: 't3' },
    },
    markedBy: uid,
    ...([P.ceo1, P.ceo2].includes(uid) ? {} : { ownedBy: uid }),
    updatedAt: serverTimestamp(),
    ...extra,
  });
  const sheetRef = (db, teamId, date) =>
    doc(db, 'companies', 'c1', 'attendance', `${teamId}_${date}`);
  const save = (uid, teamId, date, extra) =>
    setDoc(sheetRef(as(uid), teamId, date), sheet(uid, teamId, date, extra));

  test("a supervisor saves their own team's sheet for today", async () => {
    await assertSucceeds(save(P.sup1, 't1', dayKey()));
    // Each entry can carry when, by whom and where it was marked.
    await assertSucceeds(
      save(P.sup1, 't1', dayKey(), {
        entries: {
          E1: {
            status: 'present',
            inTime: '09:30',
            late: false,
            markedBy: P.sup1,
            markedByName: 'Sunita',
            markedAt: serverTimestamp(),
            location: { lat: 28.6139, lng: 77.209, accuracy: 12 },
          },
        },
      }),
    );
    // Saving again replaces it.
    await assertSucceeds(save(P.sup1, 't1', dayKey(), { entries: {} }));
    // Not another supervisor's team.
    await assertFails(save(P.sup1, 't3', dayKey()));
    await assertFails(save(P.sup3, 't1', dayKey()));
  });

  test('a supervisor corrects the last 7 days, but not older or future days', async () => {
    await assertSucceeds(save(P.sup1, 't1', dayKey(-1)));
    await assertSucceeds(save(P.sup1, 't1', dayKey(-7)));
    await assertFails(save(P.sup1, 't1', dayKey(-10)));
    await assertFails(save(P.sup1, 't1', dayKey(3)));
  });

  test("the edit window follows the company's settings", async () => {
    await seed((db) =>
      updateDoc(doc(db, 'companies', 'c1'), {
        'settings.supervisorEditDays': 1,
      }),
    );
    await assertSucceeds(save(P.sup1, 't1', dayKey(-1)));
    await assertFails(save(P.sup1, 't1', dayKey(-4)));
  });

  test('the director corrects any team, any day', async () => {
    await assertSucceeds(save(P.ceo1, 't1', dayKey(-40)));
    await assertSucceeds(save(P.ceo1, 't3', dayKey()));
  });

  test('a sheet must be valid', async () => {
    const d = dayKey();
    // The id must be {teamId}_{date}.
    await assertFails(setDoc(sheetRef(as(P.sup1), 't1', d), sheet(P.sup1, 't3', d)));
    await assertFails(
      setDoc(doc(as(P.sup1), 'companies', 'c1', 'attendance', 'x'), sheet(P.sup1, 't1', d)),
    );
    await assertFails(save(P.sup1, 't1', '2026-1-5'));
    await assertFails(save(P.sup1, 't1', d, { entries: [] }));
    await assertFails(save(P.sup1, 't1', d, { note: 'x' }));
    // Saved under the saver's own number, at the server's time.
    await assertFails(save(P.sup1, 't1', d, { markedBy: P.sup3 }));
    await assertFails(save(P.sup1, 't1', d, { updatedAt: new Date() }));
    // The team must exist (the director too).
    await assertFails(save(P.ceo1, 'nope', d));
  });

  test('every member reads all sheets; nobody deletes them', async () => {
    const { collection, getDocs, query, where } = await import(
      'firebase/firestore'
    );
    for (const uid of [P.sup1, P.sup3, P.ceo1]) {
      await assertSucceeds(
        getDocs(
          query(
            collection(as(uid), 'companies', 'c1', 'attendance'),
            where('date', '>=', dayKey(-31)),
            where('date', '<=', dayKey()),
          ),
        ),
      );
    }
    await assertFails(deleteDoc(sheetRef(as(P.sup3), 't3', dayKey())));
    await assertFails(deleteDoc(sheetRef(as(P.ceo1), 't3', dayKey())));
  });

  describe('the first supervisor to save owns the day (Phase 20)', () => {
    beforeEach(() =>
      seed(async (db) => {
        // sup3 shares Sales (t1) with sup1.
        await updateDoc(doc(db, 'users', P.sup3), { teamIds: ['t1', 't3'] });
      }),
    );

    test("another supervisor can't change it; the owner and the director can", async () => {
      const d = dayKey();
      await assertSucceeds(save(P.sup1, 't1', d));
      // sup3 saves sup1's day: refused, as themselves or keeping sup1.
      await assertFails(save(P.sup3, 't1', d));
      await assertFails(save(P.sup3, 't1', d, { ownedBy: P.sup1 }));
      // The owner saves again, keeping the owner.
      await assertSucceeds(save(P.sup1, 't1', d, { entries: {} }));
      // Their name can't be swapped for someone else's.
      await assertFails(save(P.sup1, 't1', d, { ownedByName: 'Other supervisor' }));
      // The director corrects it, keeping the owner, and can't change it.
      await assertSucceeds(save(P.ceo1, 't1', d, { ownedBy: P.sup1 }));
      await assertFails(save(P.ceo1, 't1', d));
      await assertFails(save(P.ceo1, 't1', d, { ownedBy: P.ceo1 }));
      // Still sup1's.
      await assertFails(save(P.sup3, 't1', d, { ownedBy: P.sup1 }));
      await assertSucceeds(save(P.sup1, 't1', d));
    });

    test('a new sheet must name the supervisor saving it as owner', async () => {
      const d = dayKey(-1);
      await assertFails(save(P.sup1, 't1', d, { ownedBy: P.sup3 }));
      // With their own name only.
      await assertFails(save(P.sup1, 't1', d, { ownedByName: 'Other supervisor' }));
      await assertSucceeds(save(P.sup3, 't3', dayKey(-1), { ownedByName: 'Other supervisor' }));
      await assertSucceeds(save(P.sup1, 't1', d));
    });

    test("the owner's name stays with the sheet", async () => {
      const d = dayKey(-3);
      await assertSucceeds(save(P.sup3, 't1', d, { ownedByName: 'Other supervisor' }));
      // The director keeps it as it is.
      await assertSucceeds(save(P.ceo1, 't1', d, { ownedBy: P.sup3, ownedByName: 'Other supervisor' }));
      await assertFails(save(P.ceo1, 't1', d, { ownedBy: P.sup3 }));
      // A director's first save carries no name.
      await assertFails(save(P.ceo1, 't1', dayKey(-4), { ownedByName: 'x' }));
    });

    test('the 1.1.0 app (no owner) still saves an unowned sheet, never an owned one', async () => {
      const d = dayKey(-1);
      const { ownedBy, ...noOwner } = sheet(P.sup1, 't1', d);
      await assertSucceeds(setDoc(sheetRef(as(P.sup1), 't1', d), noOwner));
      // Still unowned: the new app's save takes it.
      await assertSucceeds(save(P.sup3, 't1', d));
      // Now owned by sup3: an old app's save drops the owner, refused.
      await assertFails(setDoc(sheetRef(as(P.sup1), 't1', d), noOwner));
      const { ownedBy: _, ...sup3NoOwner } = sheet(P.sup3, 't1', d);
      await assertFails(setDoc(sheetRef(as(P.sup3), 't1', d), sup3NoOwner));
    });

    test("the director's sheet, or an old one, goes to the next supervisor", async () => {
      const d = dayKey(-2);
      // The director saves first: no owner.
      await assertSucceeds(save(P.ceo1, 't1', d));
      await assertFails(save(P.sup3, 't1', d, { ownedBy: P.sup1 }));
      await assertSucceeds(save(P.sup3, 't1', d));
      await assertFails(save(P.sup1, 't1', d));
      // A sheet from before Phase 20 (no owner, as seeded for t3).
      await assertSucceeds(save(P.sup3, 't3', dayKey()));
      await assertFails(save(P.sup1, 't3', dayKey()));
    });

    test("a designation with 'attendance.others' changes others' days", async () => {
      const d = dayKey();
      await assertSucceeds(save(P.sup1, 't1', d));
      await seed(async (db) => {
        await setDoc(doc(db, 'companies', 'c1', 'designations', 'lead'), {
          name: 'Lead supervisor',
          access: 'supervisor',
          perms: ['attendance.others'],
        });
        await updateDoc(doc(db, 'users', P.sup3), {
          designationId: 'lead',
          perms: ['attendance.others'],
        });
      });
      // Keeping the owner; never taking it.
      await assertFails(save(P.sup3, 't1', d));
      await assertSucceeds(save(P.sup3, 't1', d, { ownedBy: P.sup1 }));
      // Only within their own teams and edit window, as before.
      await assertFails(save(P.sup3, 't1', dayKey(-20), { ownedBy: P.sup1 }));
    });
  });

  test('deactivated supervisors and other firms are kept out', async () => {
    const d = dayKey();
    await assertFails(save(P.gone1, 't1', d));
    await assertFails(getDoc(sheetRef(as(P.gone1), 't3', d)));
    await assertFails(getDoc(sheetRef(as(P.ceo2), 't3', d)));
    await assertFails(getDoc(sheetRef(as(P.sup2), 't3', d)));
    await assertFails(save(P.ceo2, 't1', d));
  });
});

// A whole firm going through the app's real flow, with the same fields the
// app writes (lib/core/data/*_repository.dart, firebase_auth_service.dart).
describe('sample firm, end to end', () => {
  const dayKey = (offset = 0) =>
    new Date(Date.now() + offset * 86400000).toISOString().slice(0, 10);
  const monthKey = () => dayKey().slice(0, 7);

  const firm = 'firm1';
  const at = (db, ...path) => doc(db, 'companies', firm, ...path);

  /** The app's addEmployee: check the Emp ID is free, add, put on the list. */
  const addEmployee = (db, empId, name, teamId, list) =>
    runTransaction(db, async (tx) => {
      const ref = at(db, 'employees', empId);
      if ((await tx.get(ref)).exists()) throw new Error('taken');
      tx.set(ref, {
        empId,
        name,
        designation: 'Karigar',
        active: true,
        createdAt: serverTimestamp(),
      });
      tx.set(at(db, 'rosters', `${teamId}_${monthKey()}`), {
        teamId,
        month: monthKey(),
        empIds: [...list, empId],
        updatedAt: serverTimestamp(),
      });
    });

  /** The app's saveAttendance: the first supervisor to save owns the day. */
  const saveDay = (db, uid, teamId, date, entries) =>
    runTransaction(db, async (tx) => {
      const ref = at(db, 'attendance', `${teamId}_${date}`);
      const before = await tx.get(ref).catch(() => null);
      const owner =
        before?.data()?.ownedBy ?? (uid === P.owner ? null : uid);
      tx.set(ref, {
        teamId,
        date,
        entries,
        markedBy: uid,
        ...(owner ? { ownedBy: owner } : {}),
        updatedAt: serverTimestamp(),
      });
    });

  const present = (inTime, outTime, minutes, late = false) => ({
    status: 'present',
    inTime,
    outTime,
    minutes,
    late,
  });

  /** The Reports query: every sheet in a date range. */
  const report = (db, from, to) =>
    getDocs(
      query(
        collection(db, 'companies', firm, 'attendance'),
        where('date', '>=', from),
        where('date', '<=', to),
      ),
    );

  test('sign up, set up, mark a week, report, then a supervisor leaves', async () => {
    // 1. The director signs up and creates the firm.
    const owner = as(P.owner);
    await assertSucceeds(signUpBatch(owner, P.owner, firm).commit());

    // 2. A Supervisor designation, teams and two supervisors.
    await assertSucceeds(
      setDoc(at(owner, 'designations', 'supervisor'), {
        name: 'Supervisor',
        access: 'supervisor',
        perms: [],
      }),
    );
    for (const [id, name] of [['cut', 'Cutting'], ['sew', 'Stitching']]) {
      await assertSucceeds(
        setDoc(at(owner, 'teams', id), { name, createdAt: serverTimestamp() }),
      );
    }
    for (const [uid, username, teamIds] of [
      [P['m-ravi'], 'ravi', ['cut']],
      [P['m-sita'], 'sita', ['sew']],
    ]) {
      await assertSucceeds(
        setDoc(doc(owner, 'users', uid), {
          companyId: firm,
          role: 'supervisor',
          name: username,
          phone: uid,
          teamIds,
          active: true,
          createdAt: serverTimestamp(),
          designationId: 'supervisor',
        }),
      );
    }

    // 3. The director adds the staff to each team; supervisors can't.
    const ravi = as(P['m-ravi']);
    const sita = as(P['m-sita']);
    await assertSucceeds(getDoc(doc(ravi, 'users', P['m-ravi'])));
    await assertSucceeds(getDoc(at(ravi)));
    await assert.rejects(addEmployee(ravi, 'E101', 'Asha', 'cut', []));
    await assertSucceeds(addEmployee(owner, 'E101', 'Asha', 'cut', []));
    await assertSucceeds(addEmployee(owner, 'E102', 'Bilal', 'cut', ['E101']));
    await assertSucceeds(addEmployee(owner, 'E201', 'Chitra', 'sew', []));
    // An Emp ID can't be taken twice, even in another team.
    await assert.rejects(addEmployee(owner, 'E101', 'Someone', 'sew', ['E201']));
    // Ravi can't edit Sita's list.
    await assertFails(
      setDoc(at(ravi, 'rosters', `sew_${monthKey()}`), {
        teamId: 'sew',
        month: monthKey(),
        empIds: ['E201', 'E102'],
        updatedAt: serverTimestamp(),
      }),
    );

    // 4. A week of attendance. Bilal is lent to Stitching on one day.
    for (let offset = -6; offset <= 0; offset++) {
      const date = dayKey(offset);
      const lent = offset === -2;
      await assertSucceeds(
        saveDay(ravi, P['m-ravi'], 'cut', date, {
          E101: present('09:30', '18:30', 540),
          E102: lent
            ? { status: 'absent', workingIn: 'sew' }
            : present('09:50', '14:00', 250, true),
        }),
      );
      await assertSucceeds(
        saveDay(sita, P['m-sita'], 'sew', date, {
          E201: offset === -3 ? { status: 'leave' } : present('09:30', '18:00', 510),
          ...(lent ? { E102: { ...present('09:30', '18:30', 540), guest: true } } : {}),
        }),
      );
    }
    // Phase 16: Sita borrows Ravi's E101 for some hours (4 to 7 PM) while he
    // stays on Cutting's sheet. The app keeps the times apart; the rules
    // accept the entry like any other.
    await assertSucceeds(
      saveDay(sita, P['m-sita'], 'sew', dayKey(), {
        E201: present('09:30', '18:00', 510),
        E101: { ...present('16:00', '19:00', 180), guest: true, forHours: true },
      }),
    );
    await assertSucceeds(
      saveDay(ravi, P['m-ravi'], 'cut', dayKey(), {
        E101: present('09:00', '15:00', 300),
        E102: present('09:50', '14:00', 250, true),
      }),
    );
    // Nobody marks another team's day, or one outside the edit window.
    await assertFails(saveDay(ravi, P['m-ravi'], 'sew', dayKey(), {}));
    await assertFails(saveDay(ravi, P['m-ravi'], 'cut', dayKey(-20), {}));

    // 5. The director's report sees every sheet; the director corrects an old day.
    const week = await assertSucceeds(report(owner, dayKey(-6), dayKey()));
    assert.equal(week.size, 14);
    await assertSucceeds(
      saveDay(owner, P.owner, 'cut', dayKey(-20), { E101: { status: 'leave' } }),
    );
    // A supervisor sees the other team's sheets too (for lent staff).
    await assertSucceeds(report(sita, dayKey(-6), dayKey()));

    // 6. The director changes settings the way the Settings screen does.
    await assertSucceeds(
      updateDoc(at(owner), {
        name: 'Shree Garments',
        settings: { ...settings, lateAfter: '10:00', supervisorEditDays: 3 },
      }),
    );
    // Now day -5 is outside Ravi's window.
    await assertFails(saveDay(ravi, P['m-ravi'], 'cut', dayKey(-5), {}));
    await assertSucceeds(
      saveDay(ravi, P['m-ravi'], 'cut', dayKey(-1), { E101: present('09:30', '18:30', 540) }),
    );

    // 7. Ravi leaves: the director deactivates him and gives Cutting to Sita.
    await assertSucceeds(
      updateDoc(doc(owner, 'users', P['m-ravi']), { name: 'ravi', teamIds: [], active: false }),
    );
    await assertSucceeds(
      updateDoc(doc(owner, 'users', P['m-sita']), {
        name: 'sita',
        teamIds: ['sew', 'cut'],
        active: true,
      }),
    );
    await assertFails(saveDay(ravi, P['m-ravi'], 'cut', dayKey(), {}));
    await assertFails(report(ravi, dayKey(-6), dayKey()));
    // Ravi saved today's Cutting first, so it stays his (Phase 20): the
    // director corrects it. Tomorrow's is Sita's to save.
    await assertFails(
      saveDay(sita, P['m-sita'], 'cut', dayKey(), { E101: present('09:30', '18:30', 540) }),
    );
    await assertSucceeds(
      saveDay(owner, P.owner, 'cut', dayKey(), { E101: present('09:30', '18:30', 540) }),
    );
    // His past sheets stay, for the monthly report.
    await assertFails(deleteDoc(at(owner, 'attendance', `cut_${dayKey(-6)}`)));

    // 8. Another firm sees none of it.
    const rival = as(P.rival);
    await assertSucceeds(
      signUpBatch(rival, P.rival, 'firm2').commit(),
    );
    await assertFails(report(rival, dayKey(-6), dayKey()));
    await assertFails(getDocs(collection(rival, 'companies', firm, 'employees')));
    await assertFails(getDoc(doc(rival, 'users', P['m-sita'])));
    await assertFails(
      setDoc(at(rival, 'teams', 'x'), { name: 'Mine', createdAt: serverTimestamp() }),
    );
  });
});

describe('photos (Phase 9)', () => {
  const photo = (size = 20 * 1024) => Bytes.fromUint8Array(new Uint8Array(size));
  const empRef = (db) => doc(db, 'companies', 'c1', 'employees', 'E1');
  const userRef = (db, phone) => doc(db, 'users', phone);

  beforeEach(async () => {
    await seedCompany();
    await seed(async (db) => {
      await setDoc(doc(db, 'companies', 'c1', 'employees', 'E1'), {
        empId: 'E1',
        name: 'Asha',
        designation: '',
        active: true,
      });
    });
  });

  test('the director adds, changes and removes an employee photo', async () => {
    const db = as(P.ceo1);
    await assertSucceeds(updateDoc(empRef(db), { photo: photo() }));
    await assertSucceeds(updateDoc(empRef(db), { photo: deleteField() }));
    // A new employee may come with one.
    await assertSucceeds(
      setDoc(doc(db, 'companies', 'c1', 'employees', 'E2'), {
        empId: 'E2',
        name: 'Bala',
        designation: '',
        active: true,
        createdAt: serverTimestamp(),
        photo: photo(),
      }),
    );
  });

  test('employee photos must be small images, set by the director only', async () => {
    await assertFails(updateDoc(empRef(as(P.ceo1)), { photo: photo(101 * 1024) }));
    await assertFails(updateDoc(empRef(as(P.ceo1)), { photo: 'data:image/jpeg' }));
    await assertFails(updateDoc(empRef(as(P.sup1)), { photo: photo() }));
    await assertFails(updateDoc(empRef(as(P.ceo2)), { photo: photo() }));
  });

  test('a supervisor changes their own photo, and nothing else', async () => {
    const db = as(P.sup1);
    await assertSucceeds(updateDoc(userRef(db, P.sup1), { photo: photo() }));
    await assertSucceeds(updateDoc(userRef(db, P.sup1), { photo: deleteField() }));
    await assertFails(
      updateDoc(userRef(db, P.sup1), { photo: photo(), name: 'Boss' }),
    );
    await assertFails(updateDoc(userRef(db, P.sup1), { teamIds: ['t1'] }));
    await assertFails(updateDoc(userRef(db, P.sup1), { photo: photo(101 * 1024) }));
    // Not someone else's.
    await assertFails(updateDoc(userRef(db, P.ceo1), { photo: photo() }));
    // Not once deactivated.
    await assertFails(
      updateDoc(userRef(as(P.gone1), P.gone1), { photo: photo() }),
    );
  });

  test('the director sets their own and their staff photos', async () => {
    const db = as(P.ceo1);
    await assertSucceeds(updateDoc(userRef(db, P.ceo1), { photo: photo() }));
    await assertSucceeds(updateDoc(userRef(db, P.sup1), { photo: photo() }));
    // Not another firm's staff.
    await assertFails(updateDoc(userRef(db, P.sup2), { photo: photo() }));
  });
});

describe('daily rates (Phase 9)', () => {
  const rateRef = (db, empId = 'E1', companyId = 'c1') =>
    doc(db, 'companies', companyId, 'rates', empId);
  const rate = (value) => ({ rate: value, updatedAt: serverTimestamp() });

  beforeEach(async () => {
    await seedCompany();
    await seed(async (db) => {
      await setDoc(doc(db, 'users', P.acc1), {
        companyId: 'c1',
        role: 'accountant',
        name: 'Accountant',
        phone: P.acc1,
        teamIds: [],
        active: true,
      });
      await setDoc(doc(db, 'companies', 'c1', 'employees', 'E1'), {
        empId: 'E1',
        name: 'Asha',
        designation: '',
        active: true,
      });
      await setDoc(doc(db, 'companies', 'c1', 'rates', 'E1'), { rate: 500 });
    });
  });

  test('the director sets, changes and removes a daily rate', async () => {
    const db = as(P.ceo1);
    await assertSucceeds(setDoc(rateRef(db), rate(550)));
    await assertSucceeds(setDoc(rateRef(db), rate(612.5)));
    await assertSucceeds(deleteDoc(rateRef(db)));
  });

  test('a rate is a positive number, for an existing employee', async () => {
    const db = as(P.ceo1);
    await assertFails(setDoc(rateRef(db), rate(0)));
    await assertFails(setDoc(rateRef(db), rate(-5)));
    await assertFails(setDoc(rateRef(db), rate('550')));
    await assertFails(setDoc(rateRef(db), rate(100001)));
    await assertFails(setDoc(rateRef(db), { rate: 550 }));
    await assertFails(setDoc(rateRef(db), { ...rate(550), note: 'x' }));
    await assertFails(setDoc(rateRef(db, 'NOBODY'), rate(550)));
  });

  test('everyone in the firm reads rates (Phase 10), no other firm', async () => {
    await assertSucceeds(getDoc(rateRef(as(P.ceo1))));
    await assertSucceeds(getDocs(collection(as(P.acc1), 'companies', 'c1', 'rates')));
    await assertSucceeds(getDoc(rateRef(as(P.sup1))));
    await assertSucceeds(getDocs(collection(as(P.sup1), 'companies', 'c1', 'rates')));
    // Not another firm's, nor someone deactivated.
    await assertFails(getDoc(rateRef(as(P.ceo2))));
    await assertFails(getDoc(rateRef(as(P.gone1))));
  });

  test('only the director changes rates', async () => {
    await assertFails(setDoc(rateRef(as(P.acc1)), rate(900)));
    await assertFails(deleteDoc(rateRef(as(P.acc1))));
    await assertFails(setDoc(rateRef(as(P.sup1)), rate(900)));
    await assertFails(deleteDoc(rateRef(as(P.sup1))));
    await assertFails(setDoc(rateRef(as(P.ceo2)), rate(900)));
    await assertFails(setDoc(rateRef(as(P.gone1)), rate(900)));
  });
});

describe('designations and director access (Phase 9)', () => {
  const desRef = (db, id = 'hr', companyId = 'c1') =>
    doc(db, 'companies', companyId, 'designations', id);
  const designation = (extra = {}) => ({
    name: 'HR',
    access: 'accountant',
    canSeePay: false,
    ...extra,
  });
  const person = (phone, role, extra = {}) => ({
    companyId: 'c1',
    role,
    name: 'Someone',
    phone,
    teamIds: [],
    active: true,
    designationId: role,
    ...extra,
  });

  beforeEach(async () => {
    await seedCompany();
    await seed(async (db) => {
      // P.owner has "Same as director" in c1; acc1 is view only.
      await setDoc(doc(db, 'users', P.owner), person(P.owner, 'director'));
      await setDoc(doc(db, 'users', P.acc1), person(P.acc1, 'accountant'));
      await setDoc(doc(db, 'companies', 'c1', 'employees', 'E1'), {
        empId: 'E1',
        name: 'Asha',
        designation: '',
        active: true,
      });
      await setDoc(doc(db, 'companies', 'c1', 'rates', 'E1'), { rate: 500 });
      await setDoc(desRef(db, 'supervisor'), designation({ name: 'Supervisor', access: 'supervisor' }));
    });
  });

  test('director access adds, changes and deletes designations', async () => {
    for (const phone of [P.ceo1, P.owner]) {
      const db = as(phone);
      await assertSucceeds(setDoc(desRef(db), designation()));
      await assertSucceeds(updateDoc(desRef(db), { name: 'Human resources', canSeePay: true }));
      await assertSucceeds(deleteDoc(desRef(db)));
    }
  });

  test('a designation has a name, a known access and the pay switch', async () => {
    const db = as(P.ceo1);
    await assertFails(setDoc(desRef(db), designation({ name: ' ' })));
    await assertFails(setDoc(desRef(db), designation({ name: 'x'.repeat(41) })));
    await assertFails(setDoc(desRef(db), designation({ access: 'owner' })));
    await assertFails(setDoc(desRef(db), designation({ canSeePay: 'yes' })));
    await assertFails(setDoc(desRef(db), { ...designation(), note: 'x' }));
  });

  test('everyone in the firm reads designations; only director access writes', async () => {
    await assertSucceeds(getDoc(desRef(as(P.sup1), 'supervisor')));
    await assertSucceeds(getDoc(desRef(as(P.acc1), 'supervisor')));
    await assertFails(getDoc(desRef(as(P.ceo2), 'supervisor')));
    await assertFails(setDoc(desRef(as(P.sup1)), designation()));
    await assertFails(setDoc(desRef(as(P.acc1)), designation()));
    await assertFails(deleteDoc(desRef(as(P.acc1), 'supervisor')));
    await assertFails(setDoc(desRef(as(P.ceo2), 'hr', 'c1'), designation()));
  });

  test('director access does what the director does', async () => {
    const db = as(P.owner);
    await assertSucceeds(
      setDoc(doc(db, 'users', P.newsup), {
        ...person(P.newsup, 'supervisor'),
        teamIds: ['t1'],
        createdAt: serverTimestamp(),
      }),
    );
    await assertSucceeds(updateDoc(doc(db, 'users', P.sup1), { active: false }));
    await assertSucceeds(
      setDoc(doc(db, 'companies', 'c1', 'rates', 'E1'), {
        rate: 600,
        updatedAt: serverTimestamp(),
      }),
    );
    await assertSucceeds(updateDoc(doc(db, 'companies', 'c1'), { name: 'Acme Ltd' }));
    await assertSucceeds(getDoc(doc(db, 'companies', 'c1', 'rates', 'E1')));
  });

  test("nobody can change the director who set up the company", async () => {
    const db = as(P.owner);
    const ownerRef = doc(db, 'users', P.ceo1);
    await assertFails(updateDoc(ownerRef, { active: false }));
    await assertFails(updateDoc(ownerRef, { role: 'accountant', designationId: 'hr' }));
    await assertFails(updateDoc(ownerRef, { name: 'Someone else' }));
    await assertFails(updateDoc(ownerRef, { canSeePay: false }));
    await assertFails(deleteDoc(ownerRef));
    // Or take the company from them, or delete it.
    await assertFails(updateDoc(doc(db, 'companies', 'c1'), { createdBy: P.owner }));
    await assertFails(deleteDoc(doc(db, 'companies', 'c1')));
    // The director who set it up can change the others.
    await assertSucceeds(
      updateDoc(doc(as(P.ceo1), 'users', P.owner), { active: false }),
    );
    // Once deactivated, director access is gone.
    await assertFails(setDoc(desRef(as(P.owner)), designation()));
  });

  test('changing a designation moves everyone with it in one batch', async () => {
    const db = as(P.ceo1);
    const batch = writeBatch(db);
    batch.update(desRef(db, 'supervisor'), { access: 'accountant', perms: SEE_ONLY });
    for (const phone of [P.sup1, P.gone1]) {
      batch.update(doc(db, 'users', phone), {
        role: 'accountant',
        teamIds: [],
        perms: SEE_ONLY,
        canSeePay: deleteField(),
        designationId: 'supervisor',
      });
    }
    await assertSucceeds(batch.commit());
  });

  test("a profile's access must be its designation's", async () => {
    const db = as(P.ceo1);
    // The designation still says Supervisor.
    await assertFails(
      updateDoc(doc(db, 'users', P.sup1), {
        role: 'accountant',
        perms: SEE_ONLY,
        designationId: 'supervisor',
      }),
    );
    // Rights the designation doesn't give.
    await assertFails(
      updateDoc(doc(db, 'users', P.acc1), {
        designationId: 'accountant',
        perms: [...SEE_ONLY, 'employees.edit'],
      }),
    );
    await assertSucceeds(
      updateDoc(doc(db, 'users', P.acc1), {
        designationId: 'accountant',
        perms: SEE_ONLY,
      }),
    );
  });
});

describe('deleting people, employees and the company (Phase 9)', () => {
  const deletedRef = (db, phone, companyId = 'c1') =>
    doc(db, 'companies', companyId, 'deletedPeople', phone);
  const at = (db, ...path) => doc(db, 'companies', 'c1', ...path);

  /** What the app writes to delete someone: the record, then the profile. */
  const deletePerson = (db, phone, companyId = 'c1') =>
    writeBatch(db)
      .set(deletedRef(db, phone, companyId), {
        name: 'Someone',
        phone,
        deletedAt: serverTimestamp(),
      })
      .delete(doc(db, 'users', phone));

  beforeEach(async () => {
    await seedCompany();
    await seed(async (db) => {
      // P.owner has "Same as director" in c1; acc1 is view only.
      const person = (phone, role) => ({
        companyId: 'c1',
        role,
        name: 'Someone',
        phone,
        teamIds: [],
        active: true,
        designationId: role,
      });
      await setDoc(doc(db, 'users', P.owner), person(P.owner, 'director'));
      await setDoc(doc(db, 'users', P.acc1), person(P.acc1, 'accountant'));
      await setDoc(at(db, 'employees', 'E1'), {
        empId: 'E1',
        name: 'Asha',
        designation: '',
        active: true,
      });
      await setDoc(at(db, 'rates', 'E1'), { rate: 500 });
      await setDoc(at(db, 'designations', 'supervisor'), {
        name: 'Supervisor',
        access: 'supervisor',
        canSeePay: false,
      });
      await setDoc(at(db, 'rosters', 't1_2026-11'), {
        teamId: 't1',
        month: '2026-11',
        empIds: ['E1'],
      });
      await setDoc(at(db, 'attendance', 't1_2026-11-02'), {
        teamId: 't1',
        date: '2026-11-02',
        entries: {},
        markedBy: P.sup1,
      });
    });
  });

  test('director access deletes someone, keeping their name', async () => {
    for (const director of [P.ceo1, P.owner]) {
      await seed((db) =>
        setDoc(doc(db, 'users', P.sup3), {
          companyId: 'c1',
          role: 'supervisor',
          name: 'Ravi',
          phone: P.sup3,
          teamIds: [],
          active: true,
        }),
      );
      await assertSucceeds(deletePerson(as(director), P.sup3).commit());
    }
    // Everyone in the company sees who they were; other firms don't.
    await assertSucceeds(getDoc(deletedRef(as(P.sup1), P.sup3)));
    await assertSucceeds(getDoc(deletedRef(as(P.acc1), P.sup3)));
    await assertFails(getDoc(deletedRef(as(P.ceo2), P.sup3)));
    // The number is free: another company can add it.
    await assertSucceeds(
      setDoc(doc(as(P.ceo2), 'users', P.sup3), {
        companyId: 'c2',
        role: 'supervisor',
        name: 'Ravi',
        phone: P.sup3,
        teamIds: [],
        active: true,
        designationId: 'supervisor',
        createdAt: serverTimestamp(),
      }),
    );
  });

  test('deleting someone needs the record of who they were', async () => {
    await assertFails(deleteDoc(doc(as(P.ceo1), 'users', P.sup1)));
    // A record alone, with the profile kept, is fine (nothing is lost).
    await assertSucceeds(
      setDoc(deletedRef(as(P.ceo1), P.sup1), {
        name: 'Someone',
        phone: P.sup1,
        deletedAt: serverTimestamp(),
      }),
    );
    // But it must be a proper record.
    await assertFails(
      setDoc(deletedRef(as(P.ceo1), P.sup1), {
        name: 'Someone',
        phone: P.sup2,
        deletedAt: serverTimestamp(),
      }),
    );
  });

  test('only director access deletes, and not the owner or themselves', async () => {
    await assertFails(deletePerson(as(P.sup1), P.gone1).commit());
    await assertFails(deletePerson(as(P.acc1), P.sup1).commit());
    await assertFails(
      setDoc(deletedRef(as(P.acc1), P.sup1), {
        name: 'X',
        phone: P.sup1,
        deletedAt: serverTimestamp(),
      }),
    );
    // Not the director who set up the company, not yourself.
    await assertFails(deletePerson(as(P.owner), P.ceo1).commit());
    await assertFails(deletePerson(as(P.owner), P.owner).commit());
    await assertFails(deletePerson(as(P.ceo1), P.ceo1).commit());
    // Not someone in another company, whichever company keeps the record.
    await assertFails(deletePerson(as(P.ceo1), P.sup2).commit());
    await assertFails(deletePerson(as(P.ceo1), P.sup2, 'c2').commit());
    // A deactivated director can't either.
    await seed((db) => updateDoc(doc(db, 'users', P.owner), { active: false }));
    await assertFails(deletePerson(as(P.owner), P.sup1).commit());
  });

  test('adding the number back removes the record', async () => {
    const db = as(P.ceo1);
    await assertSucceeds(deletePerson(db, P.sup1).commit());
    await assertSucceeds(
      writeBatch(db)
        .set(doc(db, 'users', P.sup1), {
          companyId: 'c1',
          role: 'supervisor',
          name: 'Someone',
          phone: P.sup1,
          teamIds: [],
          active: true,
          designationId: 'supervisor',
          createdAt: serverTimestamp(),
        })
        .delete(deletedRef(db, P.sup1))
        .commit(),
    );
    await assertFails(deleteDoc(deletedRef(as(P.sup1), P.sup1)));
  });

  test('director access marks an employee deleted and restores them', async () => {
    const ref = at(as(P.owner), 'employees', 'E1');
    // Deleted means inactive too.
    await assertFails(updateDoc(ref, { deleted: true }));
    await assertFails(updateDoc(ref, { deleted: 'yes', active: false }));
    // Not without a note for the director.
    await assertFails(updateDoc(ref, { deleted: true, active: false }));
    await assertSucceeds(
      turnOff(as(P.owner), P.owner, 'E1', { deleted: true, active: false }),
    );
    await assertFails(updateDoc(ref, { active: true }));
    await assertSucceeds(updateDoc(ref, { deleted: false, active: true }));
    // Others can't; and the record itself is never removed.
    await assertFails(
      updateDoc(at(as(P.sup1), 'employees', 'E1'), { deleted: true, active: false }),
    );
    await assertFails(deleteDoc(ref));
  });

  test('deleting the company: closing first, then everything', async () => {
    const db = as(P.owner);
    const everything = [
      at(db, 'attendance', 't1_2026-11-02'),
      at(db, 'rosters', 't1_2026-11'),
      at(db, 'rates', 'E1'),
      at(db, 'employees', 'E1'),
      at(db, 'teams', 't1'),
      at(db, 'designations', 'supervisor'),
    ];
    // Records that are never deleted stay until the company is closing.
    for (const ref of everything.slice(0, 2)) await assertFails(deleteDoc(ref));
    await assertFails(deleteDoc(at(db, 'employees', 'E1')));
    await assertFails(deleteDoc(doc(db, 'users', P.ceo1)));
    await assertFails(deleteDoc(doc(db, 'companies', 'c1')));

    // Only director access marks it closing.
    await assertFails(updateDoc(doc(as(P.sup1), 'companies', 'c1'), { closing: true }));
    await assertFails(updateDoc(doc(as(P.acc1), 'companies', 'c1'), { closing: true }));
    await assertFails(updateDoc(doc(db, 'companies', 'c1'), { closing: 'yes' }));
    await assertSucceeds(updateDoc(doc(db, 'companies', 'c1'), { closing: true }));

    // Even then, only director access deletes, and only this company.
    await assertFails(deleteDoc(at(as(P.sup1), 'attendance', 't1_2026-11-02')));
    await assertFails(deleteDoc(at(as(P.ceo2), 'attendance', 't1_2026-11-02')));
    await assertFails(deleteDoc(doc(as(P.ceo2), 'users', P.sup1)));
    // Nobody deletes their own profile while the company is there.
    await assertFails(deleteDoc(doc(as(P.sup1), 'users', P.sup1)));

    const batch = writeBatch(db);
    for (const ref of everything) batch.delete(ref);
    // Everyone else, the director who set it up too.
    for (const phone of [P.ceo1, P.sup1, P.gone1, P.acc1]) {
      batch.delete(doc(db, 'users', phone));
    }
    await assertSucceeds(batch.commit());
    // The company, then (as the app does, last) their own profile.
    await assertSucceeds(deleteDoc(doc(db, 'companies', 'c1')));
    await assertSucceeds(deleteDoc(doc(db, 'users', P.owner)));

    // The other firm is untouched, and the numbers are free.
    await assertSucceeds(getDoc(doc(as(P.ceo2), 'companies', 'c2')));
    await assertSucceeds(signUpBatch(as(P.owner), P.owner, 'newco').commit());
  });

  test('a big company is deleted in batches of 200', async () => {
    await seed(async (db) => {
      const batch = writeBatch(db);
      for (let i = 0; i < 200; i++) {
        batch.set(at(db, 'attendance', `t1_2025-01-${i}`), { teamId: 't1' });
      }
      await batch.commit();
    });
    const db = as(P.ceo1);
    await assertSucceeds(updateDoc(doc(db, 'companies', 'c1'), { closing: true }));
    const batch = writeBatch(db);
    for (let i = 0; i < 200; i++) {
      batch.delete(at(db, 'attendance', `t1_2025-01-${i}`));
    }
    await assertSucceeds(batch.commit());
  });
});

describe('custom access (Phase 10)', () => {
  /** The director's accountant: see everything, add and change workers and
   * their daily wage, deactivate them. */
  const ACCOUNTANT = [
    'attendance.see',
    'employees.see',
    'employees.edit',
    'employees.deactivate',
    'rates.edit',
    'teams.see',
    'people.see',
    'settings.see',
    'reports.see',
  ];
  const CLERK = ['attendance.see', 'attendance.edit'];
  const ADMIN = [
    'people.see',
    'people.edit',
    'people.deactivate',
    'people.delete',
    'teams.see',
    'teams.edit',
    'teams.delete',
    'settings.see',
    'settings.edit',
  ];
  const ph = { acct: P.acc1, clerk: P.new1, admin: P.rival, partner: P.owner };
  const c1 = (...path) => (db) => doc(db, 'companies', 'c1', ...path);
  const today = new Date().toISOString().slice(0, 10);
  const longAgo = '2025-01-15';

  beforeEach(async () => {
    await seedCompany();
    await seed(async (db) => {
      const des = (id, perms) =>
        setDoc(c1('designations', id)(db), { name: id, access: 'accountant', perms });
      await des('acct', ACCOUNTANT);
      await des('clerk', CLERK);
      await des('admin', ADMIN);
      const person = (phone, role, designationId, perms = []) =>
        setDoc(doc(db, 'users', phone), {
          companyId: 'c1',
          role,
          name: designationId,
          phone,
          teamIds: [],
          active: true,
          designationId,
          perms,
        });
      await person(ph.acct, 'accountant', 'acct', ACCOUNTANT);
      await person(ph.clerk, 'accountant', 'clerk', CLERK);
      await person(ph.admin, 'accountant', 'admin', ADMIN);
      await person(ph.partner, 'director', 'partner');
      await updateDoc(doc(db, 'users', P.sup1), { designationId: 'supervisor', teamIds: ['t1'] });
      await setDoc(c1('employees', 'E1')(db), {
        empId: 'E1',
        name: 'Asha',
        designation: '',
        active: true,
      });
    });
  });

  const newEmployee = (empId) => ({
    empId,
    name: 'Ravi',
    designation: 'Karigar',
    active: true,
    createdAt: serverTimestamp(),
  });
  const roster = (teamId = 't1') => ({
    teamId,
    month: today.slice(0, 7),
    empIds: ['E1', 'E2'],
    updatedAt: serverTimestamp(),
  });
  const sheet = (phone, date) => ({
    teamId: 't1',
    date,
    entries: { E1: { status: 'present', inTime: '09:30', outTime: '18:30', minutes: 540, late: false } },
    markedBy: phone,
    updatedAt: serverTimestamp(),
  });
  const rate = (value) => ({ rate: value, updatedAt: serverTimestamp() });

  test('the accountant adds and changes workers, their wage and lists, and deactivates them', async () => {
    const db = as(ph.acct);
    await assertSucceeds(setDoc(c1('employees', 'E2')(db), newEmployee('E2')));
    await assertSucceeds(setDoc(c1('rosters', `t1_${today.slice(0, 7)}`)(db), roster()));
    await assertSucceeds(updateDoc(c1('employees', 'E1')(db), { name: 'Asha Devi', designation: 'Helper' }));
    await assertSucceeds(setDoc(c1('rates', 'E1')(db), rate(650)));
    await assertSucceeds(turnOff(db, ph.acct, 'E1', { active: false }));
    await assertSucceeds(updateDoc(c1('employees', 'E1')(db), { active: true }));
  });

  test('Phase 17: a worker is added with no team, then put on a list', async () => {
    // The director and the Accountant set add a worker without writing any
    // team's list in the same save.
    await assertSucceeds(setDoc(c1('employees', 'E2')(as(P.ceo1)), newEmployee('E2')));
    await assertSucceeds(setDoc(c1('employees', 'E3')(as(ph.acct)), newEmployee('E3')));
    // Supervisors and view-only access still can't add workers.
    await assertFails(setDoc(c1('employees', 'E4')(as(P.sup1)), newEmployee('E4')));
    await assertFails(setDoc(c1('employees', 'E4')(as(ph.clerk)), newEmployee('E4')));
    // A supervisor finds them under No team and puts them on their own list.
    await assertSucceeds(setDoc(c1('rosters', `t1_${today.slice(0, 7)}`)(as(P.sup1)), roster()));
  });

  test("the accountant can't delete, mark attendance, or change teams, people or settings", async () => {
    const db = as(ph.acct);
    await assertFails(updateDoc(c1('employees', 'E1')(db), { active: false, deleted: true }));
    await assertFails(setDoc(c1('attendance', `t1_${today}`)(db), sheet(ph.acct, today)));
    await assertFails(setDoc(c1('teams', 't9')(db), { name: 'New', createdAt: serverTimestamp() }));
    await assertFails(deleteDoc(c1('teams', 't1')(db)));
    await assertFails(updateDoc(doc(db, 'users', P.sup1), { active: false }));
    await assertFails(updateDoc(doc(db, 'companies', 'c1'), { name: 'Mine now' }));
    await assertFails(setDoc(c1('designations', 'x')(db), { name: 'X', access: 'director', perms: [] }));
  });

  test('attendance rights mark and correct any team, any day; nothing else', async () => {
    const db = as(ph.clerk);
    await assertSucceeds(setDoc(c1('attendance', `t1_${today}`)(db), sheet(ph.clerk, today)));
    await assertSucceeds(setDoc(c1('attendance', `t1_${longAgo}`)(db), sheet(ph.clerk, longAgo)));
    await assertFails(setDoc(c1('employees', 'E2')(db), newEmployee('E2')));
    await assertFails(setDoc(c1('rates', 'E1')(db), rate(650)));
    await assertFails(setDoc(c1('rosters', `t1_${today.slice(0, 7)}`)(db), roster()));
  });

  test('people rights add and change people, but never director access', async () => {
    const db = as(ph.admin);
    const add = (phone, extra = {}) =>
      setDoc(doc(db, 'users', phone), {
        companyId: 'c1',
        role: 'supervisor',
        name: 'New one',
        phone,
        teamIds: ['t1'],
        active: true,
        createdAt: serverTimestamp(),
        designationId: 'supervisor',
        perms: [],
        ...extra,
      });
    await assertSucceeds(add(P.newsup));
    // Not with director access, or rights their designation doesn't give.
    await assertFails(add(P.new, { role: 'director', designationId: 'partner', teamIds: [] }));
    await assertFails(add(P.new, { role: 'accountant', designationId: 'acct', teamIds: [], perms: ADMIN }));
    await assertSucceeds(updateDoc(doc(db, 'users', P.sup1), { name: 'Sunil', teamIds: [] }));
    await assertSucceeds(updateDoc(doc(db, 'users', P.sup1), { active: false }));
    // Moving someone to another designation brings its rights.
    await assertSucceeds(
      updateDoc(doc(db, 'users', P.sup1), {
        role: 'accountant',
        designationId: 'clerk',
        perms: CLERK,
      }),
    );
    // Not the director, someone with director access, or themselves.
    await assertFails(updateDoc(doc(db, 'users', P.ceo1), { name: 'x' }));
    await assertFails(updateDoc(doc(db, 'users', ph.partner), { active: false }));
    await assertFails(
      updateDoc(doc(db, 'users', P.sup1), { role: 'director', designationId: 'partner', perms: [] }),
    );
    await assertFails(
      updateDoc(doc(db, 'users', ph.admin), { designationId: 'acct', perms: ACCOUNTANT }),
    );
    // Designations stay with director access.
    await assertFails(updateDoc(c1('designations', 'admin')(db), { perms: [...ADMIN, 'rates.edit'] }));
  });

  test('people rights delete someone, keeping their name; not director access', async () => {
    const db = as(ph.admin);
    const remove = (phone) => {
      const batch = writeBatch(db);
      batch.set(c1('deletedPeople', phone)(db), {
        name: 'Gone',
        phone,
        deletedAt: serverTimestamp(),
      });
      batch.delete(doc(db, 'users', phone));
      return batch.commit();
    };
    await assertSucceeds(remove(P.sup1));
    await assertFails(remove(ph.partner));
    await assertFails(remove(ph.admin));
    // Without the right.
    await assertFails(
      (() => {
        const other = as(ph.acct);
        const batch = writeBatch(other);
        batch.set(c1('deletedPeople', ph.clerk)(other), {
          name: 'Gone',
          phone: ph.clerk,
          deletedAt: serverTimestamp(),
        });
        batch.delete(doc(other, 'users', ph.clerk));
        return batch.commit();
      })(),
    );
  });

  test('teams and settings rights; deleting the company stays with director access', async () => {
    const db = as(ph.admin);
    await assertSucceeds(setDoc(c1('teams', 't9')(db), { name: 'New', createdAt: serverTimestamp() }));
    await assertSucceeds(updateDoc(c1('teams', 't9')(db), { name: 'Newer' }));
    // Deleting a team takes it off its supervisors.
    const batch = writeBatch(db);
    batch.delete(c1('teams', 't1')(db));
    batch.update(doc(db, 'users', P.sup1), { teamIds: [] });
    await assertSucceeds(batch.commit());
    await assertSucceeds(updateDoc(doc(db, 'companies', 'c1'), { name: 'Acme Ltd' }));
    await assertFails(updateDoc(doc(db, 'companies', 'c1'), { closing: true }));
  });

  test('without rights (and once deactivated) nothing can be changed', async () => {
    // A Custom profile from before Phase 10 has no perms: View only.
    await seed((db) =>
      setDoc(doc(db, 'users', P.newacc), {
        companyId: 'c1',
        role: 'accountant',
        name: 'Old accountant',
        phone: P.newacc,
        teamIds: [],
        active: true,
        designationId: 'accountant',
      }),
    );
    const old = as(P.newacc);
    await assertSucceeds(getDoc(c1('employees', 'E1')(old)));
    await assertFails(updateDoc(c1('employees', 'E1')(old), { name: 'x' }));
    await assertFails(setDoc(c1('rates', 'E1')(old), rate(650)));
    // Can't give itself rights.
    await assertFails(updateDoc(doc(old, 'users', P.newacc), { perms: ACCOUNTANT }));
    // Deactivated: rights gone.
    await seed((db) => updateDoc(doc(db, 'users', ph.acct), { active: false }));
    await assertFails(updateDoc(c1('employees', 'E1')(as(ph.acct)), { name: 'x' }));
  });

  test('a designation lists only known rights, and only for Custom access', async () => {
    const db = as(P.ceo1);
    await assertSucceeds(setDoc(c1('designations', 'hr')(db), { name: 'HR', access: 'accountant', perms: ['people.see'] }));
    await assertFails(setDoc(c1('designations', 'hr')(db), { name: 'HR', access: 'accountant', perms: ['everything'] }));
    await assertFails(setDoc(c1('designations', 'hr')(db), { name: 'HR', access: 'accountant', perms: 'people.see' }));
    await assertFails(setDoc(c1('designations', 'hr')(db), { name: 'HR', access: 'supervisor', perms: ['people.see'] }));
    // The Accountant designation's marker (2026-12-13): only true.
    await assertSucceeds(setDoc(c1('designations', 'accountant')(db), { name: 'Accountant', access: 'accountant', perms: ['people.see'], accountantSet: true }));
    await assertFails(setDoc(c1('designations', 'accountant')(db), { name: 'Accountant', access: 'accountant', perms: ['people.see'], accountantSet: false }));
    // Phase 20: Supervisor access can only have 'attendance.others'.
    await assertSucceeds(setDoc(c1('designations', 'lead')(db), { name: 'Lead', access: 'supervisor', perms: ['attendance.others'] }));
    await assertFails(setDoc(c1('designations', 'lead')(db), { name: 'Lead', access: 'supervisor', perms: ['attendance.others', 'attendance.edit'] }));
    await assertFails(setDoc(c1('designations', 'hr')(db), { name: 'HR', access: 'accountant', perms: ['attendance.others'] }));
    await assertFails(setDoc(c1('designations', 'p')(db), { name: 'P', access: 'director', perms: ['attendance.others'] }));
  });

  test("Phase 20: a supervisor's profile gets 'attendance.others' only from their designation", async () => {
    const db = as(P.ceo1);
    await seed((admin) =>
      setDoc(c1('designations', 'supervisor')(admin), { name: 'Supervisor', access: 'supervisor', perms: [] }),
    );
    await assertSucceeds(setDoc(c1('designations', 'lead')(db), { name: 'Lead', access: 'supervisor', perms: ['attendance.others'] }));
    await assertFails(updateDoc(doc(db, 'users', P.sup1), { designationId: 'supervisor', perms: ['attendance.others'] }));
    await assertSucceeds(updateDoc(doc(db, 'users', P.sup1), { designationId: 'lead', perms: ['attendance.others'] }));
    await assertFails(updateDoc(doc(db, 'users', P.sup1), { designationId: 'lead', perms: [] }));
  });
});

describe('worker phone and Aadhaar numbers (Phase 10)', () => {
  // A valid Aadhaar number (Verhoeff check digit), and another.
  const AADHAAR = '234123412346';
  const OTHER = '999941057058';
  const c1 = (...path) => (db) => doc(db, 'companies', 'c1', ...path);
  const emp = c1('employees', 'E1');
  const aadhaar = c1('aadhaar', 'E1');

  beforeEach(async () => {
    await seedCompany();
    await seed(async (db) => {
      await setDoc(c1('designations', 'acct')(db), {
        name: 'Accountant',
        access: 'accountant',
        perms: ['employees.see', 'employees.edit'],
      });
      await setDoc(doc(db, 'users', P.acc1), {
        companyId: 'c1',
        role: 'accountant',
        name: 'Accountant',
        phone: P.acc1,
        teamIds: [],
        active: true,
        designationId: 'acct',
        perms: ['employees.see', 'employees.edit'],
      });
      // Same as before Phase 10: See only.
      await setDoc(doc(db, 'users', P.newacc), {
        companyId: 'c1',
        role: 'accountant',
        name: 'Viewer',
        phone: P.newacc,
        teamIds: [],
        active: true,
        designationId: 'accountant',
      });
      await setDoc(emp(db), { empId: 'E1', name: 'Asha', designation: '', active: true });
    });
  });

  /** The batch setAadhaar writes. */
  const setAadhaar = (db, number, last4 = number.slice(8)) => {
    const batch = writeBatch(db);
    batch.set(aadhaar(db), { number, updatedAt: serverTimestamp() });
    batch.update(emp(db), { aadhaarLast4: last4 });
    return batch.commit();
  };
  const removeAadhaar = (db) => {
    const batch = writeBatch(db);
    batch.delete(aadhaar(db));
    batch.update(emp(db), { aadhaarLast4: deleteField() });
    return batch.commit();
  };

  test('those who edit workers save, read, change and remove the number', async () => {
    for (const phone of [P.ceo1, P.acc1]) {
      const db = as(phone);
      await assertSucceeds(setAadhaar(db, AADHAAR));
      await assertSucceeds(getDoc(aadhaar(db)));
      await assertSucceeds(setAadhaar(db, OTHER));
      await assertSucceeds(removeAadhaar(db));
    }
  });

  test('everyone else sees only the last 4 digits', async () => {
    await assertSucceeds(setAadhaar(as(P.ceo1), AADHAAR));
    for (const phone of [P.sup1, P.newacc]) {
      const db = as(phone);
      await assertFails(getDoc(aadhaar(db)));
      await assertFails(getDocs(collection(db, 'companies', 'c1', 'aadhaar')));
      const record = await getDoc(emp(db));
      assert.equal(record.data().aadhaarLast4, '2346');
      await assertFails(setAadhaar(db, OTHER));
    }
    await assertFails(getDoc(aadhaar(as(P.ceo2))));
  });

  test('the number and the last 4 digits always match', async () => {
    const db = as(P.ceo1);
    // 12 digits, not starting 0 or 1.
    await assertFails(setAadhaar(db, '12345678901'));
    await assertFails(setAadhaar(db, '134123412346'));
    await assertFails(setAadhaar(db, '2341 2341 2346'));
    // Last 4 digits that aren't the number's, or either one alone.
    await assertFails(setAadhaar(db, AADHAAR, '0000'));
    await assertFails(setDoc(aadhaar(db), { number: AADHAAR, updatedAt: serverTimestamp() }));
    await assertFails(updateDoc(emp(db), { aadhaarLast4: '2346' }));
    await assertSucceeds(setAadhaar(db, AADHAAR));
    await assertFails(deleteDoc(aadhaar(db)));
    await assertFails(updateDoc(emp(db), { aadhaarLast4: deleteField() }));
    // Not for an employee who doesn't exist.
    await assertFails(
      setDoc(c1('aadhaar', 'NOBODY')(db), { number: AADHAAR, updatedAt: serverTimestamp() }),
    );
  });

  test('a phone number is 10 digits, changed by those who edit workers', async () => {
    await assertSucceeds(updateDoc(emp(as(P.acc1)), { phone: '9876543210' }));
    await assertSucceeds(updateDoc(emp(as(P.ceo1)), { phone: deleteField() }));
    for (const bad of ['98765 43210', '+919876543210', '987654321', 9876543210]) {
      await assertFails(updateDoc(emp(as(P.ceo1)), { phone: bad }));
    }
    await assertFails(updateDoc(emp(as(P.sup1)), { phone: '9876543210' }));
    await assertFails(updateDoc(emp(as(P.newacc)), { phone: '9876543210' }));
    // Everyone reads it.
    await assertSucceeds(getDoc(emp(as(P.sup1))));
  });
});

describe("the director's notes (Phase 10)", () => {
  const c1 = (...path) => (db) => doc(db, 'companies', 'c1', ...path);
  const notes = (db) => collection(db, 'companies', 'c1', 'notes');

  beforeEach(async () => {
    await seedCompany();
    await seed(async (db) => {
      await setDoc(c1('designations', 'acct')(db), {
        name: 'Accountant',
        access: 'accountant',
        perms: ['employees.see', 'employees.deactivate'],
      });
      await setDoc(doc(db, 'users', P.acc1), {
        companyId: 'c1',
        role: 'accountant',
        name: 'Meena',
        phone: P.acc1,
        teamIds: [],
        active: true,
        designationId: 'acct',
        perms: ['employees.see', 'employees.deactivate'],
      });
      await setDoc(doc(db, 'users', P.owner), {
        companyId: 'c1',
        role: 'director',
        name: 'Partner',
        phone: P.owner,
        teamIds: [],
        active: true,
        designationId: 'partner',
      });
      await setDoc(c1('employees', 'E1')(db), { empId: 'E1', name: 'Asha', designation: '', active: true });
      await setDoc(c1('employees', 'E2')(db), { empId: 'E2', name: 'Ravi', designation: '', active: false });
    });
  });

  test('deactivating someone leaves a note that director access reads', async () => {
    await assertSucceeds(turnOff(as(P.acc1), P.acc1, 'E1', { active: false }));
    const read = await getDocs(notes(as(P.ceo1)));
    assert.equal(read.size, 1);
    const note = read.docs[0].data();
    assert.equal(note.empId, 'E1');
    assert.equal(note.byPhone, P.acc1);
    assert.equal(note.kind, 'deactivated');
    await assertSucceeds(getDocs(notes(as(P.owner))));
    // Not the accountant, supervisors or another firm.
    await assertFails(getDocs(notes(as(P.acc1))));
    await assertFails(getDocs(notes(as(P.sup1))));
    await assertFails(getDocs(notes(as(P.ceo2))));
  });

  test('no deactivation without its note, and no note without one', async () => {
    const db = as(P.acc1);
    await assertFails(updateDoc(c1('employees', 'E1')(db), { active: false }));
    // A note on its own, or for someone already inactive.
    await assertFails(
      setDoc(doc(notes(db)), {
        kind: 'deactivated',
        empId: 'E1',
        empName: 'Asha',
        byPhone: P.acc1,
        byName: 'Meena',
        at: serverTimestamp(),
      }),
    );
    await assertFails(turnOff(db, P.acc1, 'E2', { name: 'Ravi K' }));
    // In someone else's name, or the wrong kind.
    await assertFails(turnOff(db, P.ceo1, 'E1', { active: false }));
    const batch = writeBatch(db);
    const note = doc(notes(db));
    batch.set(note, {
      kind: 'deleted',
      empId: 'E1',
      empName: 'Asha',
      byPhone: P.acc1,
      byName: 'Meena',
      at: serverTimestamp(),
    });
    batch.update(c1('employees', 'E1')(db), { active: false, noteId: note.id });
    await assertFails(batch.commit());
  });

  test('notes are never changed or removed', async () => {
    await turnOff(as(P.ceo1), P.ceo1, 'E1', { active: false });
    const [note] = (await getDocs(notes(as(P.ceo1)))).docs;
    await assertFails(updateDoc(note.ref, { empName: 'x' }));
    await assertFails(deleteDoc(note.ref));
  });

  test('everyone records when they last opened Notes, on their own profile only', async () => {
    await assertSucceeds(
      updateDoc(doc(as(P.ceo1), 'users', P.ceo1), { notesSeenAt: serverTimestamp() }),
    );
    await assertFails(
      updateDoc(doc(as(P.ceo1), 'users', P.ceo1), { notesSeenAt: new Date(2030, 0, 1) }),
    );
    await assertFails(
      updateDoc(doc(as(P.acc1), 'users', P.ceo1), { notesSeenAt: serverTimestamp() }),
    );
  });
});

describe('phone notifications (Phase 10)', () => {
  beforeEach(seedCompany);

  test('you save and remove your own phone', async () => {
    const ref = doc(as(P.ceo1), 'devices', 'token-a');
    await assertSucceeds(setDoc(ref, { phone: P.ceo1, updatedAt: serverTimestamp() }));
    await assertSucceeds(deleteDoc(ref));
  });

  test('never under someone else\'s number, nor with other fields', async () => {
    await assertFails(
      setDoc(doc(as(P.sup1), 'devices', 'token-a'), {
        phone: P.ceo1,
        updatedAt: serverTimestamp(),
      }),
    );
    await assertFails(
      setDoc(doc(as(P.ceo1), 'devices', 'token-a'), {
        phone: P.ceo1,
        updatedAt: serverTimestamp(),
        companyId: 'c1',
      }),
    );
    await assertFails(
      setDoc(doc(env.unauthenticatedContext().firestore(), 'devices', 'token-a'), {
        phone: P.ceo1,
        updatedAt: serverTimestamp(),
      }),
    );
  });

  test('the next login on the phone takes it over; nobody reads them', async () => {
    await assertSucceeds(
      setDoc(doc(as(P.ceo1), 'devices', 'token-a'), {
        phone: P.ceo1,
        updatedAt: serverTimestamp(),
      }),
    );
    await assertFails(getDoc(doc(as(P.ceo1), 'devices', 'token-a')));
    await assertFails(deleteDoc(doc(as(P.sup1), 'devices', 'token-a')));
    await assertSucceeds(
      setDoc(doc(as(P.sup1), 'devices', 'token-a'), {
        phone: P.sup1,
        updatedAt: serverTimestamp(),
      }),
    );
    await assertFails(deleteDoc(doc(as(P.ceo1), 'devices', 'token-a')));
  });
});

describe("supervisors' own attendance (Phase 11)", () => {
  /** 'YYYY-MM-DD' for today (UTC, as the rules see it) plus [offset] days. */
  const dayKey = (offset = 0) =>
    new Date(Date.now() + offset * 86400000).toISOString().slice(0, 10);

  const here = { lat: 28.6139, lng: 77.209, accuracy: 12 };

  /** A supervisor day for [phone] on [date], saved by [by]. */
  /** [entry] overrides the defaults; undefined leaves a field out. */
  const day = (phone, date, by, entry = {}) => ({
    phone,
    name: 'Ravi',
    date,
    entry: Object.fromEntries(
      Object.entries({
        status: 'present',
        inTime: '09:30',
        late: false,
        markedBy: by,
        markedByName: 'Ravi',
        markedAt: serverTimestamp(),
        location: here,
        ...entry,
      }).filter(([, v]) => v !== undefined),
    ),
    updatedAt: serverTimestamp(),
  });
  const ref = (db, phone, date, companyId = 'c1') =>
    doc(db, 'companies', companyId, 'supervisorDays', `${phone}_${date}`);
  const save = (by, phone, date, entry, companyId) =>
    setDoc(ref(as(by), phone, date, companyId), day(phone, date, by, entry));

  beforeEach(async () => {
    await seedCompany();
    await seed(async (db) => {
      await setDoc(doc(db, 'users', P.acc1), {
        companyId: 'c1',
        role: 'accountant',
        name: 'Accountant',
        phone: P.acc1,
        teamIds: [],
        active: true,
        perms: SEE_ONLY,
      });
      await setDoc(doc(db, 'users', P.new), {
        companyId: 'c1',
        role: 'accountant',
        name: 'Store keeper',
        phone: P.new,
        teamIds: [],
        active: true,
        perms: ['employees.see'],
      });
      await setDoc(doc(db, 'users', P.sup3), {
        companyId: 'c1',
        role: 'supervisor',
        name: 'Other supervisor',
        phone: P.sup3,
        teamIds: [],
        active: true,
      });
    });
  });

  test('a supervisor marks themselves for today, present or absent', async () => {
    await assertSucceeds(save(P.sup1, P.sup1, dayKey()));
    // Out time later the same day.
    await assertSucceeds(
      save(P.sup1, P.sup1, dayKey(), { outTime: '18:30', minutes: 540 }),
    );
    await assertSucceeds(
      save(P.sup1, P.sup1, dayKey(), {
        status: 'absent',
        inTime: undefined,
        late: undefined,
      }),
    );
  });

  test('only for themselves, only today, always with a location', async () => {
    await assertFails(save(P.sup1, P.sup3, dayKey()));
    await assertFails(save(P.sup1, P.sup1, dayKey(-2)));
    await assertFails(save(P.sup1, P.sup1, dayKey(3)));
    await assertFails(save(P.sup1, P.sup1, dayKey(), { location: undefined }));
    // Stamped as someone else, or a made-up time.
    await assertFails(save(P.sup1, P.sup1, dayKey(), { markedBy: P.sup3 }));
    await assertFails(save(P.sup1, P.sup1, dayKey(), { markedAt: new Date() }));
    // No pay or other fields; absent has no times.
    await assertFails(save(P.sup1, P.sup1, dayKey(), { dihadi: 1 }));
    await assertFails(
      save(P.sup1, P.sup1, dayKey(), { status: 'absent', inTime: '09:30' }),
    );
    // A deactivated supervisor, and someone from another company.
    await assertFails(save(P.gone1, P.gone1, dayKey()));
    await assertFails(save(P.sup2, P.sup2, dayKey()));
  });

  test('only supervisors mark their own attendance', async () => {
    await assertFails(save(P.acc1, P.acc1, dayKey()));
    // Director access corrects supervisors, not itself.
    await assertFails(save(P.ceo1, P.ceo1, dayKey()));
    await assertFails(save(P.ceo1, P.acc1, dayKey()));
  });

  test('director access corrects any past day, without a location', async () => {
    await assertSucceeds(
      save(P.ceo1, P.sup1, dayKey(-30), { location: undefined }),
    );
    await assertSucceeds(
      save(P.ceo1, P.sup1, dayKey(), {
        status: 'absent',
        inTime: undefined,
        late: undefined,
      }),
    );
    await assertFails(save(P.ceo1, P.sup1, dayKey(3)));
    // Another company's supervisor.
    await assertFails(save(P.ceo1, P.sup2, dayKey()));
    await assertFails(save(P.ceo1, P.sup2, dayKey(), {}, 'c2'));
    // Custom access, even with attendance.see, only looks.
    await assertFails(save(P.acc1, P.sup1, dayKey(-30)));
  });

  test('who reads them', async () => {
    await seed(async (db) => {
      await setDoc(ref(db, P.sup1, dayKey()), day(P.sup1, dayKey(), P.sup1));
      await setDoc(ref(db, P.sup3, dayKey()), day(P.sup3, dayKey(), P.sup3));
    });
    // A supervisor reads their own, also a day not marked yet...
    await assertSucceeds(getDoc(ref(as(P.sup1), P.sup1, dayKey())));
    await assertSucceeds(getDoc(ref(as(P.sup1), P.sup1, dayKey(-5))));
    // ...but not other supervisors'.
    await assertFails(getDoc(ref(as(P.sup1), P.sup3, dayKey())));
    // Director access and attendance.see read them all.
    const all = (db) =>
      getDocs(
        query(
          collection(db, 'companies', 'c1', 'supervisorDays'),
          where('date', '>=', dayKey(-1)),
          where('date', '<=', dayKey()),
        ),
      );
    assert.equal((await assertSucceeds(all(as(P.ceo1)))).size, 2);
    assert.equal((await assertSucceeds(all(as(P.acc1)))).size, 2);
    await assertFails(all(as(P.new)));
    await assertFails(all(as(P.sup1)));
    await assertFails(all(as(P.ceo2)));
  });

  test('keeps where they marked in and where they marked out', async () => {
    const site = { lat: 28.7, lng: 77.1, accuracy: 9 };
    const db = as(P.sup1);
    const mine = ref(db, P.sup1, dayKey());
    // In: the in place is the location saved now, at the server's time.
    await assertSucceeds(
      setDoc(mine, {
        ...day(P.sup1, dayKey(), P.sup1),
        inAt: serverTimestamp(),
        inLocation: here,
      }),
    );
    const saved = (await getDoc(mine)).data();
    // Out, from somewhere else: the in place is kept exactly as it was.
    const out = {
      ...day(P.sup1, dayKey(), P.sup1, { outTime: '18:30', minutes: 540, location: site }),
      inAt: saved.inAt,
      inLocation: saved.inLocation,
      outAt: serverTimestamp(),
      outLocation: site,
    };
    await assertSucceeds(setDoc(mine, out));

    // A new place must be where the phone is now, at the server's time.
    await assertFails(setDoc(mine, { ...out, outLocation: here }));
    await assertFails(setDoc(mine, { ...out, outAt: new Date() }));
    // A kept place can't be moved or back-dated.
    await assertFails(setDoc(mine, { ...out, inLocation: site }));
    await assertFails(setDoc(mine, { ...out, inAt: new Date(2026, 0, 1) }));
    // Both halves together, and only when present.
    const { inAt: _dropped, ...locationWithoutTime } = out;
    await assertFails(setDoc(mine, locationWithoutTime));
    await assertFails(
      setDoc(mine, {
        ...day(P.sup1, dayKey(), P.sup1, {
          status: 'absent',
          inTime: undefined,
          late: undefined,
        }),
        inAt: serverTimestamp(),
        inLocation: here,
      }),
    );

    // The director's correction keeps them as they were, never makes new.
    const boss = ref(as(P.ceo1), P.sup1, dayKey());
    const corrected = {
      ...day(P.sup1, dayKey(), P.ceo1, {
        inTime: '09:00',
        outTime: '18:30',
        minutes: 570,
        location: undefined,
      }),
      inAt: saved.inAt,
      inLocation: saved.inLocation,
    };
    await assertSucceeds(setDoc(boss, corrected));
    await assertFails(
      setDoc(boss, { ...corrected, outAt: serverTimestamp(), outLocation: site }),
    );
  });

  test('never deleted, except with the company', async () => {
    await seed(async (db) => {
      await setDoc(ref(db, P.sup1, dayKey()), day(P.sup1, dayKey(), P.sup1));
    });
    await assertFails(deleteDoc(ref(as(P.sup1), P.sup1, dayKey())));
    await assertFails(deleteDoc(ref(as(P.ceo1), P.sup1, dayKey())));
    await seed((db) => updateDoc(doc(db, 'companies', 'c1'), { closing: true }));
    await assertSucceeds(deleteDoc(ref(as(P.ceo1), P.sup1, dayKey())));
  });
});

describe("supervisors' visits to several teams (Phase 15)", () => {
  const dayKey = (offset = 0) =>
    new Date(Date.now() + offset * 86400000).toISOString().slice(0, 10);
  const here = { lat: 28.6139, lng: 77.209, accuracy: 12 };
  const siteB = { lat: 28.7, lng: 77.1, accuracy: 9 };
  const ref = (db, phone = P.sup1, date = dayKey()) =>
    doc(db, 'companies', 'c1', 'supervisorDays', `${phone}_${date}`);

  /** A day of [visits] saved by [by], with [location] (null: none). */
  const day = (by, visits, places, extra = {}, location = here) => ({
    phone: P.sup1,
    name: 'Ravi',
    date: dayKey(),
    entry: {
      status: 'present',
      inTime: visits[0]?.inTime ?? '09:30',
      late: false,
      markedBy: by,
      markedByName: 'Ravi',
      markedAt: serverTimestamp(),
      ...(location === null ? {} : { location }),
    },
    visits,
    places,
    updatedAt: serverTimestamp(),
    ...extra,
  });
  const fresh = (location = here) => ({ at: serverTimestamp(), location });
  const a1 = { teamId: 't1', teamName: 'Team A', inTime: '09:30', inPlace: 'p1' };

  beforeEach(seedCompany);

  test('a supervisor marks In at one team, then at the next', async () => {
    const db = as(P.sup1);
    await assertSucceeds(
      setDoc(ref(db), day(P.sup1, [a1], { p1: fresh() }, { lastPlace: 'p1' })),
    );
    const saved = (await getDoc(ref(db))).data();
    // In at Team B closes Team A (no place for that out) and adds one new
    // place, where the phone is now; Team A's place is kept as it was.
    const next = day(
      P.sup1,
      [
        { ...a1, outTime: '12:30' },
        { teamId: 't2', teamName: 'Team B', inTime: '12:30', inPlace: 'p2' },
      ],
      { p1: saved.places.p1, p2: fresh(siteB) },
      { lastPlace: 'p2' },
      siteB,
    );
    await assertSucceeds(setDoc(ref(db), next));

    // A kept place can't be moved or back-dated.
    await assertFails(
      setDoc(ref(db), { ...next, places: { ...next.places, p1: { ...saved.places.p1, location: siteB } } }),
    );
    await assertFails(
      setDoc(ref(db), { ...next, places: { ...next.places, p1: { at: new Date(2026, 0, 1), location: here } } }),
    );
  });

  test('a new place is where the phone is now, one per save', async () => {
    const db = as(P.sup1);
    const save = (places, extra = { lastPlace: 'p1' }, visits = [a1]) =>
      setDoc(ref(db), day(P.sup1, visits, places, extra));
    // Somewhere other than the saved location, or a made-up time.
    await assertFails(save({ p1: fresh(siteB) }));
    await assertFails(save({ p1: { at: new Date(), location: here } }));
    // Without naming it, or two at once.
    await assertFails(save({ p1: fresh() }, {}));
    await assertFails(save({ p1: fresh(), p2: fresh() }));
    await assertSucceeds(save({ p1: fresh() }));
  });

  test('at most 12 visits, and only when present', async () => {
    const db = as(P.sup1);
    const save = (visits, entry = {}) =>
      setDoc(ref(db), {
        ...day(P.sup1, visits, {}),
        entry: { ...day(P.sup1, visits, {}).entry, ...entry },
      });
    const v = { teamId: 't1', teamName: 'Team A', inTime: '09:30' };
    await assertSucceeds(save([v, { ...v, inTime: '12:00', teamId: 't2' }]));
    await assertFails(save({ t1: v }));
    await assertFails(save(Array(13).fill(v)));
    await assertSucceeds(save(Array(12).fill(v)));
    const { inTime: _in, late: _late, ...absent } = day(P.sup1, [v], {}).entry;
    await assertFails(
      setDoc(ref(db), {
        ...day(P.sup1, [v], {}),
        entry: { ...absent, status: 'absent' },
      }),
    );
    await assertSucceeds(
      setDoc(ref(db), {
        ...day(P.sup1, [], {}),
        entry: { ...absent, status: 'absent' },
      }),
    );
  });

  test('director access corrects visits, keeping places, adding none', async () => {
    await assertSucceeds(
      setDoc(ref(as(P.sup1)), day(P.sup1, [a1], { p1: fresh() }, { lastPlace: 'p1' })),
    );
    const saved = (await getDoc(ref(as(P.sup1)))).data();
    const boss = ref(as(P.ceo1));
    const corrected = day(
      P.ceo1,
      [{ ...a1, inTime: '09:00', outTime: '12:00' }, { teamId: 't2', teamName: 'Team B', inTime: '12:30' }],
      { p1: saved.places.p1 },
      {},
      null,
    );
    await assertSucceeds(setDoc(boss, corrected));
    // Any day up to today.
    await assertSucceeds(
      setDoc(ref(as(P.ceo1), P.sup1, dayKey(-20)), { ...corrected, date: dayKey(-20), places: {} }),
    );
    // Never a new place: corrections have no location.
    await assertFails(
      setDoc(boss, { ...corrected, places: { ...corrected.places, p9: fresh() }, lastPlace: 'p9' }),
    );
    // Removing a visit (and its place) is fine.
    await assertSucceeds(
      setDoc(boss, { ...corrected, visits: [corrected.visits[1]], places: {} }),
    );
  });

  test('the old single in and out is still accepted (phones on 1.1.0)', async () => {
    const db = as(P.sup1);
    await assertSucceeds(
      setDoc(ref(db), {
        phone: P.sup1,
        name: 'Ravi',
        date: dayKey(),
        entry: {
          status: 'present',
          inTime: '09:30',
          late: false,
          markedBy: P.sup1,
          markedAt: serverTimestamp(),
          location: here,
        },
        inAt: serverTimestamp(),
        inLocation: here,
        updatedAt: serverTimestamp(),
      }),
    );
  });
});

describe('advance payments (Phase 12)', () => {
  const c1 = (...path) => (db) => doc(db, 'companies', 'c1', ...path);
  const today = new Date().toISOString().slice(0, 10);
  const ph = { acct: P.acc1, viewer: P.new1, partner: P.owner };

  beforeEach(async () => {
    await seedCompany();
    await seed(async (db) => {
      await setDoc(c1('designations', 'acct')(db), {
        name: 'Accountant',
        access: 'accountant',
        perms: [...SEE_ONLY, 'advances.add'],
      });
      await setDoc(c1('designations', 'viewer')(db), {
        name: 'Viewer',
        access: 'accountant',
        perms: SEE_ONLY,
      });
      const person = (phone, role, designationId, perms = []) =>
        setDoc(doc(db, 'users', phone), {
          companyId: 'c1',
          role,
          name: designationId,
          phone,
          teamIds: [],
          active: true,
          designationId,
          perms,
        });
      await person(ph.acct, 'accountant', 'acct', [...SEE_ONLY, 'advances.add']);
      await person(ph.viewer, 'accountant', 'viewer', SEE_ONLY);
      await person(ph.partner, 'director', 'partner');
      await setDoc(c1('employees', 'E1')(db), {
        empId: 'E1',
        name: 'Asha',
        designation: '',
        active: true,
      });
      await setDoc(c1('advances', 'old')(db), {
        empId: 'E1',
        empName: 'Asha',
        date: '2026-11-07',
        amount: 5000,
        byPhone: P.acc1,
        byName: 'Meena',
        at: new Date(),
      });
    });
  });

  const advance = (phone, extra = {}) => ({
    empId: 'E1',
    empName: 'Asha',
    date: today,
    amount: 500,
    note: 'For a wedding',
    byPhone: phone,
    byName: 'Meena',
    at: serverTimestamp(),
    ...extra,
  });
  const add = (phone, extra) =>
    setDoc(doc(collection(as(phone), 'companies', 'c1', 'advances')), advance(phone, extra));
  const note = (phone, id = 'n1', extra = {}) =>
    updateDoc(c1('advances', 'old')(as(phone)), {
      [`notes.${id}`]: {
        text: 'Should be ₹500',
        byPhone: phone,
        byName: 'Meena',
        at: serverTimestamp(),
        ...extra,
      },
      lastNoteId: id,
    });

  test('director access and advances.add record one; others are refused', async () => {
    await assertSucceeds(add(ph.acct));
    await assertSucceeds(add(P.ceo1));
    await assertSucceeds(add(ph.partner));
    await assertFails(add(ph.viewer));
    await assertFails(add(P.sup1));
    await assertFails(add(P.ceo2));
  });

  test('an advance must be valid: a worker of the company, an amount, up to today, stamped', async () => {
    // A past date, and no note.
    const { note: _, ...withoutNote } = advance(ph.acct, { date: '2026-11-07' });
    await assertSucceeds(
      setDoc(doc(collection(as(ph.acct), 'companies', 'c1', 'advances')), withoutNote),
    );
    await assertFails(add(ph.acct, { empId: 'NOBODY' }));
    await assertFails(add(ph.acct, { amount: 0 }));
    await assertFails(add(ph.acct, { amount: -100 }));
    await assertFails(add(ph.acct, { amount: '500' }));
    await assertFails(add(ph.acct, { amount: 2000000 }));
    await assertFails(add(ph.acct, { date: '2099-01-01' }));
    await assertFails(add(ph.acct, { date: '7-11-2026' }));
    await assertFails(add(ph.acct, { byPhone: P.ceo1 }));
    await assertFails(add(ph.acct, { at: new Date(2020, 0, 1) }));
    await assertFails(add(ph.acct, { note: 'x'.repeat(201) }));
    await assertFails(add(ph.acct, { extra: true }));
  });

  test('everyone in the company reads advances; other firms do not', async () => {
    for (const phone of [P.ceo1, ph.acct, ph.viewer, P.sup1]) {
      await assertSucceeds(getDoc(c1('advances', 'old')(as(phone))));
    }
    await assertFails(getDoc(c1('advances', 'old')(as(P.ceo2))));
    await assertFails(getDoc(c1('advances', 'old')(as(P.sup2))));
  });

  test('a saved advance never changes; a note can be added, never changed or removed', async () => {
    const ref = c1('advances', 'old');
    await assertFails(updateDoc(ref(as(ph.acct)), { amount: 500 }));
    await assertFails(updateDoc(ref(as(P.ceo1)), { date: '2026-11-08' }));
    await assertSucceeds(note(ph.acct, 'n1'));
    await assertSucceeds(note(P.ceo1, 'n2', { text: 'Checked' }));
    // Changing or removing an earlier note, or two at once.
    await assertFails(
      updateDoc(ref(as(ph.acct)), {
        'notes.n1': { text: 'Changed', byPhone: ph.acct, byName: 'Meena', at: serverTimestamp() },
        lastNoteId: 'n1',
      }),
    );
    await assertFails(updateDoc(ref(as(ph.acct)), { 'notes.n1': deleteField(), lastNoteId: 'n1' }));
    await assertFails(
      updateDoc(ref(as(ph.acct)), {
        'notes.n3': { text: 'a', byPhone: ph.acct, byName: 'M', at: serverTimestamp() },
        'notes.n4': { text: 'b', byPhone: ph.acct, byName: 'M', at: serverTimestamp() },
        lastNoteId: 'n3',
      }),
    );
    // Notes are stamped with the writer and the server time, and not empty.
    await assertFails(note(ph.acct, 'n5', { byPhone: P.ceo1 }));
    await assertFails(note(ph.acct, 'n6', { at: new Date(2020, 0, 1) }));
    await assertFails(note(ph.acct, 'n7', { text: '  ' }));
    // Without advances.add, no notes.
    await assertFails(note(ph.viewer, 'n8'));
    await assertFails(note(P.sup1, 'n9'));
  });

  test('only director access deletes an advance', async () => {
    await assertFails(deleteDoc(c1('advances', 'old')(as(ph.acct))));
    await assertFails(deleteDoc(c1('advances', 'old')(as(P.sup1))));
    await assertFails(deleteDoc(c1('advances', 'old')(as(P.ceo2))));
    await assertSucceeds(deleteDoc(c1('advances', 'old')(as(ph.partner))));
  });
});

describe('machinery register (Phase 13)', () => {
  const c1 = (...path) => (db) => doc(db, 'companies', 'c1', ...path);
  const today = new Date().toISOString().slice(0, 10);
  const ph = { acct: P.acc1, viewer: P.new1, partner: P.owner, sup: P.sup3, sup2: P.newsup };
  const ADD = [...SEE_ONLY, 'machinery.see', 'machinery.add'];

  beforeEach(async () => {
    await seedCompany();
    await seed(async (db) => {
      await setDoc(c1('designations', 'acct')(db), {
        name: 'Accountant',
        access: 'accountant',
        perms: ADD,
      });
      await setDoc(c1('designations', 'viewer')(db), {
        name: 'Viewer',
        access: 'accountant',
        perms: [...SEE_ONLY, 'machinery.see'],
      });
      const person = (phone, role, designationId, perms = [], teamIds = []) =>
        setDoc(doc(db, 'users', phone), {
          companyId: 'c1',
          role,
          name: designationId,
          phone,
          teamIds,
          active: true,
          designationId,
          perms,
        });
      await person(ph.acct, 'accountant', 'acct', ADD);
      await person(ph.viewer, 'accountant', 'viewer', [...SEE_ONLY, 'machinery.see']);
      await person(ph.partner, 'director', 'partner');
      await person(ph.sup, 'supervisor', 'supervisor', [], ['t1']);
      await person(ph.sup2, 'supervisor', 'supervisor', [], ['t1', 't2']);
      // View only from before Phase 10: the Accountant designation has no
      // perms list.
      await person(P.newacc, 'accountant', 'accountant', SEE_ONLY);
      await setDoc(c1('teams', 't2')(db), { name: 'Site 2' });
      // M-0001 already added and issued: to sup for t1 ('mine'), to sup for
      // no team ('noteam'), to sup2 for t2 ('theirs'), and to sup2 for t1
      // ('shared', sup's team too).
      await setDoc(c1('counters', 'machines')(db), { last: 1 });
      await setDoc(c1('machines', 'M-0001')(db), {
        name: 'Drill machine',
        quantity: 5,
        purchaseDate: '2026-11-02',
        totalPrice: 42000,
        byPhone: P.acc1,
        byName: 'Meena',
        at: new Date(),
      });
      const issued = (teamId, supervisorPhone = P.sup3) => ({
        machineId: 'M-0001',
        machineName: 'Drill machine',
        quantity: 1,
        date: '2026-11-10',
        supervisorPhone,
        supervisorName: 'Suresh',
        teamId,
        teamName: teamId ? 'Sales' : '',
        byPhone: P.acc1,
        byName: 'Meena',
        at: new Date(),
      });
      await setDoc(c1('machineIssues', 'mine')(db), { ...issued('t1'), quantity: 3 });
      await setDoc(c1('machineIssues', 'noteam')(db), issued(''));
      await setDoc(c1('machineIssues', 'theirs')(db), issued('t2', P.newsup));
      await setDoc(c1('machineIssues', 'shared')(db), issued('t1', P.newsup));
    });
  });

  const machine = (phone, extra = {}) => ({
    name: 'Mixer',
    quantity: 2,
    purchaseDate: today,
    totalPrice: 9000,
    supplier: 'Sharma Tools',
    byPhone: phone,
    byName: 'Meena',
    at: serverTimestamp(),
    ...extra,
  });
  /** The app's write: the machine under the next ID and the counter. */
  const addMachine = (phone, { id = 'M-0002', last = 2, extra = {}, bill } = {}) => {
    const db = as(phone);
    const batch = writeBatch(db);
    // undefined leaves a field out.
    const data = Object.fromEntries(
      Object.entries(machine(phone, extra)).filter(([, v]) => v !== undefined),
    );
    batch.set(c1('machines', id)(db), data);
    batch.set(c1('counters', 'machines')(db), { last });
    if (bill) batch.set(c1('machineBills', id)(db), bill);
    return batch.commit();
  };
  const bill = (phone, size = 200 * 1024) => ({
    photo: Bytes.fromUint8Array(new Uint8Array(size)),
    byPhone: phone,
    at: serverTimestamp(),
  });
  const issue = (phone, extra = {}) => ({
    machineId: 'M-0001',
    machineName: 'Drill machine',
    quantity: 2,
    date: today,
    supervisorPhone: P.sup3,
    supervisorName: 'Suresh',
    teamId: 't1',
    teamName: 'Sales',
    byPhone: phone,
    byName: 'Meena',
    at: serverTimestamp(),
    ...extra,
  });
  const addIssue = (phone, extra) =>
    setDoc(doc(collection(as(phone), 'companies', 'c1', 'machineIssues')), issue(phone, extra));
  const event = (phone, id = 'e1', extra = {}) =>
    updateDoc(c1('machineIssues', 'mine')(as(phone)), {
      [`events.${id}`]: {
        kind: 'returned',
        quantity: 1,
        date: today,
        byPhone: phone,
        byName: 'Meena',
        at: serverTimestamp(),
        ...extra,
      },
      lastEventId: id,
    });

  test('director access and machinery.add add a machine under the next ID', async () => {
    await assertFails(addMachine(ph.viewer));
    await assertFails(addMachine(P.sup1));
    await assertFails(addMachine(P.ceo2));
    await assertSucceeds(addMachine(ph.acct, { bill: bill(ph.acct) }));
    await assertSucceeds(addMachine(P.ceo1, { id: 'M-0003', last: 3 }));
    await assertSucceeds(addMachine(ph.partner, { id: 'M-0004', last: 4 }));
  });

  test('IDs are never skipped or used twice, even after a delete', async () => {
    // Not the next number, or the counter not moved with it.
    await assertFails(addMachine(ph.acct, { id: 'M-0003', last: 3 }));
    await assertFails(addMachine(ph.acct, { id: 'M-0002', last: 3 }));
    await assertFails(addMachine(ph.acct, { id: 'M-2', last: 2 }));
    await assertFails(
      setDoc(c1('machines', 'M-0002')(as(ph.acct)), machine(ph.acct)),
    );
    await assertFails(setDoc(c1('counters', 'machines')(as(ph.acct)), { last: 2 }));
    // A deleted machine's ID stays taken.
    await assertSucceeds(deleteDoc(c1('machines', 'M-0001')(as(P.ceo1))));
    await assertFails(addMachine(ph.acct, { id: 'M-0001', last: 1 }));
    await assertSucceeds(addMachine(ph.acct));
    // The counter is never taken back or deleted.
    await assertFails(setDoc(c1('counters', 'machines')(as(P.ceo1)), { last: 1 }));
    await assertFails(deleteDoc(c1('counters', 'machines')(as(P.ceo1))));
  });

  test('the first machine of a firm is M-0001', async () => {
    await seed((db) => deleteDoc(c1('counters', 'machines')(db)));
    await seed((db) => deleteDoc(c1('machines', 'M-0001')(db)));
    await assertFails(addMachine(ph.acct, { id: 'M-0002', last: 2 }));
    await assertSucceeds(addMachine(ph.acct, { id: 'M-0001', last: 1 }));
  });

  test('a machine entry must be valid', async () => {
    const bad = (extra) => addMachine(ph.acct, { extra });
    await assertFails(bad({ name: '' }));
    await assertFails(bad({ quantity: 0 }));
    await assertFails(bad({ quantity: 1.5 }));
    await assertFails(bad({ quantity: 20000 }));
    await assertFails(bad({ totalPrice: -1 }));
    await assertFails(bad({ totalPrice: '9000' }));
    await assertFails(bad({ purchaseDate: '2099-01-01' }));
    await assertFails(bad({ byPhone: P.ceo1 }));
    await assertFails(bad({ at: new Date(2020, 0, 1) }));
    await assertFails(bad({ extra: true }));
    // A gift (₹0), without a supplier.
    await assertSucceeds(bad({ totalPrice: 0, supplier: undefined }));
  });

  test('the register: director access and machinery.see; not supervisors or other firms', async () => {
    for (const phone of [P.ceo1, ph.acct, ph.viewer]) {
      await assertSucceeds(getDoc(c1('machines', 'M-0001')(as(phone))));
      await assertSucceeds(getDoc(c1('machineIssues', 'theirs')(as(phone))));
    }
    await assertFails(getDoc(c1('machines', 'M-0001')(as(ph.sup))));
    await assertFails(getDoc(c1('machines', 'M-0001')(as(P.ceo2))));
    await assertFails(getDoc(c1('machineIssues', 'mine')(as(P.ceo2))));
    // See only from before Phase 13 (no machinery.see) doesn't see it.
    await assertFails(getDoc(c1('machines', 'M-0001')(as(P.newacc))));
  });

  test('a supervisor reads the issue entries issued to them (Phase 18)', async () => {
    const db = as(ph.sup);
    await assertSucceeds(getDoc(c1('machineIssues', 'mine')(db)));
    await assertSucceeds(getDoc(c1('machineIssues', 'noteam')(db)));
    await assertFails(getDoc(c1('machineIssues', 'theirs')(db)));
    const issues = collection(db, 'companies', 'c1', 'machineIssues');
    const own = await assertSucceeds(
      getDocs(query(issues, where('supervisorPhone', '==', ph.sup))),
    );
    assert.deepEqual(own.docs.map((d) => d.id).sort(), ['mine', 'noteam']);
    await assertFails(getDocs(query(issues, where('supervisorPhone', '==', ph.sup2))));
    // sup2 reads theirs and the entry without a team isn't theirs.
    await assertSucceeds(getDoc(c1('machineIssues', 'theirs')(as(ph.sup2))));
    await assertFails(getDoc(c1('machineIssues', 'noteam')(as(ph.sup2))));
  });

  test("until everyone updates, the 1.1.0 app still reads its teams' entries", async () => {
    const db = as(ph.sup);
    // Issued to sup2 for t1, sup's team too.
    await assertSucceeds(getDoc(c1('machineIssues', 'shared')(db)));
    const issues = collection(db, 'companies', 'c1', 'machineIssues');
    const mine = await assertSucceeds(getDocs(query(issues, where('teamId', 'in', ['t1']))));
    assert.equal(mine.size, 2);
    await assertFails(getDocs(issues));
    await assertFails(getDocs(query(issues, where('teamId', 'in', ['t1', 't2']))));
    await assertFails(getDoc(c1('machineIssues', 'mine')(as(P.sup1))));
  });

  test('a machine never changes; notes are only added', async () => {
    const ref = c1('machines', 'M-0001');
    await assertFails(updateDoc(ref(as(ph.acct)), { totalPrice: 40000 }));
    await assertFails(updateDoc(ref(as(P.ceo1)), { quantity: 4 }));
    const note = (phone, id) =>
      updateDoc(ref(as(phone)), {
        [`notes.${id}`]: {
          text: 'Price should be ₹40,000',
          byPhone: phone,
          byName: 'Meena',
          at: serverTimestamp(),
        },
        lastNoteId: id,
      });
    await assertSucceeds(note(ph.acct, 'n1'));
    await assertFails(note(ph.viewer, 'n2'));
    await assertFails(note(ph.sup, 'n3'));
  });

  test('a bill photo: with the machine or later, never replaced, not too large', async () => {
    await assertFails(addMachine(ph.acct, { bill: bill(ph.acct, 900 * 1024) }));
    await assertSucceeds(addMachine(ph.acct, { bill: bill(ph.acct) }));
    await assertFails(setDoc(c1('machineBills', 'M-0002')(as(ph.acct)), bill(ph.acct)));
    await assertFails(setDoc(c1('machineBills', 'M-0001')(as(ph.viewer)), bill(ph.viewer)));
    await assertFails(setDoc(c1('machineBills', 'M-0009')(as(ph.acct)), bill(ph.acct)));
    await assertSucceeds(setDoc(c1('machineBills', 'M-0001')(as(ph.acct)), bill(ph.acct)));
    await assertSucceeds(getDoc(c1('machineBills', 'M-0001')(as(ph.viewer))));
    await assertFails(getDoc(c1('machineBills', 'M-0001')(as(ph.sup))));
  });

  test('issuing: a real machine, team and supervisor, no more than bought', async () => {
    await assertSucceeds(addIssue(ph.acct));
    await assertSucceeds(addIssue(P.ceo1, { quantity: 5 }));
    await assertFails(addIssue(ph.viewer));
    await assertFails(addIssue(ph.sup));
    await assertFails(addIssue(ph.acct, { quantity: 6 }));
    await assertFails(addIssue(ph.acct, { quantity: 0 }));
    await assertFails(addIssue(ph.acct, { machineId: 'M-0009' }));
    await assertFails(addIssue(ph.acct, { machineName: 'Mixer' }));
    await assertFails(addIssue(ph.acct, { teamId: 'nope' }));
    await assertFails(addIssue(ph.acct, { supervisorPhone: P.sup2 }));
    await assertFails(addIssue(ph.acct, { date: '2026-11-01' }));
    await assertFails(addIssue(ph.acct, { date: '2099-01-01' }));
    await assertFails(addIssue(ph.acct, { byPhone: P.ceo1 }));
    await assertFails(addIssue(ph.acct, { extra: 1 }));
  });

  test('issuing to a supervisor, the team or site only noted (Phase 18)', async () => {
    const none = { teamId: '', teamName: '' };
    await assertSucceeds(addIssue(ph.acct, none));
    // A supervisor with no team at all.
    await assertSucceeds(addIssue(ph.acct, { ...none, supervisorPhone: P.sup1 }));
    await assertSucceeds(addIssue(ph.acct, { supervisorPhone: ph.sup2, teamId: 't2' }));
    // A team name without a team, or a team that isn't theirs.
    await assertFails(addIssue(ph.acct, { teamId: '', teamName: 'Sales' }));
    await assertFails(addIssue(ph.acct, { teamName: '' }));
    await assertFails(addIssue(ph.acct, { teamId: 't2' }));
    // Only to a supervisor of this company.
    await assertFails(addIssue(ph.acct, { ...none, supervisorPhone: ph.acct }));
    await assertFails(addIssue(ph.acct, { ...none, supervisorPhone: P.sup2 }));
  });

  test('returns, losses and breakages are added one at a time, never changed', async () => {
    const ref = c1('machineIssues', 'mine');
    await assertSucceeds(event(ph.acct, 'e1'));
    await assertSucceeds(event(P.ceo1, 'e2', { kind: 'broken', note: 'Fell' }));
    await assertSucceeds(event(ph.acct, 'e3', { kind: 'lost' }));
    await assertFails(event(ph.acct, 'e4', { kind: 'stolen' }));
    await assertFails(event(ph.acct, 'e5', { quantity: 4 }));
    await assertFails(event(ph.acct, 'e6', { quantity: 0 }));
    await assertFails(event(ph.acct, 'e7', { date: '2026-11-09' }));
    await assertFails(event(ph.acct, 'e8', { byPhone: P.ceo1 }));
    await assertFails(event(ph.viewer, 'e9'));
    await assertFails(event(ph.sup, 'e10'));
    // Changing or removing an earlier one.
    await assertFails(event(ph.acct, 'e1', { quantity: 2 }));
    await assertFails(updateDoc(ref(as(ph.acct)), { 'events.e1': deleteField(), lastEventId: 'e1' }));
    // The entry itself never changes.
    await assertFails(updateDoc(ref(as(P.ceo1)), { quantity: 1 }));
    await assertFails(updateDoc(ref(as(P.ceo1)), { teamId: 't2' }));
    const snap = await assertSucceeds(getDoc(ref(as(ph.acct))));
    assert.equal(Object.keys(snap.data().events).length, 3);
  });

  test('only director access deletes machines, bills and issue entries', async () => {
    await assertFails(deleteDoc(c1('machines', 'M-0001')(as(ph.acct))));
    await assertFails(deleteDoc(c1('machineIssues', 'mine')(as(ph.acct))));
    await assertFails(deleteDoc(c1('machineIssues', 'mine')(as(ph.sup))));
    await assertFails(deleteDoc(c1('machines', 'M-0001')(as(P.ceo2))));
    await assertSucceeds(deleteDoc(c1('machineIssues', 'mine')(as(ph.partner))));
    await assertSucceeds(deleteDoc(c1('machineBills', 'M-0001')(as(P.ceo1))));
    await assertSucceeds(deleteDoc(c1('machines', 'M-0001')(as(P.ceo1))));
  });

  // ---- Phase 19: totals across purchases --------------------------------

  /** Buy more: a purchase added to M-0001, as the app writes it. */
  const buyMore = (phone, { id = 'p1', bought = 12, extra = {}, bill: photo } = {}) => {
    const db = as(phone);
    const batch = writeBatch(db);
    batch.update(c1('machines', 'M-0001')(db), {
      [`purchases.${id}`]: {
        quantity: 7,
        date: today,
        totalPrice: 3500,
        supplier: 'Gupta',
        byPhone: phone,
        byName: 'Meena',
        at: serverTimestamp(),
        ...extra,
      },
      lastPurchaseId: id,
      bought,
    });
    if (photo) batch.set(c1('machineBills', `M-0001~${id}`)(db), photo);
    return batch.commit();
  };

  test('Buy more adds a purchase under the same ID, and bought goes up by it', async () => {
    await assertFails(buyMore(ph.viewer));
    await assertFails(buyMore(ph.sup));
    await assertFails(buyMore(P.ceo2));
    await assertFails(buyMore(ph.acct, { bought: 13 }));
    await assertFails(buyMore(ph.acct, { extra: { quantity: 0 }, bought: 5 }));
    await assertFails(buyMore(ph.acct, { extra: { date: '2099-01-01' } }));
    await assertFails(buyMore(ph.acct, { extra: { totalPrice: -1 } }));
    await assertFails(buyMore(ph.acct, { extra: { byPhone: P.ceo1 } }));
    await assertSucceeds(buyMore(ph.acct));
    // A purchase is never changed, and the next one counts from 12.
    await assertFails(buyMore(ph.acct, { extra: { totalPrice: 3000 } }));
    await assertFails(buyMore(ph.acct, { id: 'p2', bought: 14 }));
    await assertSucceeds(buyMore(P.ceo1, { id: 'p2', bought: 19 }));
    // Issues are checked against all 19, not the first 5.
    await assertSucceeds(addIssue(ph.acct, { quantity: 19 }));
    await assertFails(addIssue(ph.acct, { quantity: 20 }));
  });

  // ---- Phase 27: deleting a purchase added by mistake ---------------------

  /** Removes purchase `id` from M-0001, as the app writes it. */
  const removePurchase = (phone, { id = 'p2', bought = 12, extra = {} } = {}) =>
    updateDoc(c1('machines', 'M-0001')(as(phone)), {
      [`purchases.${id}`]: deleteField(),
      lastRemovedPurchaseId: id,
      bought,
      ...extra,
    });

  test('director access deletes a Buy more purchase; bought goes down by it', async () => {
    await assertSucceeds(buyMore(ph.acct, { bill: bill(ph.acct) }));
    await assertSucceeds(buyMore(ph.acct, { id: 'p2', bought: 19 }));
    await assertFails(removePurchase(ph.acct));
    await assertFails(removePurchase(ph.viewer));
    await assertFails(removePurchase(ph.sup));
    await assertFails(removePurchase(P.ceo2));
    // bought must go down by exactly its quantity.
    await assertFails(removePurchase(P.ceo1, { bought: 11 }));
    await assertFails(removePurchase(P.ceo1, { bought: 19 }));
    // A purchase that isn't there, or naming another than the one removed.
    await assertFails(removePurchase(P.ceo1, { id: 'nope', bought: 19 }));
    await assertFails(
      updateDoc(c1('machines', 'M-0001')(as(P.ceo1)), {
        'purchases.p2': deleteField(),
        lastRemovedPurchaseId: 'p1',
        bought: 12,
      }),
    );
    // Nothing else changes with it.
    await assertFails(removePurchase(P.ceo1, { extra: { name: 'Jack' } }));
    await assertFails(removePurchase(P.ceo1, { extra: { 'purchases.p1.quantity': 5 } }));
    await assertSucceeds(removePurchase(ph.partner));
    await assertSucceeds(removePurchase(P.ceo1, { id: 'p1', bought: 5 }));
    await assertSucceeds(deleteDoc(c1('machineBills', 'M-0001~p1')(as(P.ceo1))));
    // The first purchase is the entry itself: no bought below it, and Buy
    // more still works afterwards, counting from it.
    await assertFails(
      updateDoc(c1('machines', 'M-0001')(as(P.ceo1)), { quantity: deleteField(), bought: 0 }),
    );
    await assertSucceeds(buyMore(ph.acct, { id: 'p3', bought: 12 }));
    await assertSucceeds(addIssue(ph.acct, { quantity: 12 }));
  });

  test("a later purchase's bill: with it or later, for a real purchase only", async () => {
    await assertFails(buyMore(ph.acct, { bill: bill(ph.acct, 900 * 1024) }));
    await assertSucceeds(buyMore(ph.acct, { bill: bill(ph.acct) }));
    await assertFails(setDoc(c1('machineBills', 'M-0001~p1')(as(ph.acct)), bill(ph.acct)));
    await assertFails(setDoc(c1('machineBills', 'M-0001~nope')(as(ph.acct)), bill(ph.acct)));
    await assertFails(setDoc(c1('machineBills', 'M-0009~p1')(as(ph.acct)), bill(ph.acct)));
    await assertSucceeds(buyMore(ph.acct, { id: 'p2', bought: 19 }));
    await assertFails(setDoc(c1('machineBills', 'M-0001~p2')(as(ph.viewer)), bill(ph.viewer)));
    await assertSucceeds(setDoc(c1('machineBills', 'M-0001~p2')(as(ph.acct)), bill(ph.acct)));
    await assertSucceeds(getDoc(c1('machineBills', 'M-0001~p2')(as(ph.viewer))));
    await assertFails(getDoc(c1('machineBills', 'M-0001~p2')(as(ph.sup))));
  });

  describe('joining one entry into another', () => {
    beforeEach(() =>
      seed(async (db) => {
        await setDoc(c1('counters', 'machines')(db), { last: 3 });
        const entry = (name, quantity) => ({
          name,
          quantity,
          purchaseDate: '2026-11-02',
          totalPrice: 1000,
          byPhone: P.acc1,
          byName: 'Meena',
          at: new Date(),
        });
        await setDoc(c1('machines', 'M-0002')(db), entry('Drill machines', 2));
        await setDoc(c1('machines', 'M-0003')(db), {
          ...entry('Drill', 1),
          joinedIds: [],
        });
      }),
    );

    /** M-0002 into M-0001, both sides in one write, as the app does. */
    const join = (phone, { into = {}, from = { joinedInto: 'M-0001' } } = {}) => {
      const db = as(phone);
      const batch = writeBatch(db);
      if (into) {
        batch.update(c1('machines', 'M-0001')(db), {
          joinedIds: ['M-0002'],
          lastJoinedId: 'M-0002',
          bought: 7,
          ...into,
        });
      }
      if (from) batch.update(c1('machines', 'M-0002')(db), from);
      return batch.commit();
    };

    test('only director access joins, both sides at once, counting every machine', async () => {
      await assertFails(join(ph.acct));
      await assertFails(join(ph.viewer));
      await assertFails(join(P.ceo2));
      await assertFails(join(P.ceo1, { into: { bought: 8 } }));
      await assertFails(join(P.ceo1, { into: { joinedIds: ['M-0002', 'M-0003'] } }));
      await assertFails(join(P.ceo1, { into: { name: 'Drill' } }));
      await assertFails(join(P.ceo1, { into: null }));
      await assertFails(join(P.ceo1, { from: null }));
      await assertFails(join(P.ceo1, { from: { joinedInto: 'M-0001', name: 'x' } }));
      await assertSucceeds(join(P.ceo1));
    });

    test('after joining: issued and bought from the kind, not the old entry', async () => {
      await assertSucceeds(join(P.ceo1));
      await assertFails(addIssue(ph.acct, { machineId: 'M-0002', machineName: 'Drill machines' }));
      await assertSucceeds(addIssue(ph.acct, { quantity: 7 }));
      await assertFails(addIssue(ph.acct, { quantity: 8 }));
      // Buying more counts from 7.
      await assertFails(buyMore(ph.acct, { bought: 12 }));
      await assertSucceeds(buyMore(ph.acct, { bought: 14 }));
      await assertFails(
        updateDoc(c1('machines', 'M-0002')(as(ph.acct)), {
          'purchases.p1': {
            quantity: 1,
            date: today,
            totalPrice: 1,
            byPhone: ph.acct,
            byName: 'Meena',
            at: serverTimestamp(),
          },
          lastPurchaseId: 'p1',
          bought: 3,
        }),
      );
      // Neither can be joined again into something else, nor M-0002 back.
      const db = as(P.ceo1);
      const again = writeBatch(db);
      again.update(c1('machines', 'M-0003')(db), {
        joinedIds: ['M-0002'],
        lastJoinedId: 'M-0002',
        bought: 3,
      });
      again.update(c1('machines', 'M-0002')(db), { joinedInto: 'M-0003' });
      await assertFails(again.commit());
    });

    test('an entry that took others in brings them along', async () => {
      // M-0002 into M-0003 first, then M-0003 into M-0001.
      const db = as(P.ceo1);
      const first = writeBatch(db);
      first.update(c1('machines', 'M-0003')(db), {
        joinedIds: ['M-0002'],
        lastJoinedId: 'M-0002',
        bought: 3,
      });
      first.update(c1('machines', 'M-0002')(db), { joinedInto: 'M-0003' });
      await assertSucceeds(first.commit());
      const second = (joinedIds, bought) => {
        const b = writeBatch(db);
        b.update(c1('machines', 'M-0001')(db), {
          joinedIds,
          lastJoinedId: 'M-0003',
          bought,
        });
        b.update(c1('machines', 'M-0003')(db), { joinedInto: 'M-0001' });
        return b.commit();
      };
      await assertFails(second(['M-0003'], 8));
      await assertFails(second(['M-0003', 'M-0002'], 6));
      await assertSucceeds(second(['M-0003', 'M-0002'], 8));
    });
  });
});

describe('machinery chat (Phase 21)', () => {
  const c1 = (...path) => (db) => doc(db, 'companies', 'c1', ...path);
  const today = new Date().toISOString().slice(0, 10);
  const ADD = [...SEE_ONLY, 'machinery.see', 'machinery.add'];

  beforeEach(async () => {
    await seedCompany();
    await seed(async (db) => {
      await setDoc(c1('designations', 'acct')(db), {
        name: 'Accountant',
        access: 'accountant',
        perms: ADD,
      });
      await setDoc(doc(db, 'users', P.acc1), {
        companyId: 'c1',
        role: 'accountant',
        name: 'Meena',
        phone: P.acc1,
        teamIds: [],
        active: true,
        designationId: 'acct',
        perms: ADD,
      });
      // sup1 (Ravi) looks after Sales (t1), sup3 (Suresh) Site 2 (t2).
      await updateDoc(doc(db, 'users', P.sup1), { name: 'Ravi', teamIds: ['t1'] });
      await setDoc(doc(db, 'users', P.sup3), {
        companyId: 'c1',
        role: 'supervisor',
        name: 'Suresh',
        phone: P.sup3,
        teamIds: ['t2'],
        active: true,
      });
      await setDoc(c1('teams', 't2')(db), { name: 'Site 2' });
      await setDoc(c1('machines', 'M-0001')(db), {
        name: 'Drill',
        quantity: 5,
        bought: 5,
        purchaseDate: '2026-11-02',
        totalPrice: 42000,
        byPhone: P.acc1,
        byName: 'Meena',
        at: new Date(),
      });
      await setDoc(c1('machineNames', 'all')(db), { names: { 'M-0001': 'Drill' } });
      // Ravi asked for 3 drills for Sales.
      await setDoc(c1('chat', 'r1')(db), {
        kind: 'request',
        machineId: 'M-0001',
        machineName: 'Drill',
        quantity: 3,
        teamId: 't1',
        teamName: 'Sales',
        open: true,
        issued: 0,
        byPhone: P.sup1,
        byName: 'Ravi',
        byTitle: 'Supervisor',
        at: new Date(),
      });
    });
  });

  const text = (phone, extra = {}) => ({
    kind: 'text',
    text: 'I have 2 spare drills',
    byPhone: phone,
    byName: 'Someone',
    byTitle: 'Supervisor',
    at: serverTimestamp(),
    ...extra,
  });
  const send = (phone, extra) =>
    setDoc(doc(collection(as(phone), 'companies', 'c1', 'chat')), text(phone, extra));

  const ask = (phone, extra = {}) =>
    setDoc(doc(collection(as(phone), 'companies', 'c1', 'chat')), {
      kind: 'request',
      machineId: 'M-0001',
      machineName: 'Drill',
      quantity: 2,
      teamId: 't1',
      teamName: 'Sales',
      note: 'needed by Monday',
      open: true,
      issued: 0,
      byPhone: phone,
      byName: 'Ravi',
      byTitle: 'Supervisor',
      at: serverTimestamp(),
      ...extra,
    });

  /** The app's issue answering request r1: issue, request and Issued line. */
  const issueFor = (phone, { quantity = 3, to = P.sup1, toName = 'Ravi', requestId = 'r1', issued, open, line = {} } = {}) => {
    const db = as(phone);
    const issueRef = doc(collection(db, 'companies', 'c1', 'machineIssues'));
    const batch = writeBatch(db);
    batch.set(issueRef, {
      machineId: 'M-0001',
      machineName: 'Drill',
      quantity,
      date: today,
      supervisorPhone: to,
      supervisorName: toName,
      teamId: '',
      teamName: '',
      requestId,
      byPhone: phone,
      byName: 'Meena',
      at: serverTimestamp(),
    });
    const total = issued ?? quantity;
    batch.update(c1('chat', requestId)(db), {
      issued: total,
      open: open ?? total < 3,
      lastIssueId: issueRef.id,
    });
    batch.set(doc(collection(db, 'companies', 'c1', 'chat')), {
      kind: 'issued',
      requestId,
      issueId: issueRef.id,
      machineId: 'M-0001',
      machineName: 'Drill',
      quantity,
      toPhone: to,
      toName,
      teamName: '',
      byPhone: phone,
      byName: 'Meena',
      byTitle: 'Accountant',
      at: serverTimestamp(),
      ...line,
    });
    return batch.commit();
  };

  const cancel = (phone, id = 'r1', extra = {}) =>
    updateDoc(c1('chat', id)(as(phone)), {
      open: false,
      cancelledBy: phone,
      cancelledByName: 'Someone',
      cancelledAt: serverTimestamp(),
      ...extra,
    });

  test('everyone in the company reads and writes, as themselves', async () => {
    for (const phone of [P.ceo1, P.sup1, P.sup3, P.acc1]) {
      await assertSucceeds(getDoc(c1('chat', 'r1')(as(phone))));
      await assertSucceeds(send(phone));
    }
    // Not as someone else, not at another time.
    await assertFails(send(P.sup1, { byPhone: P.sup3 }));
    await assertFails(send(P.sup1, { at: new Date() }));
    // Not empty, not too long.
    await assertFails(send(P.sup1, { text: '  ' }));
    await assertFails(send(P.sup1, { text: 'x'.repeat(1001) }));
    await assertFails(send(P.sup1, { pinned: true }));
    // Not someone who left, or another firm.
    await assertFails(send(P.gone1));
    await assertFails(getDoc(c1('chat', 'r1')(as(P.gone1))));
    await assertFails(getDoc(c1('chat', 'r1')(as(P.ceo2))));
    await assertFails(send(P.ceo2));
  });

  test('nobody changes or deletes a message', async () => {
    await seed((db) => setDoc(c1('chat', 't1msg')(db), text(P.sup1, { at: new Date() })));
    for (const phone of [P.sup1, P.ceo1]) {
      await assertFails(updateDoc(c1('chat', 't1msg')(as(phone)), { text: 'changed' }));
      await assertFails(deleteDoc(c1('chat', 't1msg')(as(phone))));
    }
    await assertFails(deleteDoc(c1('chat', 'r1')(as(P.ceo1))));
    // A request's machine or quantity can't change either.
    await assertFails(updateDoc(c1('chat', 'r1')(as(P.sup1)), { quantity: 9 }));
  });

  test('a photo is sent with its message', async () => {
    const photo = (phone, size = 200 * 1024) => ({
      photo: Bytes.fromUint8Array(new Uint8Array(size)),
      byPhone: phone,
      at: serverTimestamp(),
    });
    const sendPhoto = (phone, { size, withMessage = true } = {}) => {
      const db = as(phone);
      const ref = doc(collection(db, 'companies', 'c1', 'chat'));
      const batch = writeBatch(db);
      if (withMessage) {
        batch.set(ref, { ...text(phone), photo: true });
      }
      batch.set(c1('chatPhotos', ref.id)(db), photo(phone, size));
      return batch.commit();
    };
    await assertSucceeds(sendPhoto(P.sup1));
    await assertSucceeds(
      setDoc(doc(collection(as(P.sup1), 'companies', 'c1', 'chat')), {
        kind: 'text',
        photo: true,
        byPhone: P.sup1,
        byName: 'Ravi',
        byTitle: 'Supervisor',
        at: serverTimestamp(),
      }),
    );
    await assertFails(sendPhoto(P.sup1, { size: 900 * 1024 }));
    await assertFails(sendPhoto(P.sup1, { withMessage: false }));
    // Not onto someone else's message, or one already sent.
    await assertFails(setDoc(c1('chatPhotos', 'r1')(as(P.sup1)), photo(P.sup1)));
  });

  test('supervisors ask for a machine on the names list, for their own team', async () => {
    await assertSucceeds(ask(P.sup1));
    await assertSucceeds(ask(P.sup1, { teamId: '', teamName: '' }));
    // Not a machine that isn't on the list, or under another name.
    await assertFails(ask(P.sup1, { machineId: 'M-0009' }));
    await assertFails(ask(P.sup1, { machineName: 'Big drill' }));
    // Not another supervisor's team.
    await assertFails(ask(P.sup1, { teamId: 't2', teamName: 'Site 2' }));
    // Starts open with nothing issued, 1 to 1,000 of them.
    await assertFails(ask(P.sup1, { open: false }));
    await assertFails(ask(P.sup1, { issued: 2 }));
    await assertFails(ask(P.sup1, { quantity: 0 }));
    await assertFails(ask(P.sup1, { quantity: 1001 }));
    // Only supervisors ask.
    await assertFails(ask(P.acc1, { teamId: '', teamName: '' }));
    await assertFails(ask(P.ceo1, { teamId: '', teamName: '' }));
  });

  test('an issue from the register answers the request, in the same write', async () => {
    // Fewer than asked: still open.
    await assertSucceeds(issueFor(P.acc1, { quantity: 2 }));
    let r = (await getDoc(c1('chat', 'r1')(as(P.sup1)))).data();
    assert.equal(r.issued, 2);
    assert.equal(r.open, true);
    // The rest: done.
    await assertSucceeds(issueFor(P.acc1, { quantity: 1, issued: 3 }));
    r = (await getDoc(c1('chat', 'r1')(as(P.sup1)))).data();
    assert.equal(r.open, false);
    // Once done, nothing more is counted.
    await assertFails(issueFor(P.acc1, { quantity: 1, issued: 4, open: false }));
  });

  test('a request is only marked issued by a real issue to whoever asked', async () => {
    // Without an issue entry.
    await assertFails(
      updateDoc(c1('chat', 'r1')(as(P.acc1)), { issued: 3, open: false, lastIssueId: 'x' }),
    );
    // Issued to someone else.
    await assertFails(issueFor(P.acc1, { to: P.sup3, toName: 'Suresh' }));
    // The wrong count, or done when it isn't.
    await assertFails(issueFor(P.acc1, { quantity: 2, issued: 3 }));
    await assertFails(issueFor(P.acc1, { quantity: 2, open: false }));
    // The Issued line must match the issue.
    await assertFails(issueFor(P.acc1, { line: { quantity: 5 } }));
    // Only those who issue machines.
    await assertFails(issueFor(P.sup1));
    await assertFails(issueFor(P.sup3));
    // The director can.
    await assertSucceeds(issueFor(P.ceo1));
  });

  test('the asker cancels; so does whoever deactivates them', async () => {
    await assertFails(cancel(P.sup3));
    await assertFails(cancel(P.acc1));
    await assertFails(cancel(P.sup1, 'r1', { cancelledBy: P.sup3 }));
    await assertSucceeds(cancel(P.sup1));
    // Once cancelled, it stays so.
    await assertFails(updateDoc(c1('chat', 'r1')(as(P.sup1)), { open: true }));
    await assertFails(cancel(P.sup1));
    await assertFails(issueFor(P.acc1));
    // The director cancels a leaver's request.
    await seed((db) =>
      setDoc(c1('chat', 'r2')(db), {
        kind: 'request', machineId: 'M-0001', machineName: 'Drill', quantity: 1,
        teamId: '', teamName: '', open: true, issued: 0,
        byPhone: P.sup3, byName: 'Suresh', byTitle: 'Supervisor', at: new Date(),
      }),
    );
    await assertSucceeds(cancel(P.ceo1, 'r2'));
  });

  test('the names list: kept by those who add machines, read by everyone', async () => {
    const names = (phone, value = { 'M-0001': 'Drill', 'M-0002': 'Mixer' }) =>
      setDoc(c1('machineNames', 'all')(as(phone)), { names: value });
    await assertSucceeds(names(P.acc1));
    await assertSucceeds(names(P.ceo1));
    await assertFails(names(P.sup1));
    await assertFails(setDoc(c1('machineNames', 'other')(as(P.acc1)), { names: {} }));
    await assertFails(setDoc(c1('machineNames', 'all')(as(P.acc1)), { names: {}, prices: {} }));
    await assertSucceeds(getDoc(c1('machineNames', 'all')(as(P.sup3))));
    await assertFails(getDoc(c1('machineNames', 'all')(as(P.gone1))));
  });

  test('everyone notes when they last opened the chat, on their own profile', async () => {
    await assertSucceeds(
      updateDoc(doc(as(P.sup1), 'users', P.sup1), { chatSeenAt: serverTimestamp() }),
    );
    await assertFails(updateDoc(doc(as(P.sup1), 'users', P.sup1), { chatSeenAt: new Date(0) }));
    await assertFails(
      updateDoc(doc(as(P.sup1), 'users', P.sup3), { chatSeenAt: serverTimestamp() }),
    );
  });
});
