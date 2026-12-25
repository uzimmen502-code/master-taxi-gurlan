/**
 * Шажара (насаб дарахти) ядроси — умумий сервер ёрдамчилари (S1 «AVA оилавий тармоғи»; эга 2026-12-24 «розиман»,
 * «ҳа, албатта бошла»).
 *
 * index.js'дан КЎЧИРИЛДИ (нусха эмас, хулқ ўзгармаган — алоҳида refactor commit): профил → «Мен» синхрони,
 * S0 хавфсизлик ёрдамчилари (бегона тугун, AVA ҳисобига уланган тугун қулфи, 3 тилда хато матнлари), тарих ёзуви,
 * `getAll` бўлаклари, backfill, redirect / шахсий рўйхат ҳаволалари / snapshot, `ensureTreeForUid`.
 * S1 (commit 3): умумий майдонлар diff'и (`sameVal`, `treeSharedOf`), saveTreeNode 3 томонлама (`treeChangedFields`),
 * шахсий нусхалар синхрони (`syncPersonalCopies`, I4), syncSelf diff.
 * Тугун (`tree_persons`), тарих ва redirect'ларни ФАҚАТ сервер ёзади (rules — клиентга ёпиқ).
 *
 * Боғлиқликлар (index.js беради): `db`, `admin`, `functions`, `canonicalUid` (телефон → 998… калит),
 * `isUserProfileReady` (профил исми ≥ 2 ҳарф).
 */
'use strict';

const crypto = require('crypto');
const { ENGINE_V: TREE_ENGINE_V } = require('./tree_kinship');
const { codesV: TREE_CODES_V } = require('./tree_kinship_codes.json');
// Профилдаги туғилган сана матни ('ЙЙЙЙ-ОО-КК' ёки 'К.О.ЙЙЙЙ') — ЯГОНА қатъий ўқувчи (7-банд): бонус/ёш қисми ҳам шуни
// ишлатади, илованики билан бир хил (lib/core/utils/formatters.dart parseBirthDate).
const { parseBirthDate: parseProfileBirthDate } = require('./incentives');

/// Кўриниш кеш нусхаси (S1 §4.3, §7): `tree_components/{cid}` (meta) + `snap/{buildId}_{i}` (ихчам қаторлар бўлаклари).
const TREE_VIEW = Object.freeze({
  SCHEMA_V: 1, // ихчам қатор шакли ўзгарса +1 (эски нусхалар яроқсиз — тўлиқ қайта қуриш)
  PART_BYTES: 700 * 1024, // §4.3: бўлак ≤ ~700 KB (Firestore ҳужжати ≤ 1 MiB; JSON ҳажми юқоридан баҳо)
  LEASE_MS: 30 * 1000, // §7.5: тўлиқ қайта қуриш lease'и
  DELTA_MAX: 300, // бундан кўп ўзгарган тугун — тўлиқ қайта қуриш (бир сўровда чегара)
  LARGE: 2000, // §7.7: катта компонент — лог TREE_COMPONENT_LARGE (иш давом этади)
  REDIRECT_HOPS: 4, // осилган id'лар учун redirect занжири қадами
});

