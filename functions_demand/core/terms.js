'use strict';

/**
 * ШАРТЛАР (ОФЕРТА) РОЗИЛИГИ — ВАҚТ СЕРВЕРДА (CLAUDE.md 18-банд — клиентга ишонма; эга 2026-12-18).
 *
 * Битта манба (7-банд): `createLogisticsOrder` (api/logistics.js) ва `createDemand`
 * (api/create_demand.js) иккаласи шу ердан фойдаланади.
 *
 *   - клиент `termsAcceptedAt` — ФАҚАТ «рози: ҳа/йўқ» белгиси (`true` ёки бўш бўлмаган
 *     матн); вақт клиентдан ОЛИНМАЙДИ — уни чақирувчи СЕРВЕР вақти билан ёзади;
 *   - `termsVersion` фақат чақирувчи шакл (`versionPattern`) берса текширилади:
 *     бўш эмас, ≤ `versionMaxLen` белги, шаклга мос; бузуқ → `versionInvalid: true`
 *     (рад этишни чақирувчи ўз хато коди билан қилади);
 *   - версия фақат розилик билан сақланади (розиликсиз версия маъносиз → `null`);
 *   - ҳеч нарса юбормаган эски клиент → `{ accepted: false, version: null }` (рад ЭТИЛМАЙДИ).
 */

/** Клиент белгиси розиликми: `true` ёки бўш бўлмаган матн; қолгани (йўқ/false/бўш) — йўқ. */
function termsAcceptedFlag(rawAt) {
  return rawAt === true || (typeof rawAt === 'string' && rawAt.trim() !== '');
}

/**
 * @param {object} input клиент юкламаси (`termsAcceptedAt`, `termsVersion`)
 * @param {object} [opts]
 * @param {RegExp} [opts.versionPattern] версия шакли; берилмаса версия ўқилмайди (`null`)
 * @param {number} [opts.versionMaxLen=64]
 * @returns {{ accepted: boolean, version: (string|null), versionInvalid: boolean }}
 */
function termsAcceptanceOf(input, opts = {}) {
  const src = input || {};
  const accepted = termsAcceptedFlag(src.termsAcceptedAt);
  const { versionPattern } = opts;
  const maxLen = Number.isInteger(opts.versionMaxLen) ? opts.versionMaxLen : 64;
  let version = null;
  let versionInvalid = false;
  const rawVersion = src.termsVersion;
  if (versionPattern && rawVersion !== undefined && rawVersion !== null) {
    if (typeof rawVersion !== 'string' || rawVersion.length === 0
        || rawVersion.length > maxLen || !versionPattern.test(rawVersion)) {
      versionInvalid = true;
    } else {
      version = rawVersion;
    }
  }
  return { accepted, version: accepted ? version : null, versionInvalid };
}

module.exports = { termsAcceptedFlag, termsAcceptanceOf };
