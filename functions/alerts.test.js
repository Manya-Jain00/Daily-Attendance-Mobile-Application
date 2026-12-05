import assert from 'node:assert/strict';
import { test } from 'node:test';

import { alertMessage, chunks, formatPhone, isDeadToken, recipients } from './alerts.js';

test('words a deactivation like the Alerts list', () => {
  assert.deepEqual(
    alertMessage({ kind: 'deactivated', empId: 'E14', empName: 'Asha', byName: 'Meena', byPhone: '+919000000021' }),
    { title: 'Deactivated', body: 'Asha (E14) deactivated by Meena' },
  );
});

test('a deletion, and a person with no name shows their number', () => {
  assert.deepEqual(
    alertMessage({ kind: 'deleted', empId: 'E3', empName: 'Ravi', byName: '', byPhone: '+919876543210' }),
    { title: 'Deleted', body: 'Ravi (E3) deleted by 98765 43210' },
  );
  assert.equal(formatPhone('+919876543210'), '98765 43210');
});

test('tells active director access in the company, not whoever did it', () => {
  const people = [
    { phone: 'a', role: 'director', active: true, companyId: 'c1' },
    { phone: 'b', role: 'director', active: true, companyId: 'c1' },
    { phone: 'c', role: 'director', active: false, companyId: 'c1' },
    { phone: 'd', role: 'accountant', active: true, companyId: 'c1' },
    { phone: 'e', role: 'director', active: true, companyId: 'c2' },
  ];
  assert.deepEqual(recipients(people, 'c1', 'b'), ['a']);
  assert.deepEqual(recipients(people, 'c1', 'd'), ['a', 'b']);
});

test('dead addresses and groups of 30', () => {
  assert.ok(isDeadToken('messaging/registration-token-not-registered'));
  assert.ok(!isDeadToken('messaging/internal-error'));
  assert.deepEqual(chunks([1, 2, 3, 4, 5], 2), [[1, 2], [3, 4], [5]]);
});
