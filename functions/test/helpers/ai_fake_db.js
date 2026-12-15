'use strict';
/**
 * AVA AI воситалари тестлари учун хотирадаги Firestore тақлиди (эмулятор шарт эмас).
 * Қўллаб-қувватлайди: collection/doc (ичма-ич), get/set(merge)/update/delete, getAll, where (== in array-contains
 * array-contains-any < <= > >=), orderBy, limit, runTransaction (t.get/t.set/t.update), batch.
 * Ҳар сўров `db.queries` га ёзилади — тест уни firestore.indexes.json билан солиштиради (янги индекс керакмасми).
 */

const fs = require('fs');
const path = require('path');

class FakeTs {
  constructor(ms) { this.ms = ms; }
  toMillis() { return this.ms; }
  toDate() { return new Date(this.ms); }
}
const SERVER_TS = Symbol('serverTimestamp');

function getField(obj, fieldPath) {
  let cur = obj;
  for (const p of String(fieldPath).split('.')) {
    if (cur == null || typeof cur !== 'object') return undefined;
    cur = cur[p];
  }
  return cur;
}
const cmpVal = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : v);
const eq = (a, b) => {
  const x = cmpVal(a); const y = cmpVal(b);
  return JSON.stringify(x) === JSON.stringify(y);
};

function applyData(prev, data, merge) {
  const out = merge ? { ...(prev || {}) } : {};
  for (const [k, v] of Object.entries(data)) out[k] = v === SERVER_TS ? new FakeTs(Date.now()) : v;
  return out;
}

function makeDb() {
  const store = new Map();
  const queries = [];
  let autoId = 0;
  const snapOf = (p) => ({
    id: p.split('/').pop(),
    ref: docRef(p),
    exists: store.has(p),
    data: () => (store.has(p) ? { ...store.get(p) } : undefined),
  });
  function docRef(p) {
    return {
      id: p.split('/').pop(),
      path: p,
      async get() { return snapOf(p); },
      async set(data, opts) { store.set(p, applyData(store.get(p), data, !!(opts && opts.merge))); },
      async update(data) {
        if (!store.has(p)) throw new Error(`NOT_FOUND ${p}`);
        store.set(p, applyData(store.get(p), data, true));
      },
      async delete() { store.delete(p); },
      collection: (name) => colRef(`${p}/${name}`),
    };
  }
  function colRef(p) {
    const make = (state) => {
      const api = {
        doc: (id) => docRef(`${p}/${id || `auto${++autoId}`}`),
        where: (field, op, value) => make({ ...state, filters: [...state.filters, { field, op, value }] }),
        orderBy: (field, dir) => make({ ...state, orderBy: [...state.orderBy, { field, dir: dir === 'desc' ? 'desc' : 'asc' }] }),
        limit: (n) => make({ ...state, limit: n }),
        async get() {
          queries.push({ collection: p.split('/').filter((_, i) => i % 2 === 0).pop(), path: p, filters: state.filters.map((f) => ({ field: f.field, op: f.op })), orderBy: state.orderBy, limit: state.limit });
          for (const f of state.filters) {
            if ((f.op === 'in' || f.op === 'array-contains-any') && (!Array.isArray(f.value) || f.value.length === 0 || f.value.length > 30)) {
              throw new Error(`INVALID_IN ${f.field}`);
            }
          }
          let docs = [...store.keys()]
            .filter((k) => k.startsWith(`${p}/`) && !k.slice(p.length + 1).includes('/'))
            .map((k) => snapOf(k))
            .filter((s) => state.filters.every((f) => {
              const v = getField(s.data(), f.field);
              switch (f.op) {
                case '==': return eq(v, f.value);
                case 'in': return f.value.some((x) => eq(v, x));
                case 'array-contains': return Array.isArray(v) && v.some((x) => eq(x, f.value));
                case 'array-contains-any': return Array.isArray(v) && v.some((x) => f.value.some((y) => eq(x, y)));
                case '<': return v != null && cmpVal(v) < cmpVal(f.value);
                case '<=': return v != null && cmpVal(v) <= cmpVal(f.value);
                case '>': return v != null && cmpVal(v) > cmpVal(f.value);
                case '>=': return v != null && cmpVal(v) >= cmpVal(f.value);
                default: throw new Error(`OP ${f.op}`);
              }
            }));
          for (const o of [...state.orderBy].reverse()) {
            docs = docs.filter((s) => getField(s.data(), o.field) !== undefined);
            docs.sort((a, b) => {
              const av = cmpVal(getField(a.data(), o.field)); const bv = cmpVal(getField(b.data(), o.field));
              const c = av < bv ? -1 : (av > bv ? 1 : 0);
              return o.dir === 'desc' ? -c : c;
            });
          }
          if (state.limit) docs = docs.slice(0, state.limit);
          return { docs, empty: docs.length === 0, size: docs.length };
        },
      };
      return api;
    };
    return make({ filters: [], orderBy: [], limit: 0 });
  }
  const db = {
    _store: store,
    queries,
    collection: (name) => colRef(name),
    async getAll(...refs) { return refs.map((r) => snapOf(r.path)); },
    async runTransaction(fn) {
      const writes = [];
      const t = {
        get: (ref) => (typeof ref.get === 'function' ? ref.get() : null),
        set: (ref, data, opts) => { writes.push(() => ref.set(data, opts)); return t; },
        update: (ref, data) => { writes.push(() => ref.update(data)); return t; },
        delete: (ref) => { writes.push(() => ref.delete()); return t; },
      };
      const out = await fn(t);
      for (const w of writes) await w();
      return out;
    },
    batch() {
      const ops = [];
      return {
        set: (ref, data, opts) => ops.push(() => ref.set(data, opts)),
        update: (ref, data) => ops.push(() => ref.update(data)),
        delete: (ref) => ops.push(() => ref.delete()),
        async commit() { for (const op of ops) await op(); },
      };
    },
    seed(p, data) { store.set(p, data); },
    read(p) { return store.get(p); },
    list(prefix) { return [...store.keys()].filter((k) => k.startsWith(`${prefix}/`) && !k.slice(prefix.length + 1).includes('/')).map((k) => ({ id: k.split('/').pop(), ...store.get(k) })); },
  };
  return db;
}

