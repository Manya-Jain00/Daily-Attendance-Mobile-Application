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

// ---- Machinery chat (Phase 21) ---------------------------------------------

/** "Ravi (Team B)", or "Ravi" with no team. */
function who(name, teamName) {
  return teamName ? `${name} (${teamName})` : name;
}

/**
 * The notification for a chat message: a request goes to everyone, an
 * ordinary message too, and an "Issued" line to the supervisor who asked.
 */
export function chatMessage(m) {
  const by = m.byName ? m.byName : formatPhone(m.byPhone);
  if (m.kind === 'request') {
    return {
      title: `${who(by, m.teamName)} asks for ${m.quantity} × ${m.machineName}`,
      body: m.note ? m.note : 'Machinery chat: tap to see the requests.',
    };
  }
  if (m.kind === 'issued') {
    return {
      title: `Your ${m.quantity} × ${m.machineName} issued`,
      body: `Issued to you by ${by}.`,
    };
  }
  return {
    title: by,
    body: m.text ? m.text : 'Sent a photo.',
  };
}

/**
 * Who a chat message goes to. [people] are { phone, active, companyId }
 * from users/ in the company. Not the sender; an issued line only to the
 * supervisor it was issued to.
 */
export function chatRecipients(people, companyId, m) {
  return people
    .filter(
      (p) =>
        p.companyId === companyId &&
        p.active === true &&
        p.phone !== m.byPhone &&
        (m.kind !== 'issued' || p.phone === m.toPhone),
    )
    .map((p) => p.phone);
}
