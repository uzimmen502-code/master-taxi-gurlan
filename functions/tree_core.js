/**
 * Шажара (насаб дарахти) ядроси — умумий сервер ёрдамчилари (S1 «AVA оилавий тармоғи»; эга 2026-12-24 «розиман»,
 * «ҳа, албатта бошла»).
 *
 * index.js'дан КЎЧИРИЛДИ (нусха эмас, хулқ ўзгармаган — алоҳида refactor commit): профил → «Мен» синхрони,
 * S0 хавфсизлик ёрдамчилари (бегона тугун, AVA ҳисобига уланган тугун қулфи, 3 тилда хато матнлари), тарих ёзуви,
 * `getAll` бўлаклари, backfill, redirect / шахсий рўйхат ҳаволалари / snapshot, `ensureTreeForUid`.
 * Тугун (`tree_persons`), тарих ва redirect'ларни ФАҚАТ сервер ёзади (rules — клиентга ёпиқ).
 *
 * Боғлиқликлар (index.js беради): `db`, `admin`, `functions`, `canonicalUid` (телефон → 998… калит),
 * `isUserProfileReady` (профил исми ≥ 2 ҳарф).
 */
'use strict';

function makeTreeCore({ db, admin, functions, canonicalUid, isUserProfileReady }) {
  function parseBirthDateValue(raw) {
    if (!raw) return null;
    if (raw.toDate && typeof raw.toDate === 'function') return raw;
    if (raw._seconds != null) {
      return admin.firestore.Timestamp.fromMillis(raw._seconds * 1000);
    }
    const s = String(raw).trim();
    const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s);
    if (!m) return null;
    const d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
    if (Number.isNaN(d.getTime())) return null;
    return admin.firestore.Timestamp.fromDate(d);
  }

  function profileAddressLine(u) {
    const addr = u.address;
    if (typeof addr === 'string') return addr.trim();
    if (addr && typeof addr === 'object') {
      return [addr.mfy, addr.street, addr.house, addr.district]
        .map((x) => String(x || '').trim())
        .filter(Boolean)
        .join(', ');
    }
    return String(u.legacyAddress || '').trim();
  }

  function profileSelfFields(u) {
    const name = String(u.name || u.fullName || u.displayName || 'Мен').trim() || 'Мен';
    const phoneRaw = String(u.phone || u.phoneDigits || '').trim();
    const phoneDigits = canonicalUid(phoneRaw);
    return {
      fullName: name,
      photoUrl: String(u.photoUrl || u.avatar || ''),
      gender: String(u.gender || ''),
      birthDate: parseBirthDateValue(u.birthDate),
      phone: phoneRaw || phoneDigits,
      address: profileAddressLine(u),
      relationDegree: 'Мен',
      isSelf: true,
    };
  }

  function profileSelfFieldsChanged(before, after) {
    if (!before) return true;
    const keys = [
      'name', 'fullName', 'displayName', 'gender', 'birthDate',
      'photoUrl', 'avatar', 'phone', 'phoneDigits', 'legacyAddress',
    ];
    if (keys.some((k) => String(before[k] ?? '') !== String(after[k] ?? ''))) {
      return true;
    }
    return JSON.stringify(before.address || null)
      !== JSON.stringify(after.address || null);
  }

  /** Profildan «Мен» yozuvini relatives/people + tree_persons bilan sinxronlash.
   * [knownComponentId] — чақирувчи `users/{uid}`ни шу чақирувда ўқиган бўлса (ensureMyTree): қайта ўқилмайди
   * (эга 2026-12-15). Берилмаса — аввалгидек ўқилади.
   * `users.treePersonId` бошқа одамнинг тугунини кўрсатса (аудит H2; эга 2026-12-24 «буни чекла») — ҲЕЧ НАРСА
   * ёзилмайди ([treeSelfNodeIsMine]). Тугун шахсий ёзув билан БИТТА getAll'да ўқилади (сўровлар сони аввалгидек).
   * Истисно (шарҳ 2026-12-24): тугунни ШУ одам яратган (`createdBy`, фақат сервер ёзади) ва унинг «Мен» ёзуви шу id'да
   * (`isSelf: true` — клиент ёза олмайди, фақат шу синхрон) бўлса — бу унинг ўз «Мен»и: деплойдан олдин (эски код)
   * бошқа одам эгаллаб олган бўлса ҳам эгаси қайтариб олади (янги тўсиқлар ҳужумчини ҳимоя қилмасин). */
  async function syncSelfRelativePerson(uid, selfId, u, knownComponentId = '') {
    if (!selfId || !u || !isUserProfileReady(u)) return;
    const fields = profileSelfFields(u);
    const ref = db.collection('relatives').doc(uid).collection('people').doc(selfId);
    const nodeRef = db.collection('tree_persons').doc(selfId);
    const [snap, nodeSnap] = await db.getAll(ref, nodeRef);
    const node = nodeSnap.exists ? (nodeSnap.data() || {}) : null;
    const ownSelf = !!node && node.createdBy === uid && snap.exists && (snap.data() || {}).isSelf === true;
    if (!treeSelfNodeIsMine(node, uid) && !ownSelf) {
      console.warn(JSON.stringify({
        module: 'tree', action: 'syncSelfRelativePerson', result: 'refused', errorCode: 'TREE_SELF_FOREIGN',
        user: uid.slice(-4), nodeId: treeLogId(selfId),
      }));
      return;
    }
    const mergeData = {
      ...fields,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    };
    if (!snap.exists) {
      mergeData.createdAt = admin.firestore.FieldValue.serverTimestamp();
    }
    await ref.set(mergeData, { merge: true });

    const componentId = knownComponentId
      || ((await db.collection('users').doc(uid).get()).data() || {}).treeComponentId
      || treeComponentIdFor(uid);
    await nodeRef.set({
      fullName: fields.fullName,
      photoUrl: fields.photoUrl,
      gender: fields.gender,
      birthDate: fields.birthDate,
      claimedBy: uid,
      ownerUid: uid,
      componentId,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
  }

  function treeComponentIdFor(uid) {
    return `cmp_${uid}`;
  }

  /// relatives/people hujjatidan ulashiladigan maydonlar (identity + bog'lanish).
  /// relationDegree/side/phone/address/notes — SHAXSIY (perspektivaga bog'liq),
  /// shu sabab global tugunga ko'chirilmaydi.
  function treeNodeFromRelative(d) {
    return {
      fullName: String(d.fullName || ''),
      photoUrl: String(d.photoUrl || ''),
      photoPath: String(d.photoPath || ''),
      gender: String(d.gender || ''),
      birthDate: d.birthDate || null,
      fatherId: d.fatherId || null,
      motherId: d.motherId || null,
      spouseId: d.spouseId || null,
    };
  }

  /// AVA ҳисобига уланган (claimedBy) тугунда фақат ЎЗИ ўзгартирадиган майдонлар (эга 2026-12-24 «йўқ», D-S2: исм ва
  /// туғилган сана; расм/жинс — PROPOSED, `syncSelfRelativePerson` уларни профилдан барибир қайта ёзади).
  /// Ота/она/турмуш ўртоғи боғланишлари — оила (компонент) ичида аввалгидек.
  const TREE_CLAIMED_LOCKED_FIELDS = Object.freeze([
    'fullName', 'firstName', 'lastName', 'patronymic', 'birthDate', 'photoUrl', 'photoPath', 'gender',
  ]);
  const TREE_CLAIMED_LOCKED_MESSAGES = Object.freeze({
    uz_Cyrl: "Бу одамнинг AVA'да ўз ҳисоби бор — исми ва туғилган санасини фақат ўзи ўзгартира олади.",
    uz_Latn: "Bu odamning AVA'da öz hisobi bor — ismi va tuğilgan sanasini faqat özi özgartira oladi.",
    ru: 'У этого человека есть свой аккаунт в AVA — имя и дату рождения может изменить только он сам.',
  });
  const TREE_DAY_MS = 24 * 3600 * 1000;

  /// Бегона тугун (аудит H1; эга 2026-12-24 «буни чекла»): бошқа одамники ВА ёзувчининг оиласида ([componentId]) эмас.
  function treeNodeIsForeign(node, uid, componentId) {
    return !!node && node.ownerUid !== uid && node.componentId !== componentId;
  }

  /// «Мен» тугуни шу одамникими (аудит H2): тугун йўқ, ёки `claimedBy === uid`, ёки `claimedBy` бўш ва `ownerUid === uid`.
  function treeSelfNodeIsMine(node, uid) {
    if (!node) return true;
    if (node.claimedBy) return node.claimedBy === uid;
    return node.ownerUid === uid;
  }

  /// Тугун [uid]дан бошқа одамнинг AVA ҳисобига уланганми.
  function treeClaimedByOther(node, uid) {
    return !!node && !!node.claimedBy && node.claimedBy !== uid;
  }

  /// [next] қулфланган майдонлардан қайсиларини ҲАҚИҚАТАН ўзгартиради (фақат [next]'да бор калитлар). Эски илова
  /// (TreeNodeEditScreen) ўзгартирмаса ҳам исмни «Фамилия Исм» тартибида қайта йиғади, санани қурилма вақт минтақасида
  /// қайта ўқийди (фарқ < 1 кун), `photoPath`'ни бўш юборади — булар ўзгариш эмас; исм қисмлари `fullName`'дан.
  /// Исм — сўзлар тўплами (тартибсиз, кичик ҳарф); бири иккинчисини тўлиқ ўз ичига олса ҳам ўзгариш эмас: профилдаги
  /// исм битта сўз («Malika») бўлса, эски илова фамилиясиз сақламайди ва қариндош фамилия ёзишга мажбур (шарҳ 2026-12-24).
  /// Ўзгармаган бўлса ҳам қулфланган майдонлар ЁЗИЛМАЙДИ ([omitTreeClaimedLocked]) — бу фақат хато/рухсат танлови.
  function treeClaimedLockChanges(cur, next) {
    const words = (s) => new Set(String(s || '').trim().toLowerCase().split(/\s+/).filter(Boolean));
    const within = (a, b) => [...a].every((w) => b.has(w));
    const msOf = (v) => {
      const t = parseBirthDateValue(v);
      return t ? t.toMillis() : null;
    };
    const out = [];
    if ('fullName' in next) {
      const a = words(cur.fullName);
      const b = words(next.fullName);
      if (!within(a, b) && !within(b, a)) out.push('fullName');
    }
    if ('birthDate' in next) {
      const a = msOf(cur.birthDate);
      const b = msOf(next.birthDate);
      if ((a == null) !== (b == null) || (a != null && Math.abs(a - b) >= TREE_DAY_MS)) out.push('birthDate');
    }
    for (const k of ['gender', 'photoUrl']) {
      if (k in next && String(next[k] || '') !== String(cur[k] || '')) out.push(k);
    }
    return out;
  }

  function omitTreeClaimedLocked(obj) {
    const out = { ...(obj || {}) };
    for (const k of TREE_CLAIMED_LOCKED_FIELDS) delete out[k];
    return out;
  }

  /// Логга id: FamilyLinks `link_<тел>_<тел>` каби id'даги телефон рақамлари яширилади (§24, PII).
  function treeLogId(id) {
    return String(id || '').replace(/\d{9,}/g, (d) => `…${d.slice(-4)}`);
  }

  /// `TREE_CLAIMED_LOCKED` (§25: ички код + 3 тилда матн). Log — ўзгармоқчи бўлган майдон номлари, қийматлар эмас.
  function treeClaimedLockedError(action, uid, nodeId, fields) {
    console.warn(JSON.stringify({
      module: 'tree', action, result: 'refused', errorCode: 'TREE_CLAIMED_LOCKED', user: uid.slice(-4),
      nodeId: treeLogId(nodeId), fields,
    }));
    return new functions.https.HttpsError('permission-denied', TREE_CLAIMED_LOCKED_MESSAGES.uz_Cyrl,
      { code: 'TREE_CLAIMED_LOCKED', messages: TREE_CLAIMED_LOCKED_MESSAGES });
  }

  /// Тугунни [uid] таҳрирлай оладими (saveTreeNode қоидаси): тугун бор ва оиласида ([myComp]) ёки эгаси/ҳисоби ўзи.
  /// Undo ҳам шу қоида билан (шарҳ 2026-12-24): тарихдаги амал ЖОРИЙ тугунга қаралади — улаш бекор қилингач бошқа
  /// оилага ўтган тугунга эски тарих ёзуви орқали ёзиб бўлмайди.
  function treeNodeEditable(node, uid, myComp) {
    return !!node && (node.componentId === myComp || node.ownerUid === uid || node.claimedBy === uid);
  }

  /// [uids]дан қайсилари ҲОЗИР [comp] оиласида (`users.treeComponentId`, йўқ бўлса `cmp_<uid>`). Бир getAll бўлаклари.
  async function treeUsersInComp(uids, comp) {
    const want = [...new Set((uids || []).filter(Boolean))];
    const ref = (id) => db.collection('users').doc(id);
    const snaps = await getDocsByPath(want.map(ref));
    const out = new Set();
    for (const id of want) {
      const s = snaps.get(ref(id).path);
      if (s && s.exists && ((s.data() || {}).treeComponentId || treeComponentIdFor(id)) === comp) out.add(id);
    }
    return out;
  }

  const TREE_FOREIGN_NODE_MESSAGES = Object.freeze({
    uz_Cyrl: 'Бу амални энди қайтариб бўлмайди — шажара ўзгарган (одам бошқа оилада).',
    uz_Latn: 'Bu amalni endi qaytarib bölmaydi — şajara özgargan (odam boşqa oilada).',
    ru: 'Это действие уже нельзя отменить — древо изменилось (человек в другой семье).',
  });

  /// `TREE_FOREIGN_NODE` (§25): тугун ёки одам энди чақирувчининг оиласида эмас. Log — id (телефон яширилган).
  function treeForeignNodeError(action, uid, nodeId) {
    console.warn(JSON.stringify({
      module: 'tree', action, result: 'refused', errorCode: 'TREE_FOREIGN_NODE', user: uid.slice(-4),
      nodeId: treeLogId(nodeId),
    }));
    return new functions.https.HttpsError('permission-denied', TREE_FOREIGN_NODE_MESSAGES.uz_Cyrl,
      { code: 'TREE_FOREIGN_NODE', messages: TREE_FOREIGN_NODE_MESSAGES });
  }

  /// Server maydonlarini (createdAt/updatedAt) snapshotdan olib tashlash.
  function stripServerFields(d) {
    const out = { ...(d || {}) };
    delete out.createdAt;
    delete out.updatedAt;
    return out;
  }

  /// tree_history yozuvi (audit + undo payload).
  async function writeTreeHistory(entry) {
    await db.collection('tree_history').add({
      type: entry.type,
      componentId: entry.componentId || '',
      actorUid: entry.actorUid || '',
      summary: entry.summary || '',
      data: entry.data || {},
      undone: false,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  }

  /// ensureMyTree backfill'ининг (tree_persons + телефон кузатувчилари) жорий версияси (эга 2026-12-15).
  /// Тўлиқ backfill муваффақиятли тугагач `users/{uid}.treeBackfillV` = шу қиймат; кейинги чақирувларда backfill
  /// ўтказилмайди — янги/ўзгарган қариндошни `onRelativePersonWrite` триггери tree_persons ва кузатувчиларга ёзади.
  /// Мавжуд `treeMigratedAt` белгиси бунга ЯРОҚСИЗ: у 06-30 (1ac22cab) дан бери ҲАР чақирувда ёзилган, жумладан
  /// кузатувчилар backfill'и (07-01, 7a9d4f3c) ва бўш майдонларни тўлдириш (07-06, ac2c7ca5) қўшилишидан олдин ҳам.
  /// Backfill мантиқи ўзгарса — версияни ошириш керак (ҳар фойдаланувчи бир марта қайта ўтади).
  const TREE_BACKFILL_VERSION = 1;
  const TREE_GET_ALL_CHUNK = 100;

  /// Ҳужжатларни `getAll` билан бўлаклаб ўқиш (такрор йўл бир марта). Натижа: йўл → snapshot.
  async function getDocsByPath(refs) {
    const uniq = [...new Map(refs.map((r) => [r.path, r])).values()];
    const out = new Map();
    for (let i = 0; i < uniq.length; i += TREE_GET_ALL_CHUNK) {
      const snaps = await db.getAll(...uniq.slice(i, i + TREE_GET_ALL_CHUNK));
      for (const s of snaps) out.set(s.ref.path, s);
    }
    return out;
  }

  /// relatives/{uid}/people → tree_persons/{xuddi shu id}: yo'q tugun yaratiladi, borida faqat BO'SH maydonlar
  /// to'ldiriladi. Tugunlar bitta getAll bilan (avval har qarindoshga ketma-ket get; ega 2026-12-15).
  /// Бегона тугунга (бошқа одамники ва бошқа оилада) тегилмайди; бошқа одам ҳисобига уланган тугуннинг шахсий
  /// майдонлари тўлдирилмайди (аудит H1; эга 2026-12-24 «буни чекла») — `treeBackfillV`ни клиент ёза олади.
  async function backfillTreePersons(uid, componentId, peopleDocs) {
    const nodeRef = (id) => db.collection('tree_persons').doc(id);
    const nodes = await getDocsByPath(peopleDocs.map((doc) => nodeRef(doc.id)));
    let migrated = 0;
    let foreign = 0;
    let batch = db.batch();
    let ops = 0;
    for (const doc of peopleDocs) {
      const ref = nodeRef(doc.id);
      const rel = doc.data() || {};
      const relativeFields = treeNodeFromRelative(rel);
      const existing = nodes.get(ref.path);
      if (!existing.exists) {
        batch.set(ref, {
          ...relativeFields,
          ownerUid: uid,
          componentId,
          createdBy: uid,
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        migrated++;
        ops++;
      } else {
        const cur = existing.data() || {};
        if (treeNodeIsForeign(cur, uid, componentId)) {
          foreign++;
          continue;
        }
        const locked = treeClaimedByOther(cur, uid);
        const patch = {};
        for (const [k, v] of Object.entries(relativeFields)) {
          if (v == null || v === '') continue;
          if (locked && TREE_CLAIMED_LOCKED_FIELDS.includes(k)) continue;
          const curVal = cur[k];
          if (curVal == null || curVal === '') patch[k] = v;
        }
        if (Object.keys(patch).length) {
          patch.updatedAt = admin.firestore.FieldValue.serverTimestamp();
          batch.set(ref, patch, { merge: true });
          migrated++;
          ops++;
        }
      }
      if (ops >= 400) {
        await batch.commit();
        batch = db.batch();
        ops = 0;
      }
    }
    if (ops > 0) await batch.commit();
    if (foreign) {
      console.warn(JSON.stringify({
        module: 'tree', action: 'ensureMyTree.backfill', result: 'skipped', errorCode: 'TREE_FOREIGN_NODE',
        user: uid.slice(-4), count: foreign,
      }));
    }
    return migrated;
  }

  /// Merge'dan keyin eski id → omon qolgan id (tree_redirects).
  async function resolveTreeRedirect(id) {
    if (!id) return id;
    const r = await db.collection('tree_redirects').doc(id).get();
    return r.exists ? (r.data().to || id) : id;
  }

  /// [resolveTreeRedirect] bir nechta id uchun — BITTA getAll (ega 2026-12-15: avval 4 ta ketma-ket get).
  /// Bo'sh id (null/'') o'qilmaydi va o'zicha qaytadi; takror id bir marta o'qiladi. Natija tartibi — kirish tartibi.
  async function resolveTreeRedirects(ids) {
    const want = [...new Set(ids.filter(Boolean))];
    const snaps = want.length
      ? await db.getAll(...want.map((id) => db.collection('tree_redirects').doc(id)))
      : [];
    const to = new Map(want.map((id, i) => [id, snaps[i].exists ? (snaps[i].data().to || id) : id]));
    return ids.map((id) => (id ? to.get(id) : id));
  }

  /// relatives/{uid}/people ichidagi eski id havolalarini yangi id ga o'zgartirish.
  /// Qaytadi: [{ ownerUid, personId, fields: ['fatherId', ...] }]
  async function rewriteRelativePersonRefs(ownerUid, fromId, toId) {
    if (!ownerUid || !fromId || !toId || fromId === toId) return [];
    const peopleSnap = await db.collection('relatives').doc(ownerUid)
      .collection('people').get();
    let batch = db.batch();
    let ops = 0;
    const changes = [];
    const flush = async () => {
      if (ops > 0) {
        await batch.commit();
        batch = db.batch();
        ops = 0;
      }
    };
    for (const doc of peopleSnap.docs) {
      const d = doc.data() || {};
      const upd = {};
      const fields = [];
      if (d.fatherId === fromId) { upd.fatherId = toId; fields.push('fatherId'); }
      if (d.motherId === fromId) { upd.motherId = toId; fields.push('motherId'); }
      if (d.spouseId === fromId) { upd.spouseId = toId; fields.push('spouseId'); }
      if (fields.length) {
        upd.updatedAt = admin.firestore.FieldValue.serverTimestamp();
        batch.set(doc.ref, upd, { merge: true });
        ops++;
        changes.push({ ownerUid, personId: doc.id, fields });
        if (ops >= 400) await flush();
      }
    }
    if (ops > 0) await flush();
    return changes;
  }

  /// Komponent a'zolarining shaxsiy ro'yxatlarida id almashtirish.
  async function rewriteComponentRelativeRefs(componentId, fromId, toId) {
    if (!componentId || !fromId || !toId || fromId === toId) return [];
    const us = await db.collection('users')
      .where('treeComponentId', '==', componentId).get();
    const all = [];
    for (const u of us.docs) {
      all.push(...await rewriteRelativePersonRefs(u.id, fromId, toId));
    }
    return all;
  }

  async function snapshotRelativePersonDoc(ownerUid, personId) {
    if (!ownerUid || !personId) return null;
    const ref = db.collection('relatives').doc(ownerUid)
      .collection('people').doc(personId);
    const snap = await ref.get();
    if (!snap.exists) return null;
    return {
      ownerUid,
      personId,
      data: stripServerFields(snap.data() || {}),
    };
  }

  async function restoreRelativePersonDoc(snapshot) {
    if (!snapshot?.ownerUid || !snapshot?.personId || !snapshot.data) return;
    await db.collection('relatives').doc(snapshot.ownerUid)
      .collection('people').doc(snapshot.personId).set({
        ...snapshot.data,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      }, { merge: true });
  }

  /// relatives ref o'zgarishlarini teskari yo'nalishda qaytarish.
  async function undoRelativeRefChanges(changes, toId, fromId) {
    if (!toId || !fromId || toId === fromId) return;
    let batch = db.batch();
    let ops = 0;
    const flush = async () => {
      if (ops > 0) {
        await batch.commit();
        batch = db.batch();
        ops = 0;
      }
    };
    for (const ch of (changes || [])) {
      const upd = {};
      for (const f of (ch.fields || [])) upd[f] = fromId;
      if (!Object.keys(upd).length) continue;
      upd.updatedAt = admin.firestore.FieldValue.serverTimestamp();
      batch.set(
        db.collection('relatives').doc(ch.ownerUid)
          .collection('people').doc(ch.personId),
        upd,
        { merge: true },
      );
      ops++;
      if (ops >= 400) await flush();
    }
    if (ops > 0) await flush();
  }

  /// relatives/people + photos subcollection o'chirish (Admin SDK).
  async function deleteRelativePersonDocAdmin(ownerUid, personId) {
    const ref = db.collection('relatives').doc(ownerUid)
      .collection('people').doc(personId);
    const snap = await ref.get();
    if (!snap.exists) return false;
    const photosSnap = await ref.collection('photos').get();
    let batch = db.batch();
    let ops = 0;
    const flush = async () => {
      if (ops > 0) {
        await batch.commit();
        batch = db.batch();
        ops = 0;
      }
    };
    for (const p of photosSnap.docs) {
      batch.delete(p.ref);
      ops++;
      if (ops >= 400) await flush();
    }
    batch.delete(ref);
    ops++;
    await flush();
    return true;
  }

  /// Foydalanuvchi uchun komponent + "Men" tugunini ta'minlash (inline, idempotent).
  async function ensureTreeForUid(uid) {
    const userRef = db.collection('users').doc(uid);
    const snap = await userRef.get();
    const u = snap.data() || {};
    const componentId = u.treeComponentId || treeComponentIdFor(uid);
    const updates = {};
    if (!u.treeComponentId) updates.treeComponentId = componentId;
    let selfId = u.treePersonId || null;
    if (!selfId) {
      const selfRef = db.collection('tree_persons').doc();
      selfId = selfRef.id;
      await selfRef.set({
        fullName: String(u.name || u.fullName || u.displayName || 'Мен'),
        photoUrl: String(u.photoUrl || u.avatar || ''),
        photoPath: '',
        gender: String(u.gender || ''),
        birthDate: u.birthDate || null,
        fatherId: null,
        motherId: null,
        spouseId: null,
        claimedBy: uid,
        ownerUid: uid,
        componentId,
        createdBy: uid,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      updates.treePersonId = selfId;
    }
    if (selfId && isUserProfileReady(u)) {
      await syncSelfRelativePerson(uid, selfId, u);
    }
    if (Object.keys(updates).length) await userRef.set(updates, { merge: true });
    return { componentId, selfId };
  }

  return {
    parseBirthDateValue, profileAddressLine, profileSelfFields, profileSelfFieldsChanged,
    syncSelfRelativePerson, treeComponentIdFor, treeNodeFromRelative, TREE_CLAIMED_LOCKED_FIELDS,
    TREE_CLAIMED_LOCKED_MESSAGES, TREE_DAY_MS, treeNodeIsForeign, treeSelfNodeIsMine,
    treeClaimedByOther, treeClaimedLockChanges, omitTreeClaimedLocked, treeLogId,
    treeClaimedLockedError, treeNodeEditable, treeUsersInComp, TREE_FOREIGN_NODE_MESSAGES,
    treeForeignNodeError, stripServerFields, writeTreeHistory, TREE_BACKFILL_VERSION,
    TREE_GET_ALL_CHUNK, getDocsByPath, backfillTreePersons, resolveTreeRedirect,
    resolveTreeRedirects, rewriteRelativePersonRefs, rewriteComponentRelativeRefs, snapshotRelativePersonDoc,
    restoreRelativePersonDoc, undoRelativeRefChanges, deleteRelativePersonDocAdmin, ensureTreeForUid,
  };
}

module.exports = { makeTreeCore };