// ── Индекс текшируви ──
const INDEX_FILE = path.join(__dirname, '..', '..', '..', 'firestore.indexes.json');
const EQ_OPS = ['==', 'in', 'array-contains', 'array-contains-any'];

/**
 * Сўров мавжуд индекслар билан бажариладими:
 *  - тартиб ва диапазон йўқ (фақат тенглик/in/array-contains) → бир майдонли индекслар бирлашади (композит шарт эмас);
 *  - бор бўлса → композит индекс керак: тенглик майдонлари (ихтиёрий тартибда) + охирида orderBy майдон(лар)и/диапазон.
 */
function queryIndexed(q, indexes) {
  const eqF = q.filters.filter((f) => EQ_OPS.includes(f.op));
  const range = q.filters.filter((f) => !EQ_OPS.includes(f.op));
  if (!q.orderBy.length && !range.length) return true;
  const order = q.orderBy.length ? q.orderBy : range.map((r) => ({ field: r.field, dir: 'asc' }));
  return indexes.some((ix) => {
    if (ix.collectionGroup !== q.collection || ix.queryScope !== 'COLLECTION') return false;
    const fields = ix.fields;
    if (fields.length !== eqF.length + order.length) return false;
    const head = fields.slice(0, eqF.length);
    const tail = fields.slice(eqF.length);
    const headOk = eqF.every((f) => head.some((h) => h.fieldPath === f.field
      && ((f.op === 'array-contains' || f.op === 'array-contains-any') ? h.arrayConfig === 'CONTAINS' : !!h.order)));
    const tailOk = order.every((o, i) => tail[i].fieldPath === o.field && tail[i].order === (o.dir === 'desc' ? 'DESCENDING' : 'ASCENDING'));
    return headOk && tailOk;
  });
}

function loadIndexes() {
  return JSON.parse(fs.readFileSync(INDEX_FILE, 'utf8')).indexes;
}

module.exports = { makeDb, FakeTs, SERVER_TS, queryIndexed, loadIndexes };
