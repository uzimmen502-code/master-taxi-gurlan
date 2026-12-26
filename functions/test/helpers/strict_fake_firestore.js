'use strict';
/**
 * ҚАТЪИЙ хотирадаги Firestore тақлиди — эмуляторсиз unit-тестлар учун (invite_bonus.test.js).
 *
 * «Қатъий» — ишлаб чиқаришдаги хатони яширмайди (юмшоқ тақлид bug яширади):
 *   • транзакцияда ёзишдан кейин ўқиш — хато (Firestore қоидаси: барча ўқишлар ёзишлардан олдин);
 *   • `create` мавжуд ҳужжатга — ALREADY_EXISTS (code 6); `update` йўқ ҳужжатга — NOT_FOUND (code 5);
 *   • `undefined` қиймат — хато (admin SDK сукути); `FieldValue.delete()` merge'сиз `set`да — хато;
 *   • транзакциялар ҳақиқатан параллел юради (ҳар `t.get` — event loop'га қайтиш) ва commit'да ўқилган ҳужжат/сўров
 *     ўзгарган бўлса транзакция ҚАЙТА ишга тушади (optimistic; натижа — serializable, ишлаб чиқаришдаги каби);
 *     [maxAttempts] уринишдан кейин ABORTED (code 10);
 *   • commit атомик: бирор ёзув шарти бузилса — ҳеч нарса ёзилмайди.
 * Қўллаб-қувватлайди: collection/doc, get/set(merge)/update(нуқтали йўл)/create/delete, getAll, where (== != < <= > >= in
 * array-contains), orderBy, limit, count(), runTransaction (get doc/query, set, update, create, delete),
 * FieldValue.serverTimestamp/increment/delete, Timestamp.fromMillis.
 * Тест ёрдамчилари: db._seed, db._data, db._paths, db._fingerprint (ҳар ёзув версияни оширади — «ҳеч нарса ёзилмади»
 * текшируви учун), db._stats.
 */

class FakeTimestamp {
  constructor(ms) { this._ms = ms; }
  toMillis() { return this._ms; }
  toDate() { return new Date(this._ms); }
  isEqual(o) { return o instanceof FakeTimestamp && o._ms === this._ms; }
  static fromMillis(ms) { return new FakeTimestamp(ms); }
  static now() { return new FakeTimestamp(Date.now()); }
}
class Sentinel {
  constructor(kind, n) { this.kind = kind; this.n = n; }
  isEqual(o) { return o instanceof Sentinel && o.kind === this.kind && o.n === this.n; }
}
const FieldValue = Object.freeze({
  serverTimestamp: () => new Sentinel('ts'),
  increment: (n) => {
    if (typeof n !== 'number' || !Number.isFinite(n)) throw new Error('FieldValue.increment: number required');
    return new Sentinel('inc', n);
  },
  delete: () => new Sentinel('del'),
});
const DELETE = Symbol('delete');
const tick = () => new Promise((r) => setImmediate(r));
const fsError = (code, message) => Object.assign(new Error(message), { code });

const isPlain = (v) => v !== null && typeof v === 'object' && !Array.isArray(v) && !(v instanceof FakeTimestamp) && !(v instanceof Sentinel);
function clone(v) {
  if (Array.isArray(v)) return v.map(clone);
  if (isPlain(v)) { const o = {}; for (const [k, x] of Object.entries(v)) o[k] = clone(x); return o; }
  return v;
}
const cmpVal = (v) => (v instanceof FakeTimestamp ? v.toMillis() : v);
const same = (a, b) => JSON.stringify(cmpVal(a)) === JSON.stringify(cmpVal(b));
function fieldOf(obj, path) {
  let cur = obj;
  for (const p of String(path).split('.')) {
    if (!isPlain(cur)) return undefined;
    cur = cur[p];
  }
  return cur;
}

