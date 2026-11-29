/**
 * «Яқинларингизни таклиф қилинг» эслатмаларига аввал рўйхатдан ўтганларни қўшиш (эга 2026-11-30): бошланғич кун —
 * бугун, кейин 1, 3, 5, 7, 10-кун. Мавжуд ҳолат ҳужжати бўлса — тегилмайди (идемпотент).
 *   node functions/tools/enroll_family_invite_reminders.js           — DRY-RUN
 *   node functions/tools/enroll_family_invite_reminders.js --apply   — ёзади
 */
'use strict';
const admin = require('firebase-admin');
const fl = require('../family_links');
const APPLY = process.argv.includes('--apply');
admin.initializeApp({ credential: admin.credential.cert(require(process.env.AVA_SERVICE_ACCOUNT || 'D:/projects/ava_gurlan/functions/service-account.json')) });
const db = admin.firestore();
(async () => {
  const today = fl.dayKeyOf(Date.now());
  const users = await db.collection('users').select().get();
  const keys = [...new Set(users.docs.map((d) => [fl.personKeyOf(d.id), d.id]).filter((x) => x[0]).map((x) => JSON.stringify(x)))].map((x) => JSON.parse(x));
  let created = 0, existing = 0;
  for (const [key, docId] of keys) {
    const ref = db.collection(fl.INVITE_REMINDERS).doc(key);
    if ((await ref.get()).exists) { existing++; continue; }
    created++;
    if (APPLY) await ref.create({ personKey: key, userDocId: docId, anchorDay: today, step: 0, nextDueDay: fl.reminderNextDue(today, 0), source: 'backfill_2026_11_30', createdAt: admin.firestore.FieldValue.serverTimestamp(), updatedAt: admin.firestore.FieldValue.serverTimestamp() });
  }
  console.log(JSON.stringify({ users: users.size, persons: keys.length, created, existing, anchorDay: today, firstDue: fl.reminderNextDue(today, 0), apply: APPLY }));
})().catch((e) => { console.error('FAILED:', e.message); process.exit(1); });
