'use strict';
/**
 * AVA AI воситалари — сервер карточка матнлари (эга 2026-12-15, С1–С10 / Қ1–Қ24).
 * Битта жадвал, 3 тил: uz_Cyrl (сукут) · uz_Latn (янги лотин: ö ğ ş ç — UzScript.foldLatin) · ru.
 * Ички атамалар (LEG, ZONE, settlement) мижозга кўрсатилмайди (45-банд).
 */

const LANGS = Object.freeze(['uz_Cyrl', 'uz_Latn', 'ru']);

// [uz_Cyrl, uz_Latn, ru]
const T = Object.freeze({
  // ── Хизмат номлари (status карточкаси сарлавҳаси) ──
  svc_local_taxi: ['Маҳаллий такси', 'Mahalliy taksi', 'Местное такси'],
  svc_marshrut: ['Маршрут такси', 'Marşrut taksi', 'Маршрутное такси'],
  svc_intercity: ['Шаҳарлараро такси', 'Şaharlararo taksi', 'Междугороднее такси'],
  svc_supermarket: ['AVA Супермаркет', 'AVA Supermarket', 'AVA Супермаркет'],
  svc_restaurant: ['Кафе-ресторан', 'Kafe-restoran', 'Кафе-ресторан'],
  svc_business: ['Дўкон буюртмаси', 'Dökon buyurtmasi', 'Заказ в магазине'],
  svc_bread: ['Нон ва бозор', 'Non va bozor', 'Хлеб и рынок'],
  svc_wholesale: ['Улгуржи', 'Ulgurji', 'Оптовый рынок'],
  svc_logistics: ['AVA Logistics', 'AVA Logistics', 'AVA Logistics'],
  svc_demand: ['Сўровингиз', 'Sörovingiz', 'Ваш запрос'],
  svc_restaurant_booking: ['Стол бронь', 'Stol bron', 'Бронь столика'],
  svc_carpet: ['Гилам ювиш', 'Gilam yuviş', 'Стирка ковров'],
  svc_milk: ['Сут топшириш', 'Sut topşiriş', 'Сдача молока'],
  svc_insurance: ['Автомобил суғуртаси', 'Avtomobil suğurtasi', 'Автострахование'],

  // ── Ҳолатлар ──
  st_searching: ['Ҳайдовчи қидирилмоқда', 'Haydovçi qidirilmoqda', 'Ищем водителя'],
  st_driver_on_way: ['Ҳайдовчи топилди', 'Haydovçi topildi', 'Водитель найден'],
  st_wait_driver_confirm: ['Ҳайдовчи тасдиғи кутилмоқда', 'Haydovçi tasdiği kutilmoqda', 'Ждём подтверждения водителя'],
  st_confirmed: ['Тасдиқланган', 'Tasdiqlangan', 'Подтверждено'],
  st_wait_accept: ['Қабул қилиниши кутилмоқда', 'Qabul qilinişi kutilmoqda', 'Ждём принятия'],
  st_preparing: ['Тайёрланмоқда', 'Tayyorlanmoqda', 'Готовится'],
  st_ready: ['Тайёр, курьер кутилмоқда', 'Tayyor, kuryer kutilmoqda', 'Готов, ждём курьера'],
  st_on_way: ['Йўлда', 'Yölda', 'В пути'],
  st_arrived: ['Етиб келди', 'Yetib keldi', 'Прибыл'],
  st_wait_seller: ['Сотувчи тасдиғи кутилмоқда', 'Sotuvçi tasdiği kutilmoqda', 'Ждём подтверждения продавца'],
  st_payment_dispute: ['Тўлов бўйича баҳс', 'Tölov böyiça bahs', 'Спор по оплате'],
  st_refused: ['Рад этилди — қайтарилмоқда', 'Rad etildi — qaytarilmoqda', 'Отказ — возврат'],
  st_returning: ['Қайтарилмоқда', 'Qaytarilmoqda', 'Возвращается'],
  st_wait_payment: ['Тўлов кутилмоқда', 'Tölov kutilmoqda', 'Ожидает оплаты'],
  st_ready_to_ship: ['Жўнатишга тайёр', 'Jönatişga tayyor', 'Готово к отправке'],
  st_disputed: ['Баҳс очилган', 'Bahs oçilgan', 'Открыт спор'],
  st_problem: ['Муаммо бор — қўллаб-қувватлаш кўрмоқда', "Muammo bor — qöllab-quvvatlaş körmoqda", 'Проблема — поддержка разбирается'],
  st_wait_offers: ['Таклифлар кутилмоқда', 'Takliflar kutilmoqda', 'Ждём предложений'],
  st_accepted: ['Қабул қилинди', 'Qabul qilindi', 'Принято'],
  st_in_progress: ['Бажарилмоқда', 'Bajarilmoqda', 'Выполняется'],
  st_requested: ['Ариза юборилди', 'Ariza yuborildi', 'Заявка отправлена'],
  st_paid: ['Тўланган', 'Tölangan', 'Оплачено'],
  st_processing: ['Жараёнда', 'Jarayonda', 'В процессе'],

  // ── Карточка сарлавҳалари ──
  orders_title: ['Фаол буюртмаларингиз', 'Faol buyurtmalaringiz', 'Ваши активные заказы'],
  orders_none: ['Ҳозир фаол буюртма йўқ', "Hozir faol buyurtma yöq", 'Сейчас нет активных заказов'],
  sm_title: ['Супермаркетда: «{q}»', 'Supermarketda: «{q}»', 'В супермаркете: «{q}»'],
  sm_partial: ['Аниқ мос топилмади — яқинлари', 'Aniq mos topilmadi — yaqinlari', 'Точных совпадений нет — похожие'],
  sm_weighed: ['Тортиладиган маҳсулот: якуний нарх тортилгандан кейин (ортиқчаси ҳамёнга қайтади)', 'Tortiladigan mahsulot: yakuniy narx tortilgandan keyin (ortiqçasi hamyonga qaytadi)', 'Весовой товар: итог после взвешивания (излишек вернётся в кошелёк)'],
  sm_stock_low: ['Шунча миқдор ҳозир йўқ', 'Şunça miqdor hozir yöq', 'Такого количества сейчас нет'],
  line_goods: ['Маҳсулот', 'Mahsulot', 'Товар'],
  line_delivery: ['Етказиш', 'Yetkaziş', 'Доставка'],
  line_hold: ['Тортиш учун ушлаб туриш', 'Tortiş uçun uşlab turiş', 'Резерв на взвешивание'],
  line_delivery_at_checkout: ['Етказиш нархи буюртмада ҳисобланади', 'Yetkaziş narxi buyurtmada hisoblanadi', 'Доставка рассчитается при оформлении'],
  per_unit: ['{p} сўм / {u}', "{p} söm / {u}", '{p} сум / {u}'],
  sum: ['{p} сўм', "{p} söm", '{p} сум'],
  sum_from: ['{p} сўмдан', "{p} sömdan", 'от {p} сум'],
  price_title: ['Нархлар: «{q}»', 'Narxlar: «{q}»', 'Цены: «{q}»'],
  price_src_sm: ['AVA Супермаркет', 'AVA Supermarket', 'AVA Супермаркет'],
  price_src_retail: ['Бозор', 'Bozor', 'Рынок'],
  price_src_wholesale: ['Улгуржи, {moq} {u}дан', 'Ulgurji, {moq} {u}dan', 'Опт, от {moq} {u}'],
  price_delivery_unknown: ['етказиш нархи номаълум', "yetkaziş narxi noma'lum", 'стоимость доставки неизвестна'],
  price_with_delivery: ['етказиш билан', 'yetkaziş bilan', 'с доставкой'],
  price_note: ['Нархлар тахминий; якуний нарх буюртмада сервер ҳисоблайди.', 'Narxlar taxminiy; yakuniy narx buyurtmada server hisoblaydi.', 'Цены ориентировочные; итог рассчитает сервер при заказе.'],
  holiday_title: ['Байрам саватчаси', 'Bayram savatçasi', 'Праздничная корзина'],
  holiday_guests: ['{n} меҳмон учун', '{n} mehmon uçun', 'на {n} гостей'],
  holiday_list_title: ['Байрам ва туғилган кун саватчалари', 'Bayram va tuğilgan kun savatçalari', 'Корзины к празднику и дню рождения'],
  holiday_changes: ['Мавжуд эмас ёки бюджет учун алмаштирилган: {n}', 'Mavjud emas yoki byudjet uçun almaştirilgan: {n}', 'Нет в наличии или заменено под бюджет: {n}'],
  holiday_budget_over: ['Бюджетдан ошади', 'Byudjetdan oşadi', 'Превышает бюджет'],
  rest_title: ['Кафе-ресторанлар: «{q}»', 'Kafe-restoranlar: «{q}»', 'Кафе и рестораны: «{q}»'],
  rest_need_location: ['Яқин ресторанларни кўриш учун бўлимни очинг', "Yaqin restoranlarni köriş uçun bölimni oçing", 'Откройте раздел, чтобы увидеть рестораны рядом'],
  rest_checkout_title: ['{r}: буюртма', '{r}: buyurtma', '{r}: заказ'],
  rest_closed: ['Ҳозир ёпиқ', 'Hozir yopiq', 'Сейчас закрыто'],
  rest_min_order: ['Энг кам буюртма: {p} сўм', 'Eng kam buyurtma: {p} söm', 'Минимальный заказ: {p} сум'],
  ic_title: ['{from} → {to}', '{from} → {to}', '{from} → {to}'],
  ic_seats: ['{n} бўш ўрин', "{n} böş örin", 'свободно мест: {n}'],
  ic_per_seat: ['ўрни {p} сўм', "örni {p} söm", '{p} сум за место'],
  ic_none: ['Бу йўналишда ҳозир рейс топилмади', "Bu yönalişda hozir reys topilmadi", 'На этом направлении рейсов сейчас нет'],
  ic_passengers: ['{n} киши', '{n} kişi', '{n} чел.'],
  ws_title: ['Улгуржи: «{q}»', 'Ulgurji: «{q}»', 'Опт: «{q}»'],
  ws_row_sub: ['{pack}{moq} {u}дан', '{pack}{moq} {u}dan', '{pack}от {moq} {u}'],
  ws_qty: ['{n} {u}', '{n} {u}', '{n} {u}'],
  nothing_found: ['Ҳеч нарса топилмади', 'Heç narsa topilmadi', 'Ничего не найдено'],

  // ── Амал карточкалари ──
  budget_max: ['Энг кўпи', 'Eng köpi', 'Не более'],
  demand_title: ['Сўров юбориш', 'Sörov yuboriş', 'Отправить запрос'],
  demand_need_address: ['Сўров учун профилда манзил (GPS) керак — сўров формасини очинг', "Sörov uçun profilda manzil (GPS) kerak — söröv formasini oçing", 'Для запроса нужен адрес (GPS) в профиле — откройте форму запроса'],
  waitlist_title: ['Келганда хабар бериш', 'Kelganda xabar beriş', 'Сообщить о поступлении'],
  waitlist_available: ['Маҳсулот ҳозир сотувда', 'Mahsulot hozir sotuvda', 'Товар сейчас в продаже'],
  realty_title: ['Уй эълонлари ҳақида хабар', "Uy e'lonlari haqida xabar", 'Уведомления о жилье'],
  realty_deal_sale: ['Сотиш', 'Sotiş', 'Продажа'],
  realty_deal_rent: ['Ижара', 'Ijara', 'Аренда'],
  realty_radius: ['{n} км радиус', '{n} km radius', 'радиус {n} км'],
  realty_need_location: ['Жойни танлаш учун кўчмас мулк бўлимини очинг', "Joyni tanlaş uçun köçmas mulk bölimini oçing", 'Откройте раздел недвижимости, чтобы выбрать место'],
  realty_limit: ['Фаол хабарномалар чегарасига етдингиз ({n})', 'Faol xabarnomalar çegarasiga yetdingiz ({n})', 'Достигнут лимит активных уведомлений ({n})'],
  list_title: ['Рўйхатни сақлаш: «{name}»', 'Röyxatni saqlaş: «{name}»', 'Сохранить список: «{name}»'],
  list_items: ['{n} та маҳсулот', '{n} ta mahsulot', 'товаров: {n}'],
  cancel_title: ['Буюртмани бекор қилиш', 'Buyurtmani bekor qiliş', 'Отменить заказ'],
  cancel_booking_title: ['Бронни бекор қилиш', 'Bronni bekor qiliş', 'Отменить бронь'],
  cancel_not_allowed: ['Бу ҳолатда бекор қилиб бўлмайди', "Bu holatda bekor qilib bölmaydi", 'В этом статусе отменить нельзя'],
  plan_title: ['Режа', 'Reja', 'План'],
});

function langOf(lang) {
  return LANGS.includes(lang) ? lang : 'uz_Cyrl';
}

/** Матн: калит → тил → {ўзгарувчилар}. Номаълум калит — калитнинг ўзи (тестда ушланади). */
function t(lang, key, vars) {
  const row = T[key];
  if (!row) return key;
  const s = row[LANGS.indexOf(langOf(lang))] || row[0];
  if (!vars) return s;
  return s.replace(/\{(\w+)\}/g, (_, k) => (vars[k] === undefined || vars[k] === null ? '' : String(vars[k])));
}

/** Пул: 1234567 → «1 234 567» (бутун сўм; float йўқ, 8-банд). */
function fmtSum(n) {
  if (!Number.isInteger(n)) return '';
  const neg = n < 0;
  const s = String(Math.abs(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ' ');
  return neg ? `-${s}` : s;
}

module.exports = { LANGS, T, langOf, t, fmtSum };
