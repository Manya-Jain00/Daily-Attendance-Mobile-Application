// Which pay periods the reminder to lock names, and what it says (Phase 25).
// Kept apart from index.js so it can be tested without Firebase.
//
// A period is '2026-12-1' (1st to 15th) or '2026-12-2' (16th to the end), as
// in the app (lib/core/models/pay_period.dart). Days are 'yyyy-MM-dd'.

/** Periods before this one (before Phase 25) can simply be left open. */
export const FIRST_PERIOD = '2026-12-2';

const MONTHS = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July',
  'August', 'September', 'October', 'November', 'December',
];

/** The date in India at [time]. */
export function dayInIndia(time) {
  return new Date(time.getTime() + 330 * 60000).toISOString().slice(0, 10);
}

/** The period before [period]. */
function previous(period) {
  const [year, month, half] = period.split('-').map(Number);
  if (half === 2) return `${period.slice(0, 7)}-1`;
  const [y, m] = month === 1 ? [year - 1, 12] : [year, month - 1];
  return `${y}-${String(m).padStart(2, '0')}-2`;
}

function lastDayOf(period) {
  const [year, month, half] = period.split('-').map(Number);
  return half === 1 ? 15 : new Date(Date.UTC(year, month, 0)).getUTCDate();
}

/** "16–31 December". */
export function periodName(period) {
  const [, month, half] = period.split('-').map(Number);
  return `${half === 1 ? 1 : 16}–${lastDayOf(period)} ${MONTHS[month - 1]}`;
}

/** The periods over by [today], newest first, from FIRST_PERIOD on. */
export function endedPeriods(today) {
  const ended = [];
  const current = `${today.slice(0, 7)}-${Number(today.slice(8)) <= 15 ? 1 : 2}`;
  for (let p = previous(current); p >= FIRST_PERIOD; p = previous(p)) ended.push(p);
  return ended;
}

/**
 * The ended periods not locked, newest first. [saved] is payPeriods by ID (a
 * lock that didn't finish still counts as open); none from before the company
 * was set up on [since].
 */
export function periodsToLock(today, saved, since = null) {
  return endedPeriods(today).filter((p) => {
    const lastDay = `${p.slice(0, 7)}-${lastDayOf(p)}`;
    if (since && lastDay < since) return false;
    const now = saved.get(p);
    return !(now?.locked === true && now.saving !== true);
  });
}

/** The notification for the [open] periods, newest first. */
export function reminder(open) {
  const [latest, ...older] = open.map(periodName);
  const also = older.length === 0 ? '' : ` Also not locked: ${older.join(', ')}.`;
  return {
    title: 'Lock the pay period',
    body: `${latest} isn't locked. Check it, pay the workers, then lock it.${also}`,
  };
}
