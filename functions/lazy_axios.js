'use strict';

/**
 * axios'нинг кечиктирилган (lazy) кўриниши — эга 2026-12-15 (3-тўлқин A2, совуқ старт).
 *
 * `require('axios')` (form-data, proxy-agent, follow-redirects билан) ҳар функциянинг совуқ стартида ~50 мс
 * эди, лекин ташқи HTTP фақат бир неча функцияда (Telegram, Google Maps/Directions, ижтимоий тармоқлар).
 * Бу объект axios'ни БИРИНЧИ `get/post/put` чақирувида юклайди.
 *
 * Метод ҳар чақирувда `require('axios')[method]` дан олинади — тестлар `require('axios').post = stub`
 * қилса, алмаштириш ишлайди (seller_tg_channel_cf.test.js). Фақат шу 3 метод ишлатилади (index.js,
 * local_taxi, restaurant_orders, business_orders, district_static_maps, seller_tg_channel, tv_social_publish).
 */

const real = () => require('axios');

module.exports = Object.freeze({
  get: (...args) => real().get(...args),
  post: (...args) => real().post(...args),
  put: (...args) => real().put(...args),
});