function makeTreeCore({ db, admin, functions, canonicalUid, isUserProfileReady, phoneGate = null }) {
  /// Сана қиймати → Timestamp ёки null. Timestamp — ўзи; `{_seconds}`; матн — профил шакллари ('ЙЙЙЙ-ОО-КК', 'К.О.ЙЙЙЙ')
  /// UTC ярим тунига (аввалги 'ЙЙЙЙ-ОО-КК' хулқи). Bug (2026-12-25): илова профилга доим 'КК.ОО.ЙЙЙЙ' ёзади, бу ерда эса
  /// фақат 'ЙЙЙЙ-ОО-КК' ўқиларди → профил санаси шажарадаги «Мен»га етиб бормас, ўз туғилган куни индекси яратилмасди.
  /// Қатъий календар: йўқ кун ('31.02.1990', '1990-02-31') — null (аввал 'ЙЙЙЙ-ОО-КК' да кейинги ойга сурилиб кетарди).
  function parseBirthDateValue(raw) {
    if (!raw) return null;
    if (raw.toDate && typeof raw.toDate === 'function') return raw;
    if (raw._seconds != null) {
      return admin.firestore.Timestamp.fromMillis(raw._seconds * 1000);
    }
    const b = parseProfileBirthDate(raw);
    return b ? admin.firestore.Timestamp.fromMillis(Date.UTC(b.y, b.m - 1, b.d)) : null;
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
   * бошқа одам эгаллаб олган бўлса ҳам эгаси қайтариб олади (янги тўсиқлар ҳужумчини ҳимоя қилмасин).
   * Diff (S1 §13; эга 2026-12-24 «розиман», «ҳа, албатта бошла»): тугунга ҳам, «Мен» ёзувига ҳам фақат ЎЗГАРГАН майдонлар
   * ёзилади (аввал ҳар чақирувда иккаласи `updatedAt` билан — ensureMyTree ҳар очилишда 2 ёзув ва триггер; триггер
   * «Мен» ёзувидаги бўш ота/онани тугунга кўчириб, claim/merge берган боғланишни ўчирарди — B14). Аввал тугун, кейин ёзув
   * (ёзув триггери янги тугунни кўради). `ownerUid` — фақат бўш бўлса (I3: claim/бирлаштиришда CRM эгаси ўзгармайди) ёки
   * ўз «Мен»ини қайтариб олишда. «Мен» ёзувига тугундаги ота/она/турмуш ўртоғи ҳам (I4: саватча `spouseId`, эски рўйхат).
   * Тугуннинг исм/расм/жинс/санаси ўзгарса — эгасининг нусхаси ҳам ([syncPersonalCopies]): эски форма жорий қийматни
   * олади ва S0 қулфига урилмайди. */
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
    const ts = () => admin.firestore.FieldValue.serverTimestamp();
    const componentId = knownComponentId
      || ((await db.collection('users').doc(uid).get()).data() || {}).treeComponentId
      || treeComponentIdFor(uid);
    const want = {
      fullName: fields.fullName,
      photoUrl: fields.photoUrl,
      gender: fields.gender,
      birthDate: fields.birthDate,
      claimedBy: uid,
      componentId,
    };
    // S1 §10.3 (PROPOSED, data integrity): профилда бўш жинс/туғилган сана тугундаги қийматни ЎЧИРМАЙДИ — claim'да X'га
    // қариндошлар киритган сана профили тўлдирилмаган одам туфайли йўқолмасин (исм ва расм — профил устун, эскидек).
    if (node && !fields.gender && node.gender) delete want.gender;
    // Тугундаги сана — фақат ҳақиқий сана бўлса сақланади: эски код биринчи яратишда профил матнини («15.05.1990»)
    // тугунга хом ҳолда ёзарди — ўқилса Timestamp'га келтирилади, ўқиб бўлмайдиган матн сана эмас (null билан
    // алмашади). Тугун ва «Мен» ёзувида фақат Timestamp ёки null (илова Timestamp кутади).
    const nodeBirth = node ? parseBirthDateValue(node.birthDate) : null;
    if (node && !fields.birthDate && nodeBirth) {
      if (nodeBirth === node.birthDate) delete want.birthDate; else want.birthDate = nodeBirth;
    }
    // Ўз «Мен»ини қайтариб олиш (бошқа одам эгаллаган эди — юқоридаги истисно).
    const reclaim = !!node && !treeSelfNodeIsMine(node, uid);
    const nodePatch = {};
    for (const [k, v] of Object.entries(want)) if (!node || !sameVal(node[k], v)) nodePatch[k] = v;
    if (!node || !node.ownerUid || reclaim) nodePatch.ownerUid = uid;
    if (Object.keys(nodePatch).length) await nodeRef.set({ ...nodePatch, updatedAt: ts() }, { merge: true });

    const merged = { ...(node || {}), ...nodePatch };
    const cur = snap.exists ? (snap.data() || {}) : null;
    const recWant = { ...fields };
    if (!fields.gender && merged.gender) recWant.gender = merged.gender;
    if (!fields.birthDate && nodeBirth) recWant.birthDate = nodeBirth;
    // Эгалланган тугундан (reclaim) боғланишлар «Мен» ёзувига ОЛИНМАЙДИ — ёзувдаги эски (тўғри) қийматлар сақланади.
    if (!reclaim) for (const k of TREE_LINK_FIELDS) if (cur || merged[k]) recWant[k] = merged[k] || null;
    const recPatch = {};
    for (const [k, v] of Object.entries(recWant)) if (!cur || !sameVal(cur[k], v)) recPatch[k] = v;
    if (!cur) {
      await ref.set({ ...recPatch, createdAt: ts(), updatedAt: ts() }, { merge: true });
    } else if (Object.keys(recPatch).length) {
      await ref.set({ ...recPatch, updatedAt: ts() }, { merge: true });
    }
    if (['fullName', 'photoUrl', 'gender', 'birthDate'].some((k) => k in nodePatch)) {
      await syncPersonalCopies(selfId, { node: merged, skipUid: uid });
    }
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
  /// S1 (§4.1): `birthYear` (фақат йили маълум туғилган сана) ҳам туғилган сана — қулфланади. Вафот майдонлари
  /// (`isDeceased`, `deathDate`, `deathYear`) ҚУЛФЛАНМАЙДИ — вафотни шажарадаги исталган одам белгилайди (K6).
  const TREE_CLAIMED_LOCKED_FIELDS = Object.freeze([
    'fullName', 'firstName', 'lastName', 'patronymic', 'birthDate', 'photoUrl', 'photoPath', 'gender', 'birthYear',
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

  /// Тугунда тирик claim қулфи борми (аудит 2, fix2 2026-12-24): `claimLock` бошланган (`started` — муддати ўтса ҳам, claim
  /// тугагунча ёки бекор бўлгунча) ёки муддати ўтмаган. Бундай тугун ўчирилмайди/бирлаштирилмайди/вафот этган деб
  /// белгиланмайди (TREE_CLAIM_IN_PROGRESS) — акс ҳолда claim'нинг T2'си ҳеч қачон ўтмас, иккала оила блокланарди.
  function treeClaimLockLive(node, now = Date.now()) {
    const l = node && node.claimLock;
    if (!l || !l.inviteId) return false;
    const until = l.until && typeof l.until.toMillis === 'function' ? l.until.toMillis() : 0;
    return l.started === true || until > now;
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
    if ('birthYear' in next && !sameVal(cur.birthYear, next.birthYear)) out.push('birthYear');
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

  // ── S1 (эга 2026-12-24 «розиман», «ҳа, албатта бошла»): diff, 3 томонлама бирлаштириш, шахсий нусхалар синхрони ──

  /// Шахсий ёзув ↔ тугун умумий майдонлари (S1 §13, пайванд 5). Сервер майдонлари (isDeceased, deathDate, deathYear,
  /// birthYear, linkPairKey, isPlaceholder…) ва CRM (phone, address, relationDegree, side, notes) бу рўйхатда ЙЎҚ.
  const TREE_SHARED_FIELDS = Object.freeze(['fullName', 'firstName', 'lastName', 'patronymic', 'photoUrl', 'photoPath',
    'gender', 'birthDate', 'fatherId', 'motherId', 'spouseId']);
  const TREE_LINK_FIELDS = Object.freeze(['fatherId', 'motherId', 'spouseId']);
  /// Фақат сервер ёзадиган, тугундан шахсий нусхаларга кўчадиган майдонлар (§4.2; rules клиентга ёпади — §14).
  const TREE_SERVER_COPY_FIELDS = Object.freeze(['isDeceased', 'deathDate', 'deathYear', 'birthYear']);
  const TREE_NAME_PARTS = Object.freeze(['firstName', 'lastName', 'patronymic']);
  /// Бир кунлик туғилган сана икки хил сақланади: сервер — UTC ярим тун, эски илова — қурилма вақтида ярим тун (Тошкент
  /// −5 соат; бошқа минтақалар ±12 соатгача). Фарқ 12 соатдан кичик — ўша кун. ±24 соат ЯРОҚСИЗ: Тошкентда эртаси кун
  /// (маҳаллий ярим тун) UTC ярим тундан атиги 19 соат кейин — бир кунлик тузатиш йўқоларди (S0 қулф текшируви ±24 соат
  /// қолади: у фақат хато/рухсат танлови, қулфланган майдон барибир ёзилмайди).
  const TREE_SAME_DAY_MS = 12 * 3600 * 1000;

  /// Шажара майдони қийматлари тенгми: бўш ('' / null / йўқ) — бир хил; Timestamp — миллисекунд; массив — тартиб билан;
  /// объект — бўш бўлмаган калитлар бўйича; қолгани — `===` (false бўш эмас).
  function sameVal(a, b) {
    const empty = (v) => v === undefined || v === null || v === '';
    if (empty(a) || empty(b)) return empty(a) && empty(b);
    const isTs = (v) => typeof v === 'object' && typeof v.toMillis === 'function';
    if (isTs(a) || isTs(b)) return isTs(a) && isTs(b) && a.toMillis() === b.toMillis();
    if (Array.isArray(a) || Array.isArray(b)) {
      return Array.isArray(a) && Array.isArray(b) && a.length === b.length && a.every((x, i) => sameVal(x, b[i]));
    }
    if (typeof a === 'object' && typeof b === 'object') {
      const keys = (o) => Object.keys(o).filter((k) => !empty(o[k]));
      const ka = keys(a);
      return ka.length === keys(b).length && ka.every((k) => sameVal(a[k], b[k]));
    }
    return a === b;
  }

  /// Исм калити (S0 солиштируви каби): сўзлар тўплами, кичик ҳарф, тартибсиз — «Фамилия Исм» = «Исм Фамилия».
  function treeNameKey(s) {
    return [...new Set(String(s || '').trim().toLowerCase().split(/\s+/).filter(Boolean))].sort().join(' ');
  }

  /// Икки туғилган сана бир кунми ([TREE_SAME_DAY_MS]): иккаласи бўш — тенг, бири бўш — фарқ.
  function treeDateSame(a, b) {
    const ta = parseBirthDateValue(a);
    const tb = parseBirthDateValue(b);
    if (!ta || !tb) return !ta && !tb;
    return Math.abs(ta.toMillis() - tb.toMillis()) < TREE_SAME_DAY_MS;
  }

  /// Шахсий ёзувнинг умумий майдонлари, нормаллашган (матн — '', сана ва боғланиш — null).
  function treeSharedOf(d) {
    const x = d || {};
    const out = {};
    for (const k of TREE_SHARED_FIELDS) {
      out[k] = (k === 'birthDate' || TREE_LINK_FIELDS.includes(k)) ? (x[k] || null) : String(x[k] || '');
    }
    return out;
  }

  /// saveTreeNode 3 томонлама (S1 §13): [next]нинг қайси майдонлари АСОСДАН ([base] — чақирувчининг шахсий ёзуви, йўқ бўлса
  /// тугун) ҲАҚИҚАТАН фарқ қилади. Исм — калит бўйича ([treeNameKey]; ўзгарса fullName ва қисмлари бирга); сана — бир кун
  /// ([treeDateSame]); `photoPath` — фақат `photoUrl` ўзгарса; жинс ва боғланишлар — қиймат. Асосга тенг майдон
  /// «ўзгармаган»: эски форма эскирган нусхадан тўлдирилса ҳам тугундаги янги боғланиш/исм/сана бузилмайди.
  function treeChangedFields(base, next) {
    const b = base || {};
    const out = [];
    if ('fullName' in next && treeNameKey(next.fullName) !== treeNameKey(b.fullName)) {
      out.push('fullName', ...TREE_NAME_PARTS.filter((k) => k in next));
    }
    if ('photoUrl' in next && String(next.photoUrl || '') !== String(b.photoUrl || '')) {
      out.push('photoUrl');
      if ('photoPath' in next) out.push('photoPath');
    }
    if ('gender' in next && String(next.gender || '') !== String(b.gender || '')) out.push('gender');
    if ('birthDate' in next && !treeDateSame(b.birthDate, next.birthDate)) out.push('birthDate');
    for (const k of TREE_LINK_FIELDS) if (k in next && !sameVal(next[k], b[k])) out.push(k);
    return out;
  }

  /// Шахсий нусхани тугунга тенглаштириш патчи (I4). Боғланишлар — доим тугундагидек (тузилма манбаи — тугун). Исм, расм,
  /// жинс, сана — тугунда бор ва фарқ қилса (исм — калит, сана — бир кун); тугунда бўш бўлса — фақат шу амал атайлаб
  /// бўшатган бўлса ([cleared]), акс ҳолда нусха эгасининг маълумоти ўчмайди (масалан, claimer профилида расм йўқ).
  /// Исм ҳеч қачон бўшатилмайди; исм ўзгарса қисмлари ҳам тугундан (йўқ — '', эски илова fullName'дан ажратади).
  function personalCopyPatch(copy, node, cleared = []) {
    const c = copy || {};
    const n = node || {};
    const str = (v) => String(v || '');
    const blank = (k) => cleared.includes(k);
    const patch = {};
    if (str(n.fullName).trim() && treeNameKey(c.fullName) !== treeNameKey(n.fullName)) {
      patch.fullName = str(n.fullName);
      for (const k of TREE_NAME_PARTS) patch[k] = str(n[k]);
    }
    if ((str(n.photoUrl) || blank('photoUrl')) && str(n.photoUrl) !== str(c.photoUrl)) {
      patch.photoUrl = str(n.photoUrl);
      patch.photoPath = str(n.photoPath);
    }
    if ((str(n.gender) || blank('gender')) && str(n.gender) !== str(c.gender)) patch.gender = str(n.gender);
    if ((n.birthDate || blank('birthDate')) && !treeDateSame(c.birthDate, n.birthDate)) patch.birthDate = n.birthDate || null;
    for (const k of TREE_LINK_FIELDS) if (!sameVal(c[k], n[k])) patch[k] = n[k] || null;
    // Сервер майдонлари (§4.2: вафот, фақат йил) — доим тугундагидек (туғилган кун индекси ва эски рўйхат шу нусхани ўқийди).
    for (const k of TREE_SERVER_COPY_FIELDS) if (!sameVal(c[k], n[k])) patch[k] = n[k] === undefined ? null : n[k];
    return patch;
  }

  /// Тугуннинг шахсий нусхалари (I4, S1 §4.1): `relatives/{ownerUid}/people/{id}` (CRM ёзуви) ва
  /// `relatives/{claimedBy}/people/{id}` («Мен»). Сервер тугуннинг умумий майдонини ўзгартирганда ИККАЛАСИ ҳам тугунга
  /// тенглаштирилади ([personalCopyPatch]): фақат фарқли майдонлар (триггер кейин тугунни ўзгармаган деб топади — цикл
  /// йўқ), фақат МАВЖУД нусха (яратилмайди), фақат нусха эгаси ҳозир тугун оиласида бўлса (бегона оила шахсий ёзувига
  /// ёзилмайди — S0, шарҳ 2026-12-24; [actorUid] — чақирувчининг ўз нусхаси оиладан қатъи назар). [skipUid] — нусхаси шу
  /// ўзгаришнинг манбаи (триггер ёзувчиси, syncSelf). [node] берилмаса — ўқилади. Қайтаради: [{ ownerUid, personId, fields }].
  async function syncPersonalCopies(nodeId, { node = null, skipUid = '', actorUid = '', cleared = [] } = {}) {
    let n = node;
    if (!n) {
      const s = await db.collection('tree_persons').doc(nodeId).get();
      if (!s.exists) return [];
      n = s.data() || {};
    }
    const uids = [...new Set([n.ownerUid, n.claimedBy].filter((x) => x && x !== skipUid))];
    if (!uids.length) return [];
    const relRef = (id) => db.collection('relatives').doc(id).collection('people').doc(nodeId);
    const userRef = (id) => db.collection('users').doc(id);
    const snaps = await getDocsByPath([...uids.map(relRef), ...uids.filter((id) => id !== actorUid).map(userRef)]);
    const batch = db.batch();
    const changes = [];
    for (const id of uids) {
      const rel = snaps.get(relRef(id).path);
      if (!rel || !rel.exists) continue;
      if (id !== actorUid) {
        const us = snaps.get(userRef(id).path);
        const comp = ((us && us.exists ? us.data() : null) || {}).treeComponentId || treeComponentIdFor(id);
        if (comp !== n.componentId) continue;
      }
      const patch = personalCopyPatch(rel.data() || {}, n, cleared);
      const fields = Object.keys(patch);
      if (!fields.length) continue;
      batch.set(relRef(id), { ...patch, updatedAt: admin.firestore.FieldValue.serverTimestamp() }, { merge: true });
      changes.push({ ownerUid: id, personId: nodeId, fields });
    }
    if (changes.length) await batch.commit();
    return changes;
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

  /**
   * «Мен» тугунини АТОМАР таъминлаш — ЯГОНА яратиш жойи (эга 2026-12-25 «160 дан олдин тузат»; 22-банд).
   * Symptom: production'да шажара ишлатувчи 216 кишидан 90 тасида иккинчи «Мен» тугуни (ҳақиқийсидан 0–2 с фарқ билан).
   * Root cause: «users ўқи → treePersonId йўқ → авто-id тугун → users'га ёз» транзакциясиз эди ва ИККИ жойда такрорланган
   * (бу ерда ва `ensureMyTree`да): рўйхатдан ўтишда `onUserProfileReady` ва илова чақируви бир вақтда ишлаб, ҳар бири
   * тугун яратарди; users'га охиргиси ёзиларди, биринчиси етим қоларди.
   * Fix: `treePersonId` маълум бўлса — ҳеч нарса (ўқиш ҳам, ёзув ҳам йўқ: аввалгидек). Йўқ бўлса — транзакция: users
   * ҚАЙТА ўқилади; ҳали ҳам йўқ бўлсагина тугун ва `users.treePersonId` (+ йўқ бўлса `treeComponentId`) БИРГА ёзилади.
   * Ютқазган уриниш қайта ўқиб, мавжуд id'ни олади (битта ғолиб). Тугун майдонлари аввалгидек.
   * [u] — чақирувчи ҳозиргина ўқиган `users/{uid}`. Қайтаради: { selfId, componentId, created, user } — `user`:
   * энг янги ҳужжат маълумоти (транзакцияда ёзилган майдонлар билан). Тест: test/tree_self_race_cf.test.js.
   */
  async function ensureSelfNode(uid, u) {
    const known = u || {};
    if (known.treePersonId) {
      return { selfId: known.treePersonId, componentId: known.treeComponentId || treeComponentIdFor(uid), created: false, user: known };
    }
    const userRef = db.collection('users').doc(uid);
    return db.runTransaction(async (t) => {
      const cur = (await t.get(userRef)).data() || {};
      const componentId = cur.treeComponentId || treeComponentIdFor(uid);
      if (cur.treePersonId) return { selfId: cur.treePersonId, componentId, created: false, user: cur };
      const selfRef = db.collection('tree_persons').doc();
      t.set(selfRef, {
        fullName: String(cur.name || cur.fullName || cur.displayName || 'Мен'),
        photoUrl: String(cur.photoUrl || cur.avatar || ''),
        photoPath: '',
        gender: String(cur.gender || ''),
        birthDate: parseBirthDateValue(cur.birthDate), // хом матн эмас (bug 2026-12-25): тугунда фақат Timestamp ёки null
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
      const patch = { treePersonId: selfRef.id };
      if (!cur.treeComponentId) patch.treeComponentId = componentId;
      t.set(userRef, patch, { merge: true });
      return { selfId: selfRef.id, componentId, created: true, user: { ...cur, ...patch } };
    });
  }

  /// Foydalanuvchi uchun komponent + "Men" tugunini ta'minlash (inline, idempotent; «Мен» — [ensureSelfNode], атомар).
  async function ensureTreeForUid(uid) {
    const userRef = db.collection('users').doc(uid);
    const snap = await userRef.get();
    const ens = await ensureSelfNode(uid, snap.data() || {});
    const u = ens.user;
    const { componentId, selfId } = ens;
    const updates = {};
    if (!u.treeComponentId) updates.treeComponentId = componentId;
    if (selfId && isUserProfileReady(u)) {
      await syncSelfRelativePerson(uid, selfId, u);
    }
    if (Object.keys(updates).length) await userRef.set(updates, { merge: true });
    return { componentId, selfId };
  }

  // ── S1 §7 (эга 2026-12-24 «розиман», «ҳа, албатта бошла»): кўриниш кеш нусхаси ──
  // Версия ҳисоблагичи ЙЎҚ (ёзиш йўлларига боғлиқ эмас): ҳар server ёзуви `updatedAt` қўяди (I1), ўчирилган/кўчган тугун
  // `count()`да кўринади. Ўзгармаган компонент — 4 ўқиш (users, meta, count, delta сўрови); ўзгарган — delta (k тугун) +
  // бўлаклар; ўчирилган/кўчган — тўлиқ қайта қуриш lease остида (кўп кўрувчи бир вақтда N ўқимайди).
  const viewMetaRef = (cid) => db.collection('tree_components').doc(cid);
  const viewPartRef = (cid, buildId, i) => viewMetaRef(cid).collection('snap').doc(`${buildId}_${i}`);
  const newViewBuildId = () => `b${Date.now().toString(36)}${crypto.randomBytes(5).toString('hex')}`;
  const tsCmp = (a, b) => (a.seconds - b.seconds) || (a.nanoseconds - b.nanoseconds);
  const isTsVal = (v) => !!v && typeof v === 'object' && typeof v.toMillis === 'function' && typeof v.seconds === 'number';

  /// Кўриниш fingerprint'и (§7.3): компонент, «Мен», тугунлар сони, энг кейинги `updatedAt` (микросекундигача), ядро ва
  /// кодлар версияси, ихчам қатор шакли. Авлодлар илдизи ҳам (PROPOSED: бошқа илдиз — бошқа жавоб, клиент кешлайди).
  function viewFingerprint({ cid, selfId = '', nodeCount = 0, maxUpdatedAt = null, genRoot = '' }) {
    const t = isTsVal(maxUpdatedAt) ? `${maxUpdatedAt.seconds}.${String(maxUpdatedAt.nanoseconds).padStart(9, '0')}` : '0';
    return crypto.createHash('sha256')
      .update([TREE_VIEW.SCHEMA_V, cid, selfId || '', nodeCount, t, TREE_ENGINE_V, TREE_CODES_V, genRoot || ''].join('|'))
      .digest('hex').slice(0, 32);
  }

  /// §4.3 ихчам қатор — фақат сервер ўқийди (rules ёпиқ; `c` = claimedBy клиентга чиқмайди). Бўш қийматлар ёзилмайди
  /// (ҳажм); ядро (`tree_kinship.normalizeNode`) йўқ майдонни бўш деб олади.
  function compactTreeNode(id, d) {
    const x = d || {};
    const ms = (v) => {
      const t = parseBirthDateValue(v);
      return t ? t.toMillis() : null;
    };
    const year = (v) => (Number.isInteger(v) && v >= 1800 && v <= 2200 ? v : null);
    const ids = (v) => (Array.isArray(v) ? [...new Set(v.map((e) => String(e || '')).filter(Boolean))].slice(0, 50) : []);
    const row = { i: id };
    const put = (k, v) => {
      if (v === null || v === undefined || v === '' || v === 0 || (Array.isArray(v) && !v.length)) return;
      row[k] = v;
    };
    put('n', String(x.fullName || ''));
    put('g', x.gender === 'male' || x.gender === 'female' ? x.gender : '');
    put('b', ms(x.birthDate));
    put('by', year(x.birthYear));
    put('f', x.fatherId ? String(x.fatherId) : '');
    put('m', x.motherId ? String(x.motherId) : '');
    put('s', x.spouseId ? String(x.spouseId) : '');
    // Тугаган никоҳлар — объектлар рўйхати (Firestore массив ичида массивни сақламайди: §4.3 даги `[[id,status,ms]]` шакли
    // нусха бўлагини ёзишда INVALID_ARGUMENT берарди — биринчи ажрашишдан кейин кеш сақланмасди; ядро иккала шаклни ўқийди).
    put('pm', Array.isArray(x.pastMarriages)
      ? x.pastMarriages.slice(0, 50).filter((e) => e && e.spouseId)
        .map((e) => ({ spouseId: String(e.spouseId), status: e.status === 'widowed' ? 'widowed' : 'divorced', endMs: ms(e.endDate) }))
      : []);
    put('o', ids(x.olderThanIds));
    put('y', ids(x.youngerThanIds));
    put('d', x.isDeceased === true ? 1 : 0);
    put('dm', ms(x.deathDate));
    put('dy', year(x.deathYear));
    put('p', x.isPlaceholder === true ? 1 : 0);
    put('c', String(x.claimedBy || ''));
    put('ph', String(x.photoUrl || ''));
    put('u', isTsVal(x.updatedAt) ? x.updatedAt.toMillis() : 0);
    return row;
  }

  /// Осилган ҳаволалар (§5.1: «id'лар redirect орқали бир марта ҳал қилинади, кеш қурилганда»): [rows]даги f/m/s/pm/o/y
  /// [known]да йўқ бўлса — `tree_redirects` занжири (getAll бўлаклари, ≤ REDIRECT_HOPS) охири [known]да бўлса алмаштирилади.
  /// Топилмагани қолади (ядро ташлайди). [rows] жойида ўзгаради. Қайтаради: ўқилган redirect ҳужжатлари сони.
  async function resolveViewRefs(rows, known) {
    const refsOf = (r) => [r.f, r.m, r.s, ...(r.pm || []).map((e) => e.spouseId), ...(r.o || []), ...(r.y || [])].filter(Boolean);
    const chain = new Map();
    let frontier = [...new Set(rows.flatMap(refsOf).filter((x) => !known.has(x)))];
    let reads = 0;
    for (let hop = 0; frontier.length && hop < TREE_VIEW.REDIRECT_HOPS; hop += 1) {
      const ref = (x) => db.collection('tree_redirects').doc(x);
      const snaps = await getDocsByPath(frontier.map(ref));
      reads += frontier.length;
      const next = [];
      for (const x of frontier) {
        const s = snaps.get(ref(x).path);
        const to = s && s.exists ? String((s.data() || {}).to || '') : '';
        if (to && to !== x && !chain.has(x)) {
          chain.set(x, to);
          if (!known.has(to) && !chain.has(to)) next.push(to);
        }
      }
      frontier = [...new Set(next)];
    }
    if (!chain.size) return reads;
    const fix = (x) => {
      if (!x || known.has(x)) return x;
      let cur = x;
      const seen = new Set([x]);
      while (chain.has(cur)) {
        cur = chain.get(cur);
        if (seen.has(cur)) return x;
        seen.add(cur);
      }
      return known.has(cur) ? cur : x;
    };
    for (const r of rows) {
      for (const k of ['f', 'm', 's']) if (r[k]) r[k] = fix(r[k]);
      if (r.pm) r.pm = r.pm.map((e) => ({ ...e, spouseId: fix(e.spouseId) }));
      if (r.o) r.o = [...new Set(r.o.map(fix))];
      if (r.y) r.y = [...new Set(r.y.map(fix))];
    }
    return reads;
  }

  /// Ихчам қаторлар бўлаклари (JSON ҳажми бўйича ≤ PART_BYTES; бўш компонентда ҳам битта бўлак).
  function chunkViewNodes(nodes) {
    const parts = [];
    let cur = [];
    let size = 0;
    for (const n of nodes) {
      const b = Buffer.byteLength(JSON.stringify(n)) + 16;
      if (cur.length && size + b > TREE_VIEW.PART_BYTES) {
        parts.push(cur);
        cur = [];
        size = 0;
      }
      cur.push(n);
      size += b;
    }
    parts.push(cur);
    return parts;
  }

  function viewMetaValid(m) {
    return !!m && m.schemaV === TREE_VIEW.SCHEMA_V && !!m.buildId && Number(m.parts) >= 1
      && Number.isInteger(m.nodeCount) && m.nodeCount >= 0 && isTsVal(m.maxUpdatedAt);
  }

  /// Нусха бўлаклари (getAll); бири йўқ бўлса (параллел қайта қуриш эскисини ўчирган) — null.
  async function readViewParts(cid, meta) {
    const n = Number(meta && meta.parts) || 0;
    if (!meta || !meta.buildId || n < 1) return null;
    const refs = [];
    for (let i = 0; i < n; i += 1) refs.push(viewPartRef(cid, meta.buildId, i));
    const snaps = await db.getAll(...refs);
    if (snaps.some((s) => !s.exists)) return null;
    return snaps.flatMap((s) => (s.data() || {}).nodes || []);
  }

  async function deleteViewParts(cid, buildId, n) {
    if (!buildId || !(n > 0)) return;
    const batch = db.batch();
    for (let i = 0; i < n; i += 1) batch.delete(viewPartRef(cid, buildId, i));
    await batch.commit();
  }

  /// Кеш нусхани сақлаш (§7.4): бўлаклар ЯНГИ buildId остида (ўзгармас), кейин meta транзакцияда CAS — meta.buildId
  /// [expectBuildId] бўлса (йўқ эди — '') ва бошқа сўровнинг амалдаги lease'и бўлмаса ([leaseBy] — ўзиники). Ютқазган
  /// ўз бўлакларини ўчиради (жавоб барибир тўғри — у шу онги ҳолатдан ҳисобланган). Ютганда эски бўлаклар ўчирилади.
  async function saveViewBuild(cid, { expectBuildId = '', nodes, maxUpdatedAt, leaseBy = '' }) {
    const buildId = newViewBuildId();
    const parts = chunkViewNodes(nodes || []);
    for (let i = 0; i < parts.length; i += 1) await viewPartRef(cid, buildId, i).set({ nodes: parts[i] });
    const maxTs = isTsVal(maxUpdatedAt) ? maxUpdatedAt : admin.firestore.Timestamp.fromMillis(0);
    let old = null;
    const saved = await db.runTransaction(async (t) => {
      const s = await t.get(viewMetaRef(cid));
      const m = s.exists ? (s.data() || {}) : null;
      if (((m && m.buildId) || '') !== (expectBuildId || '')) return false;
      const l = m && m.lease;
      if (l && l.by && l.by !== leaseBy && isTsVal(l.until) && l.until.toMillis() > Date.now()) return false;
      old = m;
      t.set(viewMetaRef(cid), {
        schemaV: TREE_VIEW.SCHEMA_V, engineV: TREE_ENGINE_V, codesV: TREE_CODES_V, nodeCount: (nodes || []).length,
        maxUpdatedAt: maxTs, parts: parts.length, buildId, builtAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return true;
    });
    if (!saved) {
      await deleteViewParts(cid, buildId, parts.length);
      return { saved: false, buildId };
    }
    if (old && old.buildId) {
      try {
        await deleteViewParts(cid, old.buildId, Number(old.parts) || 0);
      } catch (e) {
        console.warn(JSON.stringify({ module: 'tree', action: 'viewCache.cleanup', result: 'error', errorCode: 'TREE_VIEW_CLEANUP' }));
      }
    }
    return { saved: true, buildId, parts: parts.length };
  }

  /// Тўлиқ қайта қуриш lease'и (§7.5, транзакция): бўш ёки муддати ўтган ёки ўзиники бўлса — олинади (meta йўқ бўлса —
  /// фақат lease'ли ҳужжат). Қайтаради: { ok, meta } (meta — олдинги ҳолат).
  async function acquireViewLease(cid, by) {
    return db.runTransaction(async (t) => {
      const s = await t.get(viewMetaRef(cid));
      const m = s.exists ? (s.data() || {}) : null;
      const l = m && m.lease;
      if (l && l.by && l.by !== by && isTsVal(l.until) && l.until.toMillis() > Date.now()) return { ok: false, meta: m };
      const lease = { until: admin.firestore.Timestamp.fromMillis(Date.now() + TREE_VIEW.LEASE_MS), by };
      if (s.exists) t.update(viewMetaRef(cid), { lease });
      else t.set(viewMetaRef(cid), { schemaV: TREE_VIEW.SCHEMA_V, buildId: '', nodeCount: -1, parts: 0, lease });
      return { ok: true, meta: m };
    });
  }

  /// Компонентнинг ҳамма тугунлари (N ўқиш) → ихчам қаторлар + энг кейинги `updatedAt` + осилган ҳаволалар.
  async function fullComponentRead(cid) {
    const snap = await db.collection('tree_persons').where('componentId', '==', cid).get();
    let max = null;
    const nodes = snap.docs.map((d) => {
      const x = d.data() || {};
      if (isTsVal(x.updatedAt) && (!max || tsCmp(x.updatedAt, max) > 0)) max = x.updatedAt;
      return compactTreeNode(d.id, x);
    });
    await resolveViewRefs(nodes, new Set(nodes.map((r) => r.i)));
    return { nodes, maxUpdatedAt: max || admin.firestore.Timestamp.fromMillis(0) };
  }

  /// Компонент тугунлари кеш нусхадан (S1 §7; эга 2026-12-24 «розиман», «ҳа, албатта бошла»). Қайтаради:
  /// { mode, fp, nodes?, nodeCount, notModified?, stale?, saved? }. mode: notModified · snap (нусха ўзгармаган) · delta
  /// (k ўзгарган тугун + нусха, CAS билан сақланади) · full (lease остида тўлиқ қуриш) · stale (lease бошқада — эски нусха)
  /// · direct (lease бошқада, нусха йўқ — сақламасдан тўлиқ ўқиш) · empty (компонентда тугун йўқ).
  async function loadComponentView(cid, { selfId = '', knownFp = '', genRoot = '', retried = false } = {}) {
    const metaRef = viewMetaRef(cid);
    const q = db.collection('tree_persons').where('componentId', '==', cid);
    const [metaSnap, countSnap] = await Promise.all([metaRef.get(), q.count().get()]);
    const count = Number((countSnap.data() || {}).count) || 0;
    const meta = metaSnap.exists ? (metaSnap.data() || {}) : null;
    const fpOf = (n, ts) => viewFingerprint({ cid, selfId, nodeCount: n, maxUpdatedAt: ts, genRoot });
    if (count === 0) return { mode: 'empty', fp: fpOf(0, null), nodes: [], nodeCount: 0 };
    let base = null;
    if (viewMetaValid(meta)) {
      const ds = await q.where('updatedAt', '>', meta.maxUpdatedAt).orderBy('updatedAt').limit(TREE_VIEW.DELTA_MAX + 1).get();
      if (ds.empty && count === meta.nodeCount) {
        const fp = fpOf(meta.nodeCount, meta.maxUpdatedAt);
        if (knownFp && knownFp === fp) return { mode: 'notModified', notModified: true, fp, nodeCount: count };
        base = await readViewParts(cid, meta);
        if (base) return { mode: 'snap', fp, nodes: base, nodeCount: count };
        // Бўлак йўқ — параллел сўров янги нусха сақлаб, эскисини ўчирган: meta бир марта қайта ўқилади.
        if (!retried) return loadComponentView(cid, { selfId, knownFp, genRoot, retried: true });
      } else if (ds.size <= TREE_VIEW.DELTA_MAX) {
        base = await readViewParts(cid, meta);
        if (base) {
          const byId = new Map(base.map((r) => [r.i, r]));
          const fresh = ds.docs.map((d) => compactTreeNode(d.id, d.data()));
          for (const r of fresh) byId.set(r.i, r);
          if (byId.size === count) {
            await resolveViewRefs(fresh, new Set(byId.keys()));
            const nodes = [...byId.values()];
            const last = (ds.docs[ds.docs.length - 1].data() || {}).updatedAt;
            const maxTs = isTsVal(last) && tsCmp(last, meta.maxUpdatedAt) > 0 ? last : meta.maxUpdatedAt;
            const sv = await saveViewBuild(cid, { expectBuildId: meta.buildId, nodes, maxUpdatedAt: maxTs });
            return { mode: 'delta', fp: fpOf(count, maxTs), nodes, nodeCount: count, saved: sv.saved };
          }
        }
      }
    }
    // Тўлиқ қайта қуриш (ўчирилган/кўчган тугунлар, катта delta, нусха йўқ ёки яроқсиз) — lease остида.
    const by = newViewBuildId();
    const lease = await acquireViewLease(cid, by);
    if (!lease.ok) {
      const m = lease.meta;
      if (viewMetaValid(m)) {
        const old = (base && meta && m.buildId === meta.buildId) ? base : await readViewParts(cid, m);
        if (old) {
          const fp = fpOf(m.nodeCount, m.maxUpdatedAt);
          if (knownFp && knownFp === fp) return { mode: 'stale', notModified: true, stale: true, fp, nodeCount: m.nodeCount };
          return { mode: 'stale', stale: true, fp, nodes: old, nodeCount: m.nodeCount };
        }
      }
      const direct = await fullComponentRead(cid);
      return { mode: 'direct', fp: fpOf(direct.nodes.length, direct.maxUpdatedAt), nodes: direct.nodes, nodeCount: direct.nodes.length };
    }
    const full = await fullComponentRead(cid);
    const sv = await saveViewBuild(cid, {
      expectBuildId: (lease.meta && lease.meta.buildId) || '', nodes: full.nodes, maxUpdatedAt: full.maxUpdatedAt, leaseBy: by,
    });
    if (full.nodes.length > TREE_VIEW.LARGE) {
      console.warn(JSON.stringify({
        module: 'tree', action: 'getFamilyView', result: 'large', errorCode: 'TREE_COMPONENT_LARGE', nodes: full.nodes.length,
      }));
    }
    return { mode: 'full', fp: fpOf(full.nodes.length, full.maxUpdatedAt), nodes: full.nodes, nodeCount: full.nodes.length, saved: sv.saved };
  }

  // ── S1 §11, §13 (эга 2026-12-24 «розиман», «ҳа, албатта бошла»): хато кодлари, тарих v2, Undo v2 ──

  /// Хато кодлари (§13 жадвали; §25: ички код + 3 тилда матн; uz_Latn — сервердаги ö/ğ/ş/ç имлоси). Клиент `details.code`
  /// бўйича ўз таржимасини кўрсатади, эски илова — `message` (uz_Cyrl).
  const TREE_ERRORS = Object.freeze({
    TREE_INVALID_REQUEST: ['invalid-argument', 'Сўров нотўғри. Иловани янгилаб, қайта уриниб кўринг.',
      'Sörov notöğri. Ilovani yangilab, qayta urinib köring.', 'Неверный запрос. Обновите приложение и повторите.'],
    TREE_NOT_MEMBER: ['permission-denied', 'Бу одам сизнинг оила шажарангизда эмас.',
      'Bu odam sizning oila şajarangizda emas.', 'Этот человек не в вашем семейном древе.'],
    TREE_NODE_NOT_FOUND: ['not-found', 'Одам топилмади. Саҳифани янгиланг.',
      'Odam topilmadi. Sahifani yangilang.', 'Человек не найден. Обновите страницу.'],
    TREE_RELATION_TAKEN: ['failed-precondition', 'Бу жойда бошқа одам кўрсатилган. Бир одам бўлса — бирлаштиринг.',
      'Bu joyda boşqa odam körsatilgan. Bir odam bölsa — birlaştiring.',
      'Здесь уже указан другой человек. Если это один человек — объедините.'],
    TREE_SPOUSE_EXISTS: ['failed-precondition', 'Турмуш ўртоғи кўрсатилган. Аввал ажрашганини ёки вафотини белгиланг.',
      'Turmuş örtoği körsatilgan. Avval ajraşganini yoki vafotini belgilang.',
      'Супруг(а) уже указан(а). Сначала отметьте развод или смерть.'],
    TREE_ANCHOR_GENDER_REQUIRED: ['invalid-argument', 'Аввал бу одамнинг жинсини кўрсатинг.',
      'Avval bu odamning jinsini körsating.', 'Сначала укажите пол этого человека.'],
    TREE_GENDER_ROLE_CONFLICT: ['failed-precondition',
      'Жинсни ўзгартириб бўлмайди: у кимнингдир отаси ёки онаси деб кўрсатилган.',
      'Jinsni özgartirib bölmaydi: u kimningdir otasi yoki onasi deb körsatilgan.',
      'Нельзя изменить пол: человек указан чьим-то отцом или матерью.'],
    TREE_CYCLE: ['failed-precondition', 'Бундай боғлаб бўлмайди: одам ўзининг аждоди бўлиб қолади.',
      'Bunday boğlab bölmaydi: odam özining ajdodi bölib qoladi.', 'Так связать нельзя: человек станет своим же предком.'],
    TREE_NAME_REQUIRED: ['invalid-argument', 'Исм (камида 2 ҳарф) ёки телефон рақамини киритинг.',
      'Ism (kamida 2 harf) yoki telefon raqamini kiriting.', 'Введите имя (не менее 2 букв) или номер телефона.'],
    TREE_ALREADY_IN_TREE: ['failed-precondition', 'Бу рақам эгаси аллақачон оила шажарангизда бор.',
      'Bu raqam egasi allaqaçon oila şajarangizda bor.', 'Владелец этого номера уже есть в вашем древе.'],
    TREE_SIBLING_PARENTS_CONFLICT: ['failed-precondition',
      'Уларнинг ота-оналари ҳар хил кўрсатилган — ака-ука қилиб боғлаб бўлмайди.',
      'Ularning ota-onalari har xil körsatilgan — aka-uka qilib boğlab bölmaydi.',
      'У них указаны разные родители — связать как братьев/сестёр нельзя.'],
    TREE_NODE_DECEASED: ['failed-precondition', 'Вафот этган одамга таклиф юбориб бўлмайди.',
      'Vafot etgan odamga taklif yuborib bölmaydi.', 'Нельзя отправить приглашение умершему.'],
    TREE_PLACEHOLDER_INVITE: ['failed-precondition', 'Аввал бу одамнинг исмини киритинг.',
      'Avval bu odamning ismini kiriting.', 'Сначала укажите имя этого человека.'],
    // S1 §10 (commit 6): ягона улаш йўли.
    TREE_INVITE_NOT_FOUND: ['not-found', 'Таклиф топилмади.', 'Taklif topilmadi.', 'Приглашение не найдено.'],
    TREE_INVITE_EXPIRED: ['failed-precondition', 'Таклиф муддати тугаган. Қариндошингиздан янгисини сўранг.',
      'Taklif muddati tugagan. Qarindoşingizdan yangisini söring.', 'Срок приглашения истёк. Попросите новое.'],
    TREE_INVITE_TAKEN: ['failed-precondition', 'Бу таклифдан аллақачон фойдаланилган.',
      'Bu taklifdan allaqaçon foydalanilgan.', 'Это приглашение уже использовано.'],
    TREE_INVITE_NOT_FOR_YOU: ['permission-denied', 'Бу таклиф бошқа рақам учун юборилган.',
      'Bu taklif boşqa raqam uçun yuborilgan.', 'Приглашение отправлено на другой номер.'],
    TREE_ALREADY_CLAIMED: ['failed-precondition', 'Бу ёзувни бошқа одам аллақачон олган.',
      'Bu yozuvni boşqa odam allaqaçon olgan.', 'Эту запись уже занял другой человек.'],
    // Эга 2026-12-25/26: осилган claim чегарада бекор қилинди — одам шу пайтда қайта босган бўлса шу матнни кўради
    // (push матни — index.js `TREE_LINK_NOTICE.claim_gave_up`; тугма номи илованинг `famn_claim_yes` калити билан бир хил).
    TREE_CLAIM_GAVE_UP: ['aborted', 'Уланиш амалга ошмади. «Ҳа, бу менман»ни қайта босинг.',
      'Ulaniş amalga oşmadi. «Ha, bu menman»ni qayta bosing.', 'Не удалось присоединиться. Нажмите «Да, это я» ещё раз.'],
    TREE_CLAIM_IN_PROGRESS: ['aborted', 'Ёзув ҳозир уланмоқда. Бироздан кейин қайта уриниб кўринг.',
      'Yozuv hozir ulanmoqda. Birozdan keyin qayta urinib köring.', 'Запись сейчас привязывается. Повторите позже.'],
    // Аудит (fixer, 2026-12-24): claim давомида чақирувчининг «Мен»и ўзгарган (бошқа claim уни олган) — T2 ёзмайди.
    TREE_CLAIM_SELF_CHANGED: ['aborted', 'Ҳисобингиз ҳозир бошқа ёзув билан уланмоқда. Бироздан кейин қайта уриниб кўринг.',
      'Hisobingiz hozir boşqa yozuv bilan ulanmoqda. Birozdan keyin qayta urinib köring.',
      'Ваш аккаунт сейчас привязывается к другой записи. Повторите позже.'],
    TREE_ALREADY_IN_FAMILY: ['failed-precondition',
      'Сиз аллақачон шу оила шажарасидасиз. Бу ёзув сиз бўлсангиз — ўзингиз билан бирлаштиринг.',
      'Siz allaqaçon şu oila şajarasidasiz. Bu yozuv siz bölsangiz — özingiz bilan birlaştiring.',
      'Вы уже в этом древе. Если эта запись — вы, объедините её с собой.'],
    // PROPOSED (Q7, §22а-1б): таклиф юборган одам рақамини тасдиқламаган (эски таклиф ҳам — қабулда қайта текширилади).
    TREE_INVITER_NOT_VERIFIED: ['failed-precondition',
      'Таклиф юборган қариндошингиз рақамини ҳали тасдиқламаган. Ундан AVA’да рақамини тасдиқлашни сўранг.',
      'Taklif yuborgan qarindoşingiz raqamini hali tasdiqlamagan. Undan AVA’da raqamini tasdiqlaşni söring.',
      'Пригласивший родственник ещё не подтвердил номер. Попросите его подтвердить номер в AVA.'],
    TREE_UNDO_CONFLICT: ['failed-precondition', 'Қайтариб бўлмайди: кейин бу маълумот яна ўзгартирилган.',
      'Qaytarib bölmaydi: keyin bu ma\'lumot yana özgartirilgan.', 'Нельзя отменить: данные после этого менялись.'],
    // S2 «Хабар ёзиш» (эга 12-24): фақат AVA'га уланган, тирик қариндошга (ўзига эмас).
    TREE_CHAT_UNAVAILABLE: ['failed-precondition', 'Бу қариндош AVA’да йўқ — хабар ёзиб бўлмайди.',
      'Bu qarindoş AVA’da yöq — xabar yozib bölmaydi.', 'Этого родственника нет в AVA — написать нельзя.'],
    TREE_STALE: ['aborted', 'Маълумот янгиланган. Саҳифани янгилаб, қайта уриниб кўринг.',
      'Ma\'lumot yangilangan. Sahifani yangilab, qayta urinib köring.', 'Данные обновились. Обновите и повторите.'],
  });

  /// HttpsError (§25): `details = {code, messages:{uz_Cyrl, uz_Latn, ru}, ...extra}`. [log] берилса — структуралаштирилган
  /// лог (телефон йўқ: id'лар [treeLogId] орқали).
  function treeError(code, extra = {}, log = null) {
    const e = TREE_ERRORS[code] || TREE_ERRORS.TREE_INVALID_REQUEST;
    const messages = { uz_Cyrl: e[1], uz_Latn: e[2], ru: e[3] };
    if (log) {
      console.warn(JSON.stringify({
        module: 'tree', action: log.action || '', result: 'refused', errorCode: code,
        user: String(log.uid || '').slice(-4), nodeId: treeLogId(log.nodeId || ''),
      }));
    }
    return new functions.https.HttpsError(e[0], e[1], { code, messages, ...extra });
  }

  /// Тарих `changes` қатори (§11): қиймат — id, код, ISO сана 'YYYY-MM-DD' (Тошкент), bool, сон; матн ва телефон ЙЎҚ
  /// (фақат майдон номи); `claimedBy` ўрнига `claimed: bool`.
  const TREE_TEXT_FIELDS = new Set(['fullName', 'firstName', 'lastName', 'patronymic', 'photoUrl', 'photoPath', 'phone',
    'address', 'notes', 'relationDegree', 'side']);
  const TASHKENT_MS = 5 * 3600 * 1000;
  function historyValue(v) {
    if (v === undefined || v === null || v === '') return null;
    if (typeof v === 'object' && typeof v.toMillis === 'function') {
      return new Date(v.toMillis() + TASHKENT_MS).toISOString().slice(0, 10);
    }
    if (Array.isArray(v)) return v.map((x) => (x && typeof x === 'object' && !Array.isArray(x) && typeof x.toMillis !== 'function'
      ? { spouseId: x.spouseId || null, status: x.status || null, endDate: historyValue(x.endDate) }
      : historyValue(x)));
    if (typeof v === 'object') return null;
    return v;
  }
  function historyChange(nodeId, field, before, after, created = false) {
    if (field === 'claimedBy') return { nodeId, field: 'claimed', before: !!before, after: !!after };
    if (TREE_TEXT_FIELDS.has(field)) return { nodeId, field };
    const out = { nodeId, field, after: historyValue(after) };
    if (!created) out.before = historyValue(before);
    return out;
  }

  /// Тарих v2 ёзуви (§11): `{type, v:2, kind, componentId, actorUid, actorNodeId, opId, summary, relation?, changes, undo?,
  /// undoable, data, undone:false, createdAt}`. [t] — транзакция (бўлмаса оддий ёзув). Қайтаради: ёзув id'си.
  /// `type` қоидаси (rollback хавфсизлиги): S0 коди фақат `edit`/`create`/`merge`/`link`ни қайтаради — янги турлар
  /// (`add`, `relation`, `marriage`, `claim`, `delete`, `migrate`) S0'да «қайтариб бўлмайди».
  function writeTreeHistoryV2(t, entry) {
    const ref = db.collection('tree_history').doc();
    const doc = {
      type: entry.type,
      v: 2,
      kind: entry.kind || '',
      componentId: entry.componentId || '',
      actorUid: entry.actorUid || '',
      actorNodeId: entry.actorNodeId || '',
      opId: entry.opId || '',
      summary: entry.summary || '',
      changes: (entry.changes || []).slice(0, 400),
      undoable: entry.undoable !== false,
      data: entry.data || {},
      undone: false,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    };
    if (entry.relation) doc.relation = entry.relation;
    if (entry.undo) doc.undo = entry.undo;
    if (entry.undoOf) doc.undoOf = entry.undoOf;
    if (t) {
      t.set(ref, doc);
      return ref.id;
    }
    return ref.set(doc).then(() => ref.id);
  }

  /// Undo v2 (§11): тарихдаги `undo` юки — `nodes:[{id, mode:'create'|'update'|'delete', before, after}]`,
  /// `personal:[{uid, id, mode:'create', after}]`, `redirects:[{id, to}]`. Битта транзакция: ЖОРИЙ қийматлар `after`
  /// билан тенг бўлмаса (кейин ўзгарган) ёки яратилган тугунга кейин бошқалар боғланган бўлса — TREE_UNDO_CONFLICT
  /// {fields}; акс ҳолда `before` тикланади (йўқ эди — бўш), яратилганлар ўчирилади, ўчирилганлар тикланади, redirect'лар
  /// олинади; тарих `undone:true` ва янги `kind:'undo'` ёзуви (`undoable:false`). Ҳуқуқ: чақирувчи тарих компонентида
  /// (undoTreeOperation текширади) ВА ҳар ёзиладиган тугун ҳозир унинг оиласида ёки эгаси/ҳисоби ўзи ([treeNodeEditable]).
  /// Бошқа одам ҳисобига уланган тугуннинг қулфланган майдони (исм/сана) ЖОРИЙ қийматидан ўзгарадиган бўлса — рад (S0).
  /// Кейин тикланган тугунларнинг шахсий нусхалари ([syncPersonalCopies]).
  async function undoV2({ uid, myComp, hRef }) {
    const tp = (id) => db.collection('tree_persons').doc(id);
    const rel = (u, id) => db.collection('relatives').doc(u).collection('people').doc(id);
    const ts = () => admin.firestore.FieldValue.serverTimestamp();
    let synced = [];
    let cleared = new Map();
    let postUndo = null;
    const res = await db.runTransaction(async (t) => {
      const hs = await t.get(hRef);
      const h = hs.exists ? (hs.data() || {}) : null;
      if (!h) throw treeError('TREE_NODE_NOT_FOUND');
      if (h.undone) return { ok: true, alreadyUndone: true };
      const u = h.undo || {};
      postUndo = { personalMoves: u.personalMoves || [], personalRefs: u.personalRefs || [] };
      const nodes = Array.isArray(u.nodes) ? u.nodes : [];
      const personal = Array.isArray(u.personal) ? u.personal : [];
      const redirects = Array.isArray(u.redirects) ? u.redirects : [];
      const snaps = (nodes.length || personal.length)
        ? await t.getAll(...nodes.map((e) => tp(e.id)), ...personal.map((p) => rel(p.uid, p.id)))
        : [];
      const opIds = new Set(nodes.map((e) => e.id));
      const conflicts = new Set();
      const curOf = new Map();
      nodes.forEach((e, i) => {
        const s = snaps[i];
        const cur = s && s.exists ? (s.data() || {}) : null;
        curOf.set(e.id, cur);
        if (e.mode === 'delete') {
          if (cur) conflicts.add('exists');
          return;
        }
        if (!cur) {
          if (e.mode === 'update') conflicts.add('deleted');
          return;
        }
        if (!treeNodeEditable(cur, uid, myComp)) throw treeForeignNodeError('undoTreeOperation', uid, e.id);
        // Аудит 2 (fix2): claim'даги тугун (тирик қулф) ўчирилмайди ва боғланишлари қайта ёзилмайди.
        if (treeClaimLockLive(cur)) throw treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'undoTreeOperation', uid, nodeId: e.id });
        for (const [k, v] of Object.entries(e.after || {})) if (!sameVal(cur[k], v)) conflicts.add(k);
        // Яратилган тугун: кейин ҚЎШИЛГАН майдонлар ҳам (масалан, туғилган йили ёзилди) — ўзгариш.
        if (e.mode === 'create') {
          for (const [k, v] of Object.entries(cur)) {
            if (!['createdAt', 'updatedAt'].includes(k) && !(k in (e.after || {})) && !sameVal(v, null)) conflicts.add(k);
          }
        }
        if (e.mode === 'update' && treeClaimedByOther(cur, uid)) {
          const want = {};
          for (const k of Object.keys(e.after || {})) if (TREE_CLAIMED_LOCKED_FIELDS.includes(k)) want[k] = (e.before || {})[k];
          const locked = treeClaimedLockChanges(cur, want);
          if (locked.length) throw treeClaimedLockedError('undoTreeOperation', uid, e.id, locked);
        }
      });
      // Яратилган тугунга кейин бошқа (шу амалда бўлмаган) тугун боғланган бўлса — қайтарилмайди.
      for (const e of nodes.filter((x) => x.mode === 'create' && curOf.get(x.id))) {
        for (const f of TREE_LINK_FIELDS) {
          const q = await t.get(db.collection('tree_persons').where(f, '==', e.id).limit(20));
          if (q.docs.some((d) => !opIds.has(d.id))) conflicts.add(f);
        }
      }
      // Шахсий ёзув (аудит F9, fixer 2026-12-24): CRM майдонлари, кейин ўзгарган даража/томон ва альбом — альбомда расм
      // бўлса ўчирилмайди (photos подколлекцияси етим қолмасин).
      for (let i = 0; i < personal.length; i += 1) {
        const p = personal[i];
        const s = snaps[nodes.length + i];
        if (!s || !s.exists) continue;
        const cur = s.data() || {};
        for (const k of ['phone', 'notes', 'address']) if (!sameVal(cur[k], (p.after || {})[k])) conflicts.add(k);
        for (const k of ['relationDegree', 'side']) if (k in (p.after || {}) && !sameVal(cur[k], p.after[k])) conflicts.add(k);
        if (p.mode === 'create' && !(await t.get(rel(p.uid, p.id).collection('photos').limit(1))).empty) conflicts.add('photos');
      }
      if (conflicts.size) {
        throw treeError('TREE_UNDO_CONFLICT', { fields: [...conflicts].sort() }, { action: 'undoTreeOperation', uid, nodeId: hRef.id });
      }
      const changes = [];
      for (const e of nodes) {
        const cur = curOf.get(e.id);
        if (e.mode === 'create') {
          if (cur) t.delete(tp(e.id));
          changes.push({ nodeId: e.id, field: 'exists', before: true, after: false });
        } else if (e.mode === 'delete') {
          t.set(tp(e.id), { ...(e.before || {}), updatedAt: ts() });
          changes.push({ nodeId: e.id, field: 'exists', before: false, after: true });
        } else {
          const patch = {};
          const empt = [];
          for (const k of Object.keys(e.after || {})) {
            const b = (e.before || {})[k];
            if (b === undefined || b === null || b === '') {
              empt.push(k);
              if (TREE_SHARED_FIELDS.includes(k)) patch[k] = (k === 'birthDate' || TREE_LINK_FIELDS.includes(k)) ? null : '';
              else patch[k] = admin.firestore.FieldValue.delete();
            } else patch[k] = b;
            changes.push(historyChange(e.id, k, (e.after || {})[k], b));
          }
          t.set(tp(e.id), { ...patch, updatedAt: ts() }, { merge: true });
          cleared.set(e.id, empt);
        }
      }
      personal.forEach((p, i) => {
        const s = snaps[nodes.length + i];
        if (s && s.exists) t.delete(rel(p.uid, p.id));
      });
      for (const r of redirects) if (r && r.id) t.delete(db.collection('tree_redirects').doc(r.id));
      t.set(hRef, { undone: true, undoneAt: ts(), undoneBy: uid }, { merge: true });
      const undoId = writeTreeHistoryV2(t, {
        type: 'undo', kind: 'undo', componentId: h.componentId || myComp, actorUid: uid, opId: '',
        summary: `Қайтарилди: ${h.summary || h.kind || h.type || ''}`.slice(0, 300), changes, undoable: false,
        undoOf: hRef.id,
      });
      synced = nodes.filter((e) => e.mode !== 'create').map((e) => e.id);
      return { ok: true, undoId };
    });
    // S1 §12 (миграция бирлаштириши): шахсий ёзув кўчишлари ва ҳаволалари қайтади (транзакциядан кейин, `undone` бўлса).
    if (res && res.ok && !res.alreadyUndone && postUndo) {
      // Аудит F8: аввалдан бор ёзувга бирлаштирилган бўлса — у жойида қолади (фақат тўлдирилган майдонлар олинади).
      for (const m of postUndo.personalMoves || []) await api.undoRelativeMove(m, { undoKey: hRef.id });
      for (const r of postUndo.personalRefs || []) await undoRelativeRefChanges(r.changes || [], r.toId, r.fromId);
    }
    for (const id of synced) await syncPersonalCopies(id, { actorUid: uid, cleared: cleared.get(id) || [] });
    return res;
  }


  /// Тугун майдонлари учун тарих `changes` (§11): [before] → [after] ([created] — фақат `after`). Матн — фақат майдон номи.
  function historyChangesOf(nodeId, before, after, created = false) {
    const out = created ? [{ nodeId, field: 'exists', before: false, after: true }] : [];
    for (const k of Object.keys(after || {})) {
      if (['updatedAt', 'createdAt', 'createdBy', 'ownerUid', 'componentId'].includes(k)) continue;
      if (created && sameVal(after[k], null)) continue;
      if (!created && sameVal((before || {})[k], after[k])) continue;
      out.push(historyChange(nodeId, k, (before || {})[k], after[k], created));
    }
    return out;
  }

  /// Owner-dependent (Q6, §9.4, §20.1; эга 12-24 жавоби «ҳа» — S1_SPEC §22а; тавсия этилган сукут ҳам «ҳа»): шахсий ёзув
  /// ўчирилганда (эски рўйхат, `deleteRelativePerson`, аккаунт ўчириш занжири) бошқа одамлар (ўчирувчига тегишли бўлмаган
  /// тугунлар) боғланган тугун шажарада ҚОЛАДИ — фақат `ownerUid` олинади. `false` — аввалги хулқ (ҳар доим ўчади).
  const TREE_KEEP_SHARED_ON_DELETE = true;

  /// Шахсий ёзув ўчгандан кейин унинг тугуни (§9.4; триггер ва deleteRelativePerson — битта транзакция, тарих бир марта):
  /// эгаси [uid] ва ҳисобга уланмаган — ўчади (бошқалар боғланган бўлса ва [TREE_KEEP_SHARED_ON_DELETE] — фақат эгалик
  /// олинади); бошқа одам ҳисобига уланган — эгалик олинади (эскидек). Шу тугундан `pending` таклифлар → `cancelled`.
  /// Тарих v2 `type:'delete'` (`undoable:false`; S0 уни қайтармайди) — тугуннинг олдинги ҳолати ва шахсий ёзувнинг
  /// телефон/манзил/изоҳсиз нусхаси (§40). Қайтаради: 'missing' | 'not_owner' | 'self' | 'deleted' | 'unowned'.
  async function releaseOwnedNode(uid, pid, { personal = null, action = 'delete' } = {}) {
    const ref = db.collection('tree_persons').doc(pid);
    const ts = () => admin.firestore.FieldValue.serverTimestamp();
    return db.runTransaction(async (t) => {
      const s = await t.get(ref);
      if (!s.exists) return 'missing';
      const node = s.data() || {};
      const claimed = node.claimedBy || null;
      if ((node.ownerUid || '') !== uid) return 'not_owner';
      if (claimed && claimed === uid) return 'self';
      let shared = false;
      if (!claimed && TREE_KEEP_SHARED_ON_DELETE) {
        for (const f of TREE_LINK_FIELDS) {
          const q = await t.get(db.collection('tree_persons').where(f, '==', pid).limit(10));
          if (q.docs.some((d) => d.id !== pid && ((d.data() || {}).ownerUid || '') !== uid)) shared = true;
        }
      }
      const pending = await t.get(db.collection('tree_link_invites').where('fromNodeId', '==', pid)
        .where('status', '==', 'pending').limit(50));
      // Аудит 2 (fix2 2026-12-24): тугун ҳозир «Ҳа, бу менман» claim'ида (тирик `claimLock`) — ЎЧИРИЛМАЙДИ (claim'нинг T2'си
      // ҳеч қачон ўтмасди), фақат эгалик олинади (claim тугагач ҳисобга уланган тугун каби). Триггер рад эта олмайди: шахсий
      // ёзув аллақачон ўчган; deleteRelativePerson эса ёзувни ўчиришдан ОЛДИН рад этади (TREE_CLAIM_IN_PROGRESS).
      const claimLive = treeClaimLockLive(node);
      const mode = claimed || shared || claimLive ? 'unowned' : 'deleted';
      if (mode === 'deleted') t.delete(ref);
      else t.set(ref, { ownerUid: admin.firestore.FieldValue.delete(), updatedAt: ts() }, { merge: true });
      for (const inv of pending.docs) {
        t.set(inv.ref, { status: 'cancelled', cancelledReason: 'deleted', cancelledAt: ts() }, { merge: true });
      }
      const p = { ...(personal || {}) };
      for (const k of ['phone', 'address', 'notes', 'createdAt', 'updatedAt']) delete p[k];
      writeTreeHistoryV2(t, {
        type: 'delete', kind: 'delete', componentId: node.componentId || '', actorUid: uid, opId: '',
        summary: `«${node.fullName || ''}» ${mode === 'deleted' ? 'ўчирилди' : 'шахсий рўйхатдан олинди'}`,
        changes: mode === 'deleted'
          ? [{ nodeId: pid, field: 'exists', before: true, after: false }]
          : [{ nodeId: pid, field: 'owned', before: true, after: false }],
        undoable: false,
        data: { nodeId: pid, mode, shared, ...(claimLive ? { claimInProgress: true } : {}), nodeBefore: stripServerFields(node),
          personalBefore: personal ? p : null },
      });
      console.log(JSON.stringify({
        module: 'tree', action, result: mode, user: uid.slice(-4), nodeId: treeLogId(pid), shared, claimLive, cancelled: pending.size,
      }));
      return mode;
    });
  }

  const api = {
    parseBirthDateValue, profileAddressLine, profileSelfFields, profileSelfFieldsChanged,
    syncSelfRelativePerson, treeComponentIdFor, treeNodeFromRelative, TREE_CLAIMED_LOCKED_FIELDS,
    TREE_CLAIMED_LOCKED_MESSAGES, TREE_DAY_MS, treeNodeIsForeign, treeSelfNodeIsMine,
    treeClaimedByOther, treeClaimLockLive, treeClaimedLockChanges, omitTreeClaimedLocked, treeLogId,
    treeClaimedLockedError, treeNodeEditable, treeUsersInComp, TREE_FOREIGN_NODE_MESSAGES,
    treeForeignNodeError, stripServerFields, writeTreeHistory, TREE_BACKFILL_VERSION,
    TREE_GET_ALL_CHUNK, getDocsByPath, backfillTreePersons, resolveTreeRedirect,
    resolveTreeRedirects, rewriteRelativePersonRefs, rewriteComponentRelativeRefs, snapshotRelativePersonDoc,
    restoreRelativePersonDoc, undoRelativeRefChanges, deleteRelativePersonDocAdmin, ensureTreeForUid, ensureSelfNode,
    // S1: diff, 3 томонлама бирлаштириш, шахсий нусхалар.
    TREE_SHARED_FIELDS, TREE_LINK_FIELDS, TREE_NAME_PARTS, TREE_SAME_DAY_MS, sameVal, treeNameKey, treeDateSame,
    treeSharedOf, treeChangedFields, personalCopyPatch, syncPersonalCopies,
    // S1 §7: кўриниш кеш нусхаси.
    TREE_VIEW, viewFingerprint, compactTreeNode, resolveViewRefs, readViewParts, saveViewBuild, loadComponentView,
    // S1 §11, §13: хато кодлари, тарих v2, Undo v2.
    TREE_SERVER_COPY_FIELDS, TREE_ERRORS, treeError, historyValue, historyChange, historyChangesOf, writeTreeHistoryV2, undoV2,
    TREE_KEEP_SHARED_ON_DELETE, releaseOwnedNode,
  };
  // S1 §10, §12 (commit 6-7): ягона улаш йўли (claim ядроси, claim Undo) — tree_claim.js; шу ядро ёрдамчиларини ишлатади.
  Object.assign(api, require('./tree_claim').makeTreeClaim({ db, admin, functions, core: api, phoneGate }));
  // S1 §10.5, §12 (commit 7): FamilyLinks → шажара жойлаштириш (hook ва CLI миграция бир ядро).
  Object.assign(api, require('./tree_fl_place').makeFamilyLinkPlacer({ db, admin, core: api, phoneGate }));
  return api;
}

module.exports = { makeTreeCore, TREE_VIEW };
