// What the phone notification says, and who gets it. Kept apart from
// index.js so it can be tested without Firebase.

/** "+919876543210" as "98765 43210", like the app shows it. */
export function formatPhone(phone) {
  const d = String(phone ?? '').replace(/^\+91/, '');
  return /^[0-9]{10}$/.test(d) ? `${d.slice(0, 5)} ${d.slice(5)}` : String(phone ?? '');
}

/** The notification for an alert, as the Alerts list words it. */
export function alertMessage(note) {
  const deleted = note.kind === 'deleted';
  const by = note.byName ? note.byName : formatPhone(note.byPhone);
  return {
    title: deleted ? 'Deleted' : 'Deactivated',
    body: `${note.empName} (${note.empId}) ${deleted ? 'deleted' : 'deactivated'} by ${by}`,
  };
}

/**
 * The numbers to tell: the company's active director access, except whoever
 * made the change (they know). [people] are { phone, role, active,
 * companyId } from users/.
 */
export function recipients(people, companyId, byPhone) {
  return people
    .filter(
      (p) =>
        p.companyId === companyId &&
        p.role === 'director' &&
        p.active === true &&
        p.phone !== byPhone,
    )
    .map((p) => p.phone);
}

/** Errors meaning the address is gone (app removed, data cleared). */
export function isDeadToken(code) {
  return (
    code === 'messaging/registration-token-not-registered' ||
    code === 'messaging/invalid-registration-token'
  );
}

/** [items] in groups of [size] (Firestore's "in" takes at most 30). */
export function chunks(items, size) {
  const out = [];
  for (let i = 0; i < items.length; i += size) out.push(items.slice(i, i + size));
  return out;
}