function makeFirestore({ nowMs = () => Date.now() } = {}) {
  const docs = new Map(); // path → { data, version }
  let versionSeq = 0;
  let autoSeq = 0;
  const stats = { commits: 0, txAttempts: 0, txRetries: 0, reads: 0 };
  const versionOf = (path) => (docs.has(path) ? docs.get(path).version : 0);
  const put = (path, data) => docs.set(path, { data, version: ++versionSeq });

  /** Сақлаш учун қиймат (тўлиқ алмаштириш): sentinel'лар аниқ қийматга; undefined/функция — хато. */
  function resolve(value, prev, { allowDelete }) {
    if (value === undefined) throw new Error('Value for argument "data" is not a valid Firestore document. Cannot use "undefined" as a Firestore value.');
    if (typeof value === 'function' || typeof value === 'symbol') throw new Error('Invalid Firestore value');
    if (value instanceof Sentinel) {
      if (value.kind === 'ts') return new FakeTimestamp(nowMs());
      if (value.kind === 'inc') return (typeof prev === 'number' ? prev : 0) + value.n;
      if (!allowDelete) throw new Error('FieldValue.delete() must appear at the top-level and can only be used in update() or set() with {merge:true}.');
      return DELETE;
    }
    if (Array.isArray(value)) {
      return value.map((x) => {
        if (x instanceof Sentinel) throw new Error('FieldValue sentinels cannot be used inside arrays');
        return resolve(x, undefined, { allowDelete: false });
      });
    }
    if (isPlain(value)) {
      const out = {};
      for (const [k, x] of Object.entries(value)) out[k] = resolve(x, undefined, { allowDelete: false });
      return out;
    }
    return value;
  }
  /** set(…, {merge:true}): ичма-ич map'лар рекурсив бирлашади. */
  function mergeInto(prev, patch) {
    const out = isPlain(prev) ? { ...prev } : {};
    for (const [k, v] of Object.entries(patch)) {
      if (isPlain(v)) { out[k] = mergeInto(out[k], v); continue; }
      const r = resolve(v, out[k], { allowDelete: true });
      if (r === DELETE) delete out[k]; else out[k] = r;
    }
    return out;
  }
  /** update(): нуқтали йўллар; map қиймат майдонни тўлиқ алмаштиради. */
  function applyUpdate(prev, patch) {
    const out = clone(prev);
    for (const [path, v] of Object.entries(patch)) {
      const parts = path.split('.');
      if (parts.some((p) => !p)) throw new Error(`Invalid field path "${path}"`);
      let o = out;
      for (const p of parts.slice(0, -1)) {
        if (!isPlain(o[p])) o[p] = {};
        o = o[p];
      }
      const last = parts[parts.length - 1];
      const r = resolve(v, o[last], { allowDelete: true });
      if (r === DELETE) delete o[last]; else o[last] = r;
    }
    return out;
  }
  function checkData(data) {
    if (!isPlain(data)) throw new Error('Firestore document data must be a plain object');
  }
  /** Ёзувни жорий ҳолатга қўллаш (шарт бузилса — хато). [cur] — path → data|null. */
  function applyWrite(w, cur) {
    const prev = cur(w.path);
    if (w.op === 'create') {
      if (prev !== null) throw fsError(6, `6 ALREADY_EXISTS: Document already exists: ${w.path}`);
      return resolve(w.data, undefined, { allowDelete: false });
    }
    if (w.op === 'update') {
      if (prev === null) throw fsError(5, `5 NOT_FOUND: No document to update: ${w.path}`);
      return applyUpdate(prev, w.data);
    }
    if (w.op === 'set') return w.merge ? mergeInto(prev, w.data) : resolve(w.data, undefined, { allowDelete: false });
    if (w.op === 'delete') return null;
    throw new Error(`unknown op ${w.op}`);
  }
  const current = (path) => (docs.has(path) ? docs.get(path).data : null);
  function writeNow(w) {
    const next = applyWrite(w, current);
    if (next === null) docs.delete(w.path); else put(w.path, next);
  }

  function snapOf(path) {
    stats.reads += 1;
    const exists = docs.has(path);
    const data = exists ? clone(docs.get(path).data) : undefined;
    return {
      id: path.split('/').pop(), ref: docRef(path), exists,
      data: () => (exists ? clone(data) : undefined),
      get: (f) => (exists ? clone(fieldOf(data, f)) : undefined),
    };
  }
  function docRef(path) {
    return {
      __kind: 'doc', id: path.split('/').pop(), path,
      async get() { await tick(); return snapOf(path); },
      async set(data, opts) { checkData(data); writeNow({ op: 'set', path, data: clone(data), merge: !!(opts && opts.merge) }); },
      async update(data) { checkData(data); writeNow({ op: 'update', path, data: clone(data) }); },
      async create(data) { checkData(data); writeNow({ op: 'create', path, data: clone(data) }); },
      async delete() { writeNow({ op: 'delete', path }); },
      collection: (name) => colRef(`${path}/${name}`),
    };
  }
  function runQuery(colPath, state) {
    let snaps = [...docs.keys()]
      .filter((k) => k.startsWith(`${colPath}/`) && !k.slice(colPath.length + 1).includes('/'))
      .sort()
      .map((k) => snapOf(k))
      .filter((s) => state.filters.every((f) => {
        const v = fieldOf(s.data(), f.field);
        switch (f.op) {
          case '==': return same(v, f.value);
          case '!=': return v !== undefined && !same(v, f.value);
          case 'in': return f.value.some((x) => same(v, x));
          case 'array-contains': return Array.isArray(v) && v.some((x) => same(x, f.value));
          case '<': return v != null && cmpVal(v) < cmpVal(f.value);
          case '<=': return v != null && cmpVal(v) <= cmpVal(f.value);
          case '>': return v != null && cmpVal(v) > cmpVal(f.value);
          case '>=': return v != null && cmpVal(v) >= cmpVal(f.value);
          default: throw new Error(`unsupported operator ${f.op}`);
        }
      }));
    for (const o of [...state.orderBy].reverse()) {
      snaps = snaps.filter((s) => fieldOf(s.data(), o.field) !== undefined);
      snaps.sort((a, b) => {
        const av = cmpVal(fieldOf(a.data(), o.field)); const bv = cmpVal(fieldOf(b.data(), o.field));
        const c = av < bv ? -1 : (av > bv ? 1 : 0);
        return o.dir === 'desc' ? -c : c;
      });
    }
    const total = snaps.length;
    if (state.limit) snaps = snaps.slice(0, state.limit);
    return { snaps, total, sig: snaps.map((s) => `${s.ref.path}@${versionOf(s.ref.path)}`).join('|') };
  }
  function colRef(colPath) {
    const make = (state) => ({
      __kind: 'query',
      __run: () => runQuery(colPath, state),
      doc: (id) => {
        if (id === undefined) return docRef(`${colPath}/auto${String(++autoSeq).padStart(6, '0')}`);
        if (typeof id !== 'string' || !id || id.includes('/')) throw new Error(`Invalid document id "${id}"`);
        return docRef(`${colPath}/${id}`);
      },
      where: (field, op, value) => {
        if (value === undefined) throw new Error('where(): undefined value');
        if (op === 'in' && (!Array.isArray(value) || !value.length || value.length > 30)) throw new Error('where(in): 1…30 values');
        return make({ ...state, filters: [...state.filters, { field, op, value }] });
      },
      orderBy: (field, dir) => make({ ...state, orderBy: [...state.orderBy, { field, dir: dir === 'desc' ? 'desc' : 'asc' }] }),
      limit: (n) => {
        if (!Number.isSafeInteger(n) || n < 1) throw new Error('limit(): positive integer');
        return make({ ...state, limit: n });
      },
      async get() { await tick(); const r = runQuery(colPath, state); return { docs: r.snaps, empty: r.snaps.length === 0, size: r.snaps.length }; },
      count: () => ({ async get() { await tick(); const n = runQuery(colPath, { ...state, limit: 0 }).total; return { data: () => ({ count: n }) }; } }),
    });
    return make({ filters: [], orderBy: [], limit: 0 });
  }

  async function runTransaction(fn, opts) {
    const maxAttempts = (opts && opts.maxAttempts) || 5;
    for (let attempt = 1; attempt <= maxAttempts; attempt++) {
      stats.txAttempts += 1;
      const reads = new Map();
      const queries = [];
      const writes = [];
      let wrote = false;
      let closed = false;
      const guard = (reading) => {
        if (closed) throw new Error('Transaction is closed');
        if (reading && wrote) throw new Error('Firestore transactions require all reads to be executed before all writes.');
      };
      const push = (w) => { guard(false); wrote = true; writes.push(w); return t; };
      const t = {
        async get(target) {
          guard(true);
          if (!target || (target.__kind !== 'doc' && target.__kind !== 'query')) throw new Error('t.get(): DocumentReference or Query required');
          await tick();
          if (target.__kind === 'doc') {
            if (!reads.has(target.path)) reads.set(target.path, versionOf(target.path));
            return snapOf(target.path);
          }
          const r = target.__run();
          queries.push({ q: target, sig: r.sig });
          return { docs: r.snaps, empty: r.snaps.length === 0, size: r.snaps.length };
        },
        set(ref, data, o) { checkData(data); return push({ op: 'set', path: ref.path, data: clone(data), merge: !!(o && o.merge) }); },
        update(ref, data) { checkData(data); return push({ op: 'update', path: ref.path, data: clone(data) }); },
        create(ref, data) { checkData(data); return push({ op: 'create', path: ref.path, data: clone(data) }); },
        delete(ref) { return push({ op: 'delete', path: ref.path }); },
      };
      const result = await fn(t);
      closed = true;
      // ── commit (синхрон — атомик) ──
      let conflict = false;
      for (const [path, ver] of reads) if (versionOf(path) !== ver) conflict = true;
      for (const q of queries) if (q.q.__run().sig !== q.sig) conflict = true;
      if (conflict) {
        stats.txRetries += 1;
        await tick();
        continue;
      }
      const staged = new Map();
      const cur = (path) => (staged.has(path) ? staged.get(path) : current(path));
      for (const w of writes) staged.set(w.path, applyWrite(w, cur)); // хато — ҳеч нарса ёзилмайди
      for (const [path, data] of staged) {
        if (data === null) docs.delete(path); else put(path, data);
      }
      stats.commits += 1;
      return result;
    }
    throw fsError(10, '10 ABORTED: Too much contention on these documents. Please try again.');
  }

  return {
    collection: (name) => colRef(name),
    doc: (path) => docRef(path),
    async getAll(...refs) { await tick(); return refs.map((r) => snapOf(r.path)); },
    runTransaction,
    // ── тест ёрдамчилари ──
    _seed(path, data) { put(path, resolve(clone(data), undefined, { allowDelete: false })); },
    _data(path) { return docs.has(path) ? clone(docs.get(path).data) : undefined; },
    _paths(prefix) { return [...docs.keys()].filter((k) => !prefix || k.startsWith(`${prefix}/`)).sort(); },
    _fingerprint() { return [...docs.keys()].sort().map((k) => `${k}@${docs.get(k).version}`).join('\n'); },
    _stats: stats,
  };
}

/** `admin` тақлиди: firestore.FieldValue/Timestamp ва auth().getUserByPhoneNumber ([authUsers] — '+998…' → { uid, creationMs }). */
function makeAdmin(db, authUsers = new Map()) {
  const firestore = () => db;
  firestore.FieldValue = FieldValue;
  firestore.Timestamp = FakeTimestamp;
  return {
    firestore,
    auth: () => ({
      async getUserByPhoneNumber(phone) {
        await tick();
        const u = authUsers.get(phone);
        if (!u) throw Object.assign(new Error('There is no user record corresponding to the provided identifier.'), { code: 'auth/user-not-found' });
        // Firebase Auth `creationTime` — UTC матн (сония аниқлигида).
        return { uid: u.uid, phoneNumber: phone, metadata: { creationTime: new Date(u.creationMs).toUTCString() } };
      },
    }),
  };
}

module.exports = { makeFirestore, makeAdmin, FakeTimestamp, FieldValue };
