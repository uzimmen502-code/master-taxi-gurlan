/**
 * `owned_storage_path.js` — соф (Firestore/Storage керак эмас). S1/S7 (аудит 2026-12-07).
 *   node test/owned_storage_path.test.js
 */
'use strict';
const assert = require('assert');
const { ownedStoragePath } = require('../owned_storage_path');

const U = '998901234567';
let n = 0;
const eq = (a, b) => { assert.strictEqual(a, b); n += 1; };

// Позитив: ўз папкаси (12 рақам, эски 9 рақамли алиас, + билан эга, қисқа синов ID айнан тенг).
eq(ownedStoragePath(`dating/${U}/a.jpg`, 'dating', U), `dating/${U}/a.jpg`);
eq(ownedStoragePath('dating/901234567/a.jpg', 'dating', U), 'dating/901234567/a.jpg');
eq(ownedStoragePath(`dating/${U}/a.jpg`, 'dating', '901234567'), `dating/${U}/a.jpg`);
eq(ownedStoragePath(`relatives/${U}/1_ab.jpg`, 'relatives', `+${U}`), `relatives/${U}/1_ab.jpg`);
eq(ownedStoragePath('dating/55021/a.jpg', 'dating', '55021'), 'dating/55021/a.jpg');
eq(ownedStoragePath(`  dating/${U}/a.jpg  `, 'dating', U), `dating/${U}/a.jpg`);

// Негатив: бегона эга, бошқа илдиз, ички папка, йўл ўтиш, бўш бўлак, эга/йўл йўқ.
eq(ownedStoragePath('dating/998911111111/a.jpg', 'dating', U), null);
eq(ownedStoragePath(`tv_clips/${U}/a.mp4`, 'dating', U), null);
eq(ownedStoragePath(`dating/${U}/sub/a.jpg`, 'dating', U), null);
eq(ownedStoragePath(`dating/${U}/..`, 'dating', U), null);
eq(ownedStoragePath(`dating/../${U}/a.jpg`, 'dating', U), null);
eq(ownedStoragePath(`dating//${U}/a.jpg`, 'dating', U), null);
eq(ownedStoragePath(`/dating/${U}/a.jpg`, 'dating', U), null);
eq(ownedStoragePath(`dating/${U}/a.jpg`, 'dating', ''), null);
eq(ownedStoragePath(`dating/${U}/a.jpg`, 'dating', null), null);
eq(ownedStoragePath('', 'dating', U), null);
eq(ownedStoragePath(undefined, 'dating', U), null);
eq(ownedStoragePath(`dating/${U}/a.jpg`, '', U), null);

// Чегара: охирги 9 рақам тенг, лекин бошқа давлат рақами (+7 990 123 45 67) — бегона.
eq(ownedStoragePath('dating/79901234567/a.jpg', 'dating', U), null);
eq(ownedStoragePath(`dating/${U}/a.jpg`, 'dating', '79901234567'), null);
// Чегара: қисқа ID фақат айнан тенг бўлса.
eq(ownedStoragePath('dating/55022/a.jpg', 'dating', '55021'), null);
// Чегара: `+` билан ёзилган эски папка ва ўзбек бўлмаган рақамнинг ўз папкаси.
eq(ownedStoragePath(`tv_clips/+${U}/p.jpg`, 'tv_clips', U), `tv_clips/+${U}/p.jpg`);
eq(ownedStoragePath('tv_clips/79901234567/a.mp4', 'tv_clips', '+79901234567'), 'tv_clips/79901234567/a.mp4');
eq(ownedStoragePath('tv_clips/+901234567/a.mp4', 'tv_clips', U), null); // 9 рақамга `+` — шакл эмас
// Чегара: бўш файл номи.
eq(ownedStoragePath(`dating/${U}/`, 'dating', U), null);

console.log(`owned_storage_path: ${n}/${n} OK`);
