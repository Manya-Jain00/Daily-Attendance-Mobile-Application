import assert from 'node:assert/strict';
import { test } from 'node:test';

import { recipients } from './alerts.js';
import { dayInIndia, endedPeriods, periodName, periodsToLock, reminder } from './periods.js';

const none = new Map();

test('10 AM in India is the same day there', () => {
  assert.equal(dayInIndia(new Date('2027-01-01T04:30:00Z')), '2027-01-01');
  assert.equal(dayInIndia(new Date('2026-12-31T19:00:00Z')), '2027-01-01');
});

test('the 1st names the half month before it, the 16th the first half', () => {
  assert.deepEqual(periodsToLock('2027-01-01', none), ['2026-12-2']);
  assert.equal(periodName('2026-12-2'), '16–31 December');
  assert.equal(periodsToLock('2027-01-16', none)[0], '2027-01-1');
  assert.equal(periodName('2027-01-1'), '1–15 January');
  assert.equal(periodName('2027-02-2'), '16–28 February');
  assert.equal(periodName('2028-02-2'), '16–29 February');
  assert.equal(periodName('2027-04-2'), '16–30 April');
});

test('no reminders for periods from before this was released', () => {
  assert.deepEqual(endedPeriods('2026-12-16'), []);
  assert.deepEqual(endedPeriods('2026-12-31'), []);
});

test('nothing when everything is locked; an older open one is named', () => {
  const locked = { locked: true, saving: false };
  assert.deepEqual(
    periodsToLock('2027-01-16', new Map([['2026-12-2', locked], ['2027-01-1', locked]])),
    [],
  );
  assert.deepEqual(periodsToLock('2027-01-16', new Map([['2027-01-1', locked]])), ['2026-12-2']);
  // Unlocked again, or a lock that never finished: still to be locked.
  assert.deepEqual(
    periodsToLock('2027-01-16', new Map([
      ['2026-12-2', { locked: false }],
      ['2027-01-1', { locked: true, saving: true }],
    ])),
    ['2027-01-1', '2026-12-2'],
  );
});

test('a new firm is not asked about periods from before it joined', () => {
  assert.deepEqual(periodsToLock('2027-03-01', none, '2027-02-20'), ['2027-02-2']);
  assert.deepEqual(periodsToLock('2027-03-01', none, '2027-02-15'), ['2027-02-2', '2027-02-1']);
});

test('what it says', () => {
  assert.equal(
    reminder(['2026-12-2']).body,
    "16–31 December isn't locked. Check it, pay the workers, then lock it.",
  );
  assert.equal(
    reminder(['2027-01-1', '2026-12-2']).body,
    "1–15 January isn't locked. Check it, pay the workers, then lock it. "
      + 'Also not locked: 16–31 December.',
  );
});

test('goes to every active director access, nobody else', () => {
  const people = [
    { phone: 'a', role: 'director', active: true, companyId: 'c1' },
    { phone: 'b', role: 'director', active: true, companyId: 'c1' },
    { phone: 'c', role: 'director', active: false, companyId: 'c1' },
    { phone: 'd', role: 'accountant', active: true, companyId: 'c1' },
    { phone: 'e', role: 'supervisor', active: true, companyId: 'c1' },
  ];
  assert.deepEqual(recipients(people, 'c1'), ['a', 'b']);
});
