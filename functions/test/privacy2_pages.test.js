/**
 * /clip ва /s саҳифалари (эга 2026-12-15 «ҳа»: превью расмлари uid папкаларга ўтади, ОЛИБ ТАШЛАНМАЙДИ) — соф.
 *   • HTML'да (meta, ҳавола, img/video) эга телефони йўқ, агар ҳужжатда телефонсиз нусха бўлса;
 *   • URL фақат ҳужжат майдонидан (телефондан ясалмайди);
 *   • кўчирилмаган ҳужжат — аввалги расм/видео кўрсатилаверади (кесилмайди).
 *   node test/privacy2_pages.test.js
 */
'use strict';
const assert = require('assert');
const page = require('../tv_clip_page');
const shop = require('../shop_links');

const P = '998901234567';
const UID = 'Xq7PzR2mK9bT4wLs8VnD3cYh1J0a';
const st = (p) => `https://firebasestorage.googleapis.com/v0/b/master-taxi-gurlan.firebasestorage.app/o/${encodeURIComponent(p)}?alt=media&token=t`;
let pass = 0;
let fail = 0;
const check = (name, fn) => {
  try { fn(); pass += 1; console.log(`PASS - ${name}`); } catch (e) { fail += 1; console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
const noPhone = (html) => !html.includes(P) && !html.includes(P.slice(3)) && !html.includes(encodeURIComponent(P));

check('C1 ko‘chirilgan klip: og:image/og:video/poster — uid yo‘li; HTML’da egasi raqami yo‘q (ownerPhone hujjatda bo‘lsa ham)', () => {
  const clip = {
    title: 'Olma', status: 'active', ownerPhone: P, ownerName: 'Ali',
    posterUrl: st(`tv_clips_u/${UID}/poster_1.jpg`), videoUrl: st(`tv_clips_u/${UID}/1.mp4`),
  };
  const html = page.buildClipPageHtml({ clip, pageUrl: 'https://ava.uz/clip/c1', appUrl: 'https://play/x', altUrl: 'https://ava.uz/apk' });
  assert.ok(html.includes('og:image') && html.includes('tv_clips_u'));
  assert.ok(noPhone(html), 'telefon bor');
});
check('C2 variantlar hali telefon papkasida, xom video ko‘chirilgan — og:video telefonsiz xom fayl (variant emas)', () => {
  const clip = {
    title: 'x', ownerPhone: P, posterUrl: st(`tv_clips_u/${UID}/p.jpg`), videoUrl: st(`tv_clips_u/${UID}/1.mp4`),
    videoVariants: { '720p': st(`tv_clips/${P}/out/720.mp4`), '480p': st(`tv_clips/${P}/out/480.mp4`) },
  };
  assert.strictEqual(page.pickMp4Url(clip), st(`tv_clips_u/${UID}/1.mp4`));
  assert.ok(noPhone(page.buildClipPageHtml({ clip, pageUrl: 'https://ava.uz/clip/c1' })));
});
check('C3 telefonsiz variant bo‘lsa — aввалги тартиб (720p) сақланади', () => {
  const clip = { ownerPhone: P, videoVariants: { '720p': 'https://cdn.ava.uz/v/c1/720.mp4', '480p': 'https://cdn.ava.uz/v/c1/480.mp4' }, videoUrl: st(`tv_clips/${P}/1.mp4`) };
  assert.strictEqual(page.pickMp4Url(clip), 'https://cdn.ava.uz/v/c1/720.mp4');
});
check('C4 ko‘chirilMAGAN klip — eski telefonli poster/video ko‘rsatilaveradi (kesilmaydi), boshqa joyga telefon qo‘shilmaydi', () => {
  const clip = { title: 't', ownerPhone: P, posterUrl: st(`tv_clips/${P}/p.jpg`), videoUrl: st(`tv_clips/${P}/1.mp4`) };
  const html = page.buildClipPageHtml({ clip, pageUrl: 'https://ava.uz/clip/c1' });
  assert.ok(html.includes('og:image') && html.includes('og:video'), 'no stripping');
  const withoutMedia = html.split(page.escapeHtml(st(`tv_clips/${P}/p.jpg`))).join('').split(page.escapeHtml(st(`tv_clips/${P}/1.mp4`))).join('');
  assert.ok(noPhone(withoutMedia), 'faqat media URL’larida');
});
check('C5 preferPhoneFreeUrl: bo‘shlar o‘tkaziladi; hammasi telefonli — birinchisi', () => {
  assert.strictEqual(page.preferPhoneFreeUrl(['', null, st(`tv_clips/${P}/a`), st(`tv_shop_u/${UID}/b`)], P), st(`tv_shop_u/${UID}/b`));
  assert.strictEqual(page.preferPhoneFreeUrl([st(`tv_clips/${P}/a`), st(`tv_clips/${P}/b`)], P), st(`tv_clips/${P}/a`));
  assert.strictEqual(page.preferPhoneFreeUrl([], P), '');
});

check('S1 /s kartochka: rasm ko‘chirilgan bo‘lsa — uid nusxa; ko‘chirilmagan — birinchi rasm (kesilmaydi)', () => {
  assert.strictEqual(shop.itemCardOf({ title: 'a', price: 1, ownerPhone: P,
    photoUrls: [st(`tv_shop/${P}/1.jpg`), st(`tv_shop_u/${UID}/2.jpg`)] }).photoUrl, st(`tv_shop_u/${UID}/2.jpg`));
  assert.strictEqual(shop.itemCardOf({ title: 'a', ownerPhone: P, photoUrls: [st(`tv_shop/${P}/1.jpg`)] }).photoUrl, st(`tv_shop/${P}/1.jpg`));
  assert.strictEqual(shop.itemCardOf({ title: 'a', ownerPhone: P, photoUrl: st(`tv_shop_u/${UID}/x.jpg`) }).photoUrl, st(`tv_shop_u/${UID}/x.jpg`));
  assert.deepStrictEqual(Object.keys(shop.itemCardOf({ title: 'a', ownerPhone: P })).sort(), ['photoUrl', 'price', 'title']);
});
check('S2 /s sahifa HTML: ko‘chirilgan rasmlar bilan — telefon yo‘q (og:image, img, havolalar)', () => {
  const items = [{ title: 'Olma', price: 5000, ownerPhone: P, photoUrls: [st(`tv_shop_u/${UID}/1.jpg`)] }].map(shop.itemCardOf);
  const html = shop.buildShopPageHtml({ shopName: 'Dokon', items, pageUrl: 'https://ava.uz/s/AbCdEfGh23',
    webUrl: 'https://ava.uz/?shop=AbCdEfGh23&src=link', appUrl: shop.playUrlWithReferrer('https://play/x', 'AbCdEfGh23', 'link') });
  assert.ok(html.includes('og:image') && html.includes('tv_shop_u'));
  assert.ok(noPhone(html));
});

console.log(`\n${pass}/${pass + fail} privacy2 pages checks passed.`);
process.exit(fail ? 1 : 0);
