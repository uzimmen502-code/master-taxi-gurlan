/**
 * Махфийлик тўлқини, 1-қисм (эга 2026-12-15, «ҳа»): storage.rules — ТЕЛЕФОН папкалари (`ads/`, `wholesale_products/`,
 * `profiles/`, `relatives/`, `dating/`, `tv_clips/`, `tv_profile/`, `tv_shop/`) да `list` ЁПИҚ, `get` (download URL,
 * метадата) — аввалгидек ҳаммага. Аввал `read` = `get` + `list`: рақамни билган кирмаган киши ҳам эганинг БАРЧА
 * файллари рўйхатини оларди (модерациядаги клиплар, қариндош/танишув расмлари). Илова Storage `list` чақирмайди.
 * Эга ёзуви (эски илова юклашлари) ўзгармаганини ҳам текширади; телефонсиз `tv_clips_u/`, `tv_profile_u/` — назорат.
 *
 * Rules ўзгариши ПАТЧ сифатида (жонли rules манбаи — бошқа worktree): патчни қўллаб, шу тестни ишга туширинг.
 *   STORAGE_RULES_FILE=<патчланган storage.rules> RULES_FILE=<патчланган firestore.rules> \
 *   firebase emulators:exec --only firestore,storage --project demo-<id> --config <cfg> \
 *     "node test/storage_phone_folders_list_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');

const ROOT = path.join(__dirname, '..', '..');
const STORAGE_RULES = process.env.STORAGE_RULES_FILE || path.join(ROOT, 'storage.rules');
const FS_RULES = process.env.RULES_FILE || path.join(ROOT, 'firestore.rules');
const [FS_HOST, FS_PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18180').split(':');
const [ST_HOST, ST_PORT] = (process.env.FIREBASE_STORAGE_EMULATOR_HOST || '127.0.0.1:19199').split(':');

const OWNER = '998911000031';
const OTHER = '998911000032';
const ADMIN = '998901110030';
const UID = 'Pz7QxR2mK9bT4wLs8VnD3cYh1J0b';

// Телефон папкалари ва эски иловадаги юклаш тури (`ads/`, `wholesale_products/` — расм; клип — видео/постер).
const PHONE_FOLDERS = ['ads', 'wholesale_products', 'profiles', 'relatives', 'dating', 'tv_clips', 'tv_profile', 'tv_shop'];

const results = [];
async function check(name, fn) {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
}

async function main() {
  const env = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-storage-phone-list',
    firestore: { rules: fs.readFileSync(FS_RULES, 'utf8'), host: FS_HOST, port: Number(FS_PORT) },
    storage: { rules: fs.readFileSync(STORAGE_RULES, 'utf8'), host: ST_HOST, port: Number(ST_PORT) },
  });
  console.log(`storage rules: ${STORAGE_RULES}`);
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().collection('users').doc(ADMIN).set({ role: 'admin' });
    for (const f of PHONE_FOLDERS) {
      await ctx.storage().ref(`${f}/${OWNER}/seed_a.jpg`).put(new Uint8Array(16), { contentType: 'image/jpeg' });
      await ctx.storage().ref(`${f}/${OWNER}/seed_b.jpg`).put(new Uint8Array(16), { contentType: 'image/jpeg' });
    }
    await ctx.storage().ref(`tv_clips/${OWNER}/1700000000000_pending.mp4`).put(new Uint8Array(16), { contentType: 'video/mp4' });
    await ctx.storage().ref(`tv_clips_u/${UID}/1_a.mp4`).put(new Uint8Array(16), { contentType: 'video/mp4' });
  });

  const ctxOf = (uid, phone) => env.authenticatedContext(uid, phone ? { phone_number: `+${phone}` } : {});
  const owner = () => ctxOf(`uid_${OWNER}`, OWNER).storage();
  const other = () => ctxOf(`uid_${OTHER}`, OTHER).storage();
  const admin = () => ctxOf(`uid_${ADMIN}`, ADMIN).storage();
  const anon = () => ctxOf('anon_session_9', null).storage();
  const unauth = () => env.unauthenticatedContext().storage();

  for (const f of PHONE_FOLDERS) {
    await check(`${f}/: get (download URL, метадата) — кирмаган ва бегона ҳам ўқийди (аввалгидек)`, async () => {
      await assertSucceeds(unauth().ref(`${f}/${OWNER}/seed_a.jpg`).getDownloadURL());
      await assertSucceeds(unauth().ref(`${f}/${OWNER}/seed_a.jpg`).getMetadata());
      await assertSucceeds(other().ref(`${f}/${OWNER}/seed_b.jpg`).getDownloadURL());
    });
    await check(`${f}/: телефон папкаси рўйхати — кирмаган, аноним, бегона, эганинг ўзи — РАД`, async () => {
      await assertFails(unauth().ref(`${f}/${OWNER}`).listAll());
      await assertFails(unauth().ref(`${f}/${OWNER}`).list({ maxResults: 10 }));
      await assertFails(anon().ref(`${f}/${OWNER}`).listAll());
      await assertFails(other().ref(`${f}/${OWNER}`).listAll());
      await assertFails(owner().ref(`${f}/${OWNER}`).listAll());
    });
    await check(`${f}/: илдиз рўйхати (барча телефон папкалари) — кирмаган ва кирган — РАД`, async () => {
      await assertFails(unauth().ref(f).listAll());
      await assertFails(other().ref(f).list({ maxResults: 10 }));
    });
  }

  await check('эски илова юклашлари ўзгаришсиз: эга ўз телефон папкасига ёзади, бегона — йўқ', async () => {
    const img = (st, p) => st.ref(p).put(new Uint8Array(1024), { contentType: 'image/jpeg' });
    for (const f of PHONE_FOLDERS) {
      await assertSucceeds(img(owner(), `${f}/${OWNER}/new_${f}.jpg`));
      await assertFails(img(other(), `${f}/${OWNER}/evil_${f}.jpg`));
    }
    await assertSucceeds(owner().ref(`tv_clips/${OWNER}/1700000000001_new.mp4`)
      .put(new Uint8Array(1024), { contentType: 'video/mp4' }));
  });
  await check('эга ўз файлини ўчиради (deleteOwnClip) — ўзгаришсиз; бегона — рад', async () => {
    await assertFails(other().ref(`tv_clips/${OWNER}/seed_a.jpg`).delete());
    await assertSucceeds(owner().ref(`tv_clips/${OWNER}/seed_a.jpg`).delete());
  });
  await check('назорат: телефонсиз tv_clips_u/ — get очиқ, list ёпиқ (телефонсиз лента патчи)', async () => {
    await assertSucceeds(unauth().ref(`tv_clips_u/${UID}/1_a.mp4`).getDownloadURL());
    await assertFails(unauth().ref(`tv_clips_u/${UID}`).listAll());
  });
  await check('назорат: админ ҳам SDK орқали рўйхат олмайди (сервер — Admin SDK, rules\'дан ташқари)', async () => {
    await assertFails(admin().ref(`tv_clips/${OWNER}`).listAll());
  });

  await env.cleanup();
  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} storage phone-folder list rules checks passed.`);
  if (failed) process.exitCode = 1;
}

main().catch((e) => { console.error('FATAL', e); process.exitCode = 1; });
