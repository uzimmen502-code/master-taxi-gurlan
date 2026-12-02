'use strict';
/**
 * Тест ёрдамчиси: «AVA ҳамкори» ҳужжати (эга 2026-12-03 — сотиш ҳуқуқи `sm_partners`дан, Улгуржи тасдиғидан эмас).
 * Сукут: фаол, жорий оферта қабул қилинган, йўналиш чеклови бўш, вилоят ЙЎҚ (эски тестлар вилоятсиз ишлайди).
 */
const { PARTNER_OFFER_VERSION } = require('../../sm_partners');

async function seedSmPartner(db, id, data = {}) {
  await db.doc(`sm_partners/${id}`).set({
    status: 'active',
    legalStatus: 'yatt',
    companyName: 'Ҳамкор',
    directions: [],
    regionId: '',
    acceptance: { method: 'in_app_offer', offerVersion: PARTNER_OFFER_VERSION, acceptedBy: id, acceptedAtMs: Date.now() },
    version: 1,
    ...data,
  });
}

module.exports = { seedSmPartner };
