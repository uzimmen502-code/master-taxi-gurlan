// Маҳсулот видеоси ≤10 с (эга 2026-12-07, Б варианти) — уч тилдаги матнлар (uz_Cyrl / uz_Latn / ru).
// Ишлатиш: node tools/merge_product_video_l10n.js
// merge_ev_trip_l10n.js нақши: сортламайди, янги калитлар охирига; қатор охири (LF/CRLF) файлнинг ўзидагидек
// сақланади; қайта ёзиш айнан бир хил натижа бермаса (формат тахмини нотўғри) — файлга тегмайди.
const fs = require('fs');
const path = require('path');

const keys = {
  uz_Cyrl: {
    tv_publish_will_trim_seconds: 'Видео {seconds} сониядан узун — юкланаётганда {seconds} сонияга қисқартирилади',
    product_video_publish_title: 'Маҳсулот видеоси (10 сониягача)',
    product_video_limit_hint: 'Маҳсулотни айлантириб кўрсатинг — 10 сониягача',
    product_video_badge_a11y: 'Маҳсулот видеоси',
    product_video_badge_a11y_seconds: 'Маҳсулот видеоси, {seconds} сония',
    product_video_processing_msg: 'Видео тайёрланмоқда — бироздан кейин қайта очинг',
    product_video_play_failed: 'Видеони очиб бўлмади. Қайта уриниб кўринг.',
    product_video_close: 'Ёпиш',
    product_video_mute: 'Овозни ўчириш',
    product_video_unmute: 'Овозни ёқиш',
    product_video_unavailable: 'Видео ҳозир мавжуд эмас',
    product_video_delete_confirm: 'Видео ўчирилсинми? Уни қайта тиклаб бўлмайди.',
    product_video_delete: 'Видеони ўчириш',
    product_video_action_failed: 'Амал бажарилмади. Қайта уриниб кўринг.',
    product_video_save_first: 'Видео қўшиш учун аввал маҳсулотни сақланг',
    product_video_view: 'Видеони кўриш',
    product_video_replace: 'Бошқа видео билан алмаштириш',
    product_video_replace_hint: 'Янги видео тайёр бўлгач, эски маҳсулот видеоси ўчирилади',
    product_video_add: '＋ Видео',
    product_video_add_limit: '10 сониягача',
    product_video_save_first_short: 'аввал сақланг',
    product_video_tile_title: 'Видео',
    product_video_st_processing: 'Тайёрланмоқда',
    product_video_st_pending: 'Текширувда',
    product_video_st_error: 'Хато',
    product_video_form_hint:
      'Ихтиёрий: маҳсулотни 10 сониягача видеода кўрсатинг. Узуни 10 сонияга қисқартирилади. Видео фақат иловада қўшилади.',
    product_video_add_short: 'Видео 10 с',
    product_video_details: 'Батафсил',
    product_video_dish_hint:
      'Ихтиёрий. Видео 10 сониягача. Мижозга таом ёнида кўринади ва АВАГрам лентасига жойланади (модерациядан кейин). Таом ўчирилса, видеоси ҳам ўчади.',
  },

  uz_Latn: {
    tv_publish_will_trim_seconds: 'Video {seconds} soniyadan uzun — yuklanayotganda {seconds} soniyaga qisqartiriladi',
    product_video_publish_title: 'Mahsulot videosi (10 soniyagaça)',
    product_video_limit_hint: 'Mahsulotni aylantirib körsating — 10 soniyagaça',
    product_video_badge_a11y: 'Mahsulot videosi',
    product_video_badge_a11y_seconds: 'Mahsulot videosi, {seconds} soniya',
    product_video_processing_msg: 'Video tayyorlanmoqda — birozdan keyin qayta oçing',
    product_video_play_failed: 'Videoni oçib bölmadi. Qayta urinib köring.',
    product_video_close: 'Yopiş',
    product_video_mute: 'Ovozni öçiriş',
    product_video_unmute: 'Ovozni yoqiş',
    product_video_unavailable: 'Video hozir mavjud emas',
    product_video_delete_confirm: 'Video öçirilsinmi? Uni qayta tiklab bölmaydi.',
    product_video_delete: 'Videoni öçiriş',
    product_video_action_failed: 'Amal bajarilmadi. Qayta urinib köring.',
    product_video_save_first: 'Video qöşiş uçun avval mahsulotni saqlang',
    product_video_view: 'Videoni köriş',
    product_video_replace: 'Boşqa video bilan almaştiriş',
    product_video_replace_hint: 'Yangi video tayyor bölgaç, eski mahsulot videosi öçiriladi',
    product_video_add: '＋ Video',
    product_video_add_limit: '10 soniyagaça',
    product_video_save_first_short: 'avval saqlang',
    product_video_tile_title: 'Video',
    product_video_st_processing: 'Tayyorlanmoqda',
    product_video_st_pending: 'Tekşiruvda',
    product_video_st_error: 'Xato',
    product_video_form_hint:
      'Ixtiyoriy: mahsulotni 10 soniyagaça videoda körsating. Uzuni 10 soniyaga qisqartiriladi. Video faqat ilovada qöşiladi.',
    product_video_add_short: 'Video 10 s',
    product_video_details: 'Batafsil',
    product_video_dish_hint:
      'Ixtiyoriy. Video 10 soniyagaça. Mijozga taom yonida körinadi va AVAGram lentasiga joylanadi (moderatsiyadan keyin). Taom öçirilsa, videosi ham öçadi.',
  },

  ru: {
    tv_publish_will_trim_seconds: 'Видео длиннее {seconds} с — при загрузке будет обрезано до {seconds} с',
    product_video_publish_title: 'Видео товара (до 10 секунд)',
    product_video_limit_hint: 'Покажите товар со всех сторон — до 10 секунд',
    product_video_badge_a11y: 'Видео товара',
    product_video_badge_a11y_seconds: 'Видео товара, {seconds} с',
    product_video_processing_msg: 'Видео обрабатывается — откройте чуть позже',
    product_video_play_failed: 'Не удалось открыть видео. Попробуйте ещё раз.',
    product_video_close: 'Закрыть',
    product_video_mute: 'Выключить звук',
    product_video_unmute: 'Включить звук',
    product_video_unavailable: 'Видео сейчас недоступно',
    product_video_delete_confirm: 'Удалить видео? Восстановить его будет нельзя.',
    product_video_delete: 'Удалить видео',
    product_video_action_failed: 'Не удалось выполнить. Попробуйте ещё раз.',
    product_video_save_first: 'Чтобы добавить видео, сначала сохраните товар',
    product_video_view: 'Смотреть видео',
    product_video_replace: 'Заменить другим видео',
    product_video_replace_hint: 'Когда новое видео будет готово, старое видео товара удалится',
    product_video_add: '＋ Видео',
    product_video_add_limit: 'до 10 секунд',
    product_video_save_first_short: 'сначала сохраните',
    product_video_tile_title: 'Видео',
    product_video_st_processing: 'Обработка',
    product_video_st_pending: 'На проверке',
    product_video_st_error: 'Ошибка',
    product_video_form_hint:
      'Необязательно: покажите товар в видео до 10 секунд. Более длинное будет обрезано до 10 секунд. Видео добавляется только в приложении.',
    product_video_add_short: 'Видео 10 с',
    product_video_details: 'Подробнее',
    product_video_dish_hint:
      'Необязательно. Видео до 10 секунд. Показывается клиенту у блюда и публикуется в ленте AVAGram (после модерации). Если блюдо удалить, видео тоже удалится.',
  },
};

for (const [file, entries] of Object.entries(keys)) {
  const p = path.join(__dirname, '..', 'assets', 'lang', `${file}.json`);
  const raw = fs.readFileSync(p, 'utf8');
  if (raw.charCodeAt(0) === 0xfeff) {
    console.error(`${file}: BOM — файл ўзгартирилмади`);
    process.exitCode = 1;
    continue;
  }
  const eol = raw.includes('\r\n') ? '\r\n' : '\n';
  const serialize = (data) => JSON.stringify(data, null, 2).replace(/\n/g, eol) + eol;
  const data = JSON.parse(raw);
  if (serialize(data) !== raw) {
    console.error(`${file}: format mismatch — файл ўзгартирилмади`);
    process.exitCode = 1;
    continue;
  }
  let added = 0;
  let updated = 0;
  for (const [k, v] of Object.entries(entries)) {
    if (!(k in data)) {
      data[k] = v;
      added++;
    } else if (data[k] !== v) {
      data[k] = v;
      updated++;
    }
  }
  fs.writeFileSync(p, serialize(data));
  console.log(`${file}: added ${added}, updated ${updated} (${eol === '\r\n' ? 'CRLF' : 'LF'})`);
}
