// Phone notifications of Alerts (Phase 10) and the machinery chat (Phase
// 21, sendChat below). Alerts (Phase 10): when a worker is deactivated
// (or deleted while active), the app writes companies/{id}/notes/{noteId} in
// the same write. This sends a notification to the phones of the company's
// active director access, other than whoever made the change. Phones are
// saved as devices/{token} by the app at login (see push_registration.dart).
//
// Runs in asia-south2 (Delhi), where the database is.

import { setGlobalOptions } from 'firebase-functions/v2';
import { onDocumentCreated } from 'firebase-functions/v2/firestore';
import { logger } from 'firebase-functions';
import { initializeApp } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import { getMessaging } from 'firebase-admin/messaging';

import {
  alertMessage,
  chatMessage,
  chatRecipients,
  chunks,
  isDeadToken,
  recipients,
} from './alerts.js';

setGlobalOptions({ region: 'asia-south2', maxInstances: 2, memory: '256MiB' });
initializeApp();

export const sendAlert = onDocumentCreated(
  'companies/{companyId}/notes/{noteId}',
  async (event) => {
    const note = event.data?.data();
    if (!note) return;
    const { companyId } = event.params;
    const db = getFirestore();

    const people = await db
      .collection('users')
      .where('companyId', '==', companyId)
      .where('role', '==', 'director')
      .get();
    const phones = recipients(
      people.docs.map((d) => ({ phone: d.id, ...d.data() })),
      companyId,
      note.byPhone,
    );
    if (phones.length === 0) return;

    await sendTo(db, phones, {
      ...alertMessage(note),
      data: { type: 'alert', companyId },
      tag: event.params.noteId,
      what: 'alert',
    });
  },
);

// The machinery chat (Phase 21): a request or a message goes to everyone
// active in the company but the sender; "Your drills were issued" only to
// the supervisor who asked. Tapping it opens the chat. The browser version
// gets none (no browser notifications yet).
export const sendChat = onDocumentCreated(
  'companies/{companyId}/chat/{messageId}',
  async (event) => {
    const message = event.data?.data();
    if (!message) return;
    const { companyId } = event.params;
    const db = getFirestore();

    const people = await db.collection('users').where('companyId', '==', companyId).get();
    const phones = chatRecipients(
      people.docs.map((d) => ({ phone: d.id, ...d.data() })),
      companyId,
      message,
    );
    await sendTo(db, phones, {
      ...chatMessage(message),
      data: { type: 'chat', companyId },
      tag: `chat-${event.params.messageId}`,
      what: 'chat',
    });
  },
);

/** Sends a notification to the phones saved under [phones]. */
async function sendTo(db, phones, { title, body, data, tag, what }) {
  if (phones.length === 0) return;
  const devices = [];
  for (const group of chunks(phones, 30)) {
    const snap = await db.collection('devices').where('phone', 'in', group).get();
    devices.push(...snap.docs);
  }
  if (devices.length === 0) return;

  const result = await getMessaging().sendEachForMulticast({
    tokens: devices.map((d) => d.id),
    notification: { title, body },
    data,
    android: { priority: 'high', notification: { tag } },
  });

  // Drop phones that no longer have the app.
  const dead = [];
  result.responses.forEach((r, i) => {
    if (!r.success && isDeadToken(r.error?.code)) dead.push(devices[i].ref);
  });
  await Promise.all(dead.map((ref) => ref.delete()));
  logger.info(`${what} sent`, {
    companyId: data.companyId,
    sent: result.successCount,
    failed: result.failureCount,
    removed: dead.length,
  });
}
