/**
 * «AVA Супермаркет» 1-босқич — СЕРВЕР (эга 2026-11-20).
 *
 * МАВЖУД занжир устида (параллел тизим ЙЎҚ, 3/4-банд):
 *   - каталог: `platform_products` (ҳар ҳужжат = битта ТАКЛИФ: гуруҳ → нав → сифат/қадоқ/нарх);
 *   - буюртма: `orders` (`type: 'platform'`, `subtype: 'supermarket'`) — мавжуд админ доскаси, курьер
 *     навбати (`status: 'ready'`), `customerCancelOrder` / `adminSetOrderStatus` (рад — `balanceApplied`
 *     қайтими) ўзгармасдан ишлайди;
 *   - ҳамён: `users.bonusBalance` + `settlement_ledger` (prepare/commitBonusInTx) + `users/{id}/wallet_ledger`
 *     — `placeOrderPostPaid` даги айнан шу механизм (янги ҳамён логикаси ЙЎҚ);
 *   - етказиш ҳақи: `settings/app.platformDeliveryFeePercent` (ЯГОНА манба, админ `adminSetPlatformDeliveryFeePercent`
 *     орқали ўзгартиради) — бу ерда фақат ўқилади;
 *   - қидирув: `market_search_tokens.buildSearchTokens` (алифбо folding билан) + гуруҳ синонимлари.
 *
 * ПУЛ — фақат бутун сўм (8-банд). Миқдор (кг/л) — каср; ҳисоб «милли-бирлик» бутун сонида:
 *   qMilli = qty × 1000; қатор = round_half_up(price × qMilli / 1000).
 * Тортиладиган товар: ушлаб туриш (hold) = goods + Σ half_up(weighed_line × weighHoldBps / 10000) + fee(goods) (эски буюртма — ceil).
 * Тортилгандан кейин: target = goods' + fee(goods'); янги ечим = min(жорий ечим, target) — ҳеч қачон
 * ушлангандан ортиқ эмас; фарқ ҳамёнга қайтади. `balanceApplied` доим ҲОЗИР ечилган суммани кўрсатади —
 * мавжуд бекор қилиш (рад/мижоз бекори) айнан қолганини қайтаради.
 *
 * Callables: adminSetSupermarketTaxonomy · adminSetSupermarketSettings · getSupermarketAccess ·
 *   adminUpsertSupermarketOffer · placeSupermarketOrder · adminSettleSupermarketWeights · adminRemoveSupermarketLine.
 * Trigger: onSupermarketOrderCancelStock (рад/бекор → `stock` қайтади, бир марта).
 */
'use strict';

const { buildSearchTokens } = require('./market_search_tokens');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const { normalizeLang, langOfPhone } = require('./notif_i18n');
// Мавжуд рағбат тизими (feat/incentives-srv e0985429 — жонли нусха; бу ердан фақат тоза/tx ёрдамчилар ишлатилади).
const incentivesLib = require('./incentives');
const moduleGate = require('./module_gate');
const moderationModes = require('./moderation_modes');
// «AVA ҳамкори» (эга 2026-12-03): рўйхатдан ўтиш, оферта, воситачилик ҳақи ставкалари — соф қоидалар.
const smPartners = require('./sm_partners');
// «AVA устамаси» (эга 2026-12-07): харидор нархи = ҳамкор нархи + устама (сервер ҳисоблайди).
const smMarkup = require('./sm_markup');
// Топшириш коди (эга 2026-12-03) — соф ёрдамчилар.
const smDeliveryCode = require('./sm_delivery_code');
// Байрам саватчаси (эга 2026-11-26) — holiday.js бу модулни талаб қилади, шунинг учун кеч юкланади (айланма require йўқ).
let holidayMod = null;
const hol = () => holidayMod || (holidayMod = require('./holiday'));

const MODULE = 'supermarket';
const TAXONOMY_DOC = ['taxonomy', 'supermarket'];
const SETTINGS_DOC = ['settings', 'supermarket'];
const APP_SETTINGS_DOC = ['settings', 'app'];
const HISTORY_COLLECTION = 'taxonomy_history';
const HISTORY_PREFIX = 'supermarket_v'; // taxonomy/markets `v{n}` билан тўқнашмасин
const ADMIN_AUDIT = 'admin_audit';
const PRODUCTS = 'platform_products';
const ORDERS = 'orders';
const IDEM = 'wallet_idempotency';
const ADMIN_ROLES = Object.freeze(['admin', 'superadmin']);
const OPERATOR_ROLES = Object.freeze(['admin', 'superadmin', 'dispatcher']);
const PACK_UNITS = Object.freeze(['kg', 'l', 'piece']);
// Қадоқ тури (эга 2026-12-03: «қадоқни ҳаммаям тушунмайди» → қоп, пачка, шиша, қути, банка) — харидорга «сўм/қоп».
const PACK_KINDS = Object.freeze(['bag', 'pack', 'bottle', 'box', 'jar']);
// Ҳамён тарихи изоҳи: калит + 3 тил (note — эски клиентлар учун uz_Cyrl).
const REFUND_NOTES = Object.freeze({
  weigh: { key: 'sm_refund_weigh', messages: { uz_Cyrl: 'Супермаркет: тортилгандан кейинги қайтим', uz_Latn: 'Supermarket: tortilgandan keyingi qaytim', ru: 'Супермаркет: возврат после взвешивания' } },
  remove: { key: 'sm_refund_line_removed', messages: { uz_Cyrl: 'Супермаркет: маҳсулот олинди, қайтим', uz_Latn: 'Supermarket: mahsulot olindi, qaytim', ru: 'Супермаркет: товар удалён, возврат' } },
  shortage_substitute: { key: 'sm_refund_substitute', messages: { uz_Cyrl: 'Супермаркет: арзонроқ маҳсулотга алмаштирилди, қайтим', uz_Latn: 'Supermarket: arzonroq mahsulotga almaştirildi, qaytim', ru: 'Супермаркет: замена на более дешёвый товар, возврат' } },
  shortage_reduce: { key: 'sm_refund_reduced', messages: { uz_Cyrl: 'Супермаркет: миқдор камайтирилди, қайтим', uz_Latn: 'Supermarket: miqdor kamaytirildi, qaytim', ru: 'Супермаркет: количество уменьшено, возврат' } },
  shortage_remove: { key: 'sm_refund_line_removed', messages: { uz_Cyrl: 'Супермаркет: маҳсулот олинди, қайтим', uz_Latn: 'Supermarket: mahsulot olindi, qaytim', ru: 'Супермаркет: товар удалён, возврат' } },
});
// Қўшимча ечим (фақат мижоз розилиги билан — қимматроқ алмаштириш).
const DEBIT_NOTES = Object.freeze({
  shortage_substitute: { key: 'sm_debit_substitute', messages: { uz_Cyrl: 'Супермаркет: алмаштирилган маҳсулот фарқи', uz_Latn: 'Supermarket: almaştirilgan mahsulot farqi', ru: 'Супермаркет: доплата за замену товара' } },
});
const SHORTAGE_CHOICES = Object.freeze(['substitute', 'reduce', 'remove']);
const SHORTAGE_SUBS_MAX = 3;
const SHORTAGE_ANSWER_MS = 30 * 60000; // 30 дақиқа — кейин тизим қаторни олади, пул қайтади (smShortageExpireSweep, эга қарори 2026-12-03)
const LIST_ID_RE = /^[A-Za-z0-9_-]{1,40}$/;
const WEEK_MS = 7 * 86400000;
const REMIND_BATCH = 400;
// Ҳафталик сават эслатмаси (эга 2026-11-21, 3 тил). Ҳеч қачон буюртма яратмайди / пул ечмайди.
const REMIND_TEXT = Object.freeze({
  uz_Cyrl: { title: 'AVA Супермаркет', body: 'AVA Супермаркет: ҳафталик саватингиз тайёр. Маҳсулотлар ва жорий нархларни кўриб чиқинг.' },
  uz_Latn: { title: 'AVA Supermarket', body: 'AVA Supermarket: haftalik savatingiz tayyor. Mahsulotlar va joriy narxlarni körib çiqing.' },
  ru: { title: 'AVA Супермаркет', body: 'AVA Супермаркет: ваша недельная корзина готова. Проверьте товары и текущие цены.' },
});
// Эга 2026-12-03: умуман қолмаган — тўлов қайтади, «келганда хабар берайликми?» (буюртма тафсилотида танлов).
const SHORTAGE_NONE_TEXT = Object.freeze({
  uz_Cyrl: { title: 'Маҳсулот ҳозир қолмаган', body: '«{name}» ҳозир қолмаган. Пулингиз қайтарилади. Келганда хабар берайликми? Ҳозир тўлов қилмайсиз — келгач истасангиз буюртма берасиз.' },
  uz_Latn: { title: 'Mahsulot hozir qolmagan', body: "«{name}» hozir qolmagan. Pulingiz qaytariladi. Kelganda xabar beraylikmi? Hozir tölov qilmaysiz — kelgaç istasangiz buyurtma berasiz." },
  ru: { title: 'Товара сейчас нет', body: '«{name}» сейчас нет. Деньги вернутся. Сообщить, когда поступит? Сейчас платить не нужно — закажете, если захотите.' },
});
// Эга қарори 2026-12-03: охирги (етишмаган) маҳсулот олиб ташланса — буюртма бекор, тўлиқ қайтим; 30 дақиқада жавоб
// келмаса — тизим маҳсулотни олиб ташлайди, пул қайтади («Автомат олиб ташлаш»).
const SHORTAGE_TIMEOUT_TEXT = Object.freeze({
  uz_Cyrl: { title: 'Маҳсулот буюртмадан олинди', body: '30 дақиқада жавоб келмади: «{name}» буюртмадан олинди. {refund} сўм ҳамёнингизга қайтарилди. Қолган маҳсулотлар етказилади.' },
  uz_Latn: { title: 'Mahsulot buyurtmadan olindi', body: '30 daqiqada javob kelmadi: «{name}» buyurtmadan olindi. {refund} söm hamyoningizga qaytarildi. Qolgan mahsulotlar yetkaziladi.' },
  ru: { title: 'Товар удалён из заказа', body: 'Ответа не было 30 минут: «{name}» удалён из заказа. {refund} сум возвращено в кошелёк. Остальные товары доставим.' },
});
const SHORTAGE_CANCEL_TEXT = Object.freeze({
  uz_Cyrl: { title: 'Буюртма бекор қилинди', body: 'Маҳсулот етишмагани сабабли буюртма бекор қилинди. {refund} сўм ҳамёнингизга қайтарилди.' },
  uz_Latn: { title: 'Buyurtma bekor qilindi', body: 'Mahsulot yetişmagani sababli buyurtma bekor qilindi. {refund} söm hamyoningizga qaytarildi.' },
  ru: { title: 'Заказ отменён', body: 'Заказ отменён из-за нехватки товара. {refund} сум возвращено в кошелёк.' },
});
const SHORTAGE_TEXT = Object.freeze({
  uz_Cyrl: { title: 'Буюртмада битта маҳсулот етишмаяпти', body: '«{name}» етарли эмас. 30 дақиқа ичида алмаштириш, миқдорни камайтириш ёки олиб ташлашни танланг. Жавоб бўлмаса, маҳсулот олиб ташланади ва пули қайтади.' },
  uz_Latn: { title: 'Buyurtmada bitta mahsulot yetişmayapti', body: '«{name}» yetarli emas. 30 daqiqa içida almaştiriş, miqdorni kamaytiriş yoki olib taşlaşni tanlang. Javob bölmasa, mahsulot olib taşlanadi va puli qaytadi.' },
  ru: { title: 'В заказе не хватает товара', body: '«{name}» недостаточно. В течение 30 минут выберите замену, уменьшение или удаление. Без ответа товар удалим и вернём деньги.' },
});

const LANGS = Object.freeze(['uz_Cyrl', 'uz_Latn', 'ru']);
// Ўлчов бирликлари — ЯГОНА МАНБА `supermarket_units.json` (7-банд; мижоз паритет тести ҳам шуни ўқийди).
// Эга 2026-11-28: ҳақиқий маҳсулотлар учун дона, кг, литр ва бошқа бирликлар (g, ml, box, m — PROPOSED рўйхат).
const UNIT_DEFS = Object.freeze(require('./supermarket_units.json').units.map((u) => Object.freeze({
  id: u.id, labels: Object.freeze({ ...u.labels }), aliases: Object.freeze([...(u.aliases || [])]),
})));
const UNITS = Object.freeze(UNIT_DEFS.map((u) => u.id));
const STAGES = Object.freeze(['off', 'internal', 'pilot', 'public']);
const SM_STATUSES = Object.freeze(['active', 'out_of_stock', 'hidden']);
const DAYS = Object.freeze(['today', 'tomorrow']);
// 3-босқич (эга 2026-11-21); 'holiday' — туғилган кун/байрам саватчаси (эга 2026-11-26);
// 'ai' — AVA AI карточкасидан (sm.checkout prefill) очилган checkout (эга 2026-12-15, фақат аналитика; нарх/тўлов ўзгармайди).
const ORDER_ORIGINS = Object.freeze(['catalog', 'quick', 'weekly', 'reorder', 'holiday', 'ai']);
/** Тўлов усули: эга 2026-12-22 — «Олиб келганда тўлаш» ОЛИБ ТАШЛАНДИ (12-08 қарори бекор): янги буюртма фақат
 * ҳамёндан. 'on_delivery' — эски APK юборади: ON_DELIVERY_REMOVED (тушунарли рад). Аввал жойланган `payOnDelivery`
 * буюртмалар (тортиш, курьер нақд/карта, етказилмади) аввалгидек ишлайди — у мантиқ ўчирилмаган. */
const SM_PAYMENT_METHODS = Object.freeze(['wallet']);
const SM_REMOVED_PAYMENT_METHODS = Object.freeze(['on_delivery']);
const TARIFF_VERSION = 'sm-v1'; // формула: каталог нархи × миқдор + settings/app % + тортиш ушлаб туриши
const TZ_OFFSET_MS = 5 * 3600000; // Asia/Tashkent
const DAY_MS = 86400000;

// Буюртма қатори учун эски кўриниш бирлиги (`items[].unit` — эски админ/курьер экранлари матн кутади).
// Манба — supermarket_units.json (мижоз `sm_unit_<id>` билан бир хил; pack: илгари бу ерда «пачка» эди, мижоз «қадоқ»).
const UNIT_LABELS = Object.freeze(Object.fromEntries(UNIT_DEFS.map((u) => [u.id, u.labels])));

const UNIT_ALIAS_INDEX = (() => {
  const m = new Map();
  for (const u of UNIT_DEFS) for (const a of [u.id, ...u.aliases]) m.set(String(a).trim().toLowerCase(), u.id);
  return m;
})();

/**
 * Тоза: импорт/шакл матни → бирлик id ('кг', 'Литр', 'шт', 'kg' → 'kg'). Бўш → ''. Номаълум → null (UNIT_INVALID).
 */
function unitFromInput(raw) {
  const s = String(raw == null ? '' : raw).trim().toLowerCase();
  if (!s) return '';
  return UNIT_ALIAS_INDEX.get(s) || UNIT_ALIAS_INDEX.get(s.replace(/\.$/, '')) || null;
}

const LIMITS = Object.freeze({
  name: 60, synonym: 40, synonyms: 20, packLabel: 40, maxBytes: 200 * 1024, maxErrors: 50,
  items: 60, qtyMilliMax: 1000 * 1000, priceMax: 999999999, stockMax: 1000000,
  testers: 200, districts: 50, slots: 12, addressPart: 120, landmark: 200, reason: 300,
  offerName: 120, description: 1000, imageUrl: 500, images: 10, supplier: 120,
});

const ID_RE = /^[a-z][a-z0-9_]{1,39}$/;
const DISTRICT_RE = /^[a-z0-9_-]{2,40}$/;
const SLOT_ID_RE = /^[a-z0-9_]{1,20}$/;
const PRODUCT_ID_RE = /^[A-Za-z0-9_-]{6,64}$/;
const CLIENT_REQ_RE = /^[A-Za-z0-9_-]{8,64}$/;
const TESTER_RE = /^998\d{9}$/;

// ── Хабарлар: diagnostic code → [uz_Cyrl, uz_Latn, ru] (25-банд) ──
const MSG = Object.freeze({
  UNAUTHENTICATED: ['Илтимос, тизимга киринг.', 'Iltimos, tizimga kiring.', 'Пожалуйста, войдите в систему.'],
  PERMISSION_DENIED: ['Бу амал учун рухсат йўқ.', 'Bu amal uçun ruxsat yöq.', 'Нет доступа к этому действию.'],
  INVALID_REQUEST: ['Маълумот нотўғри. Қайта уриниб кўринг.', "Ma'lumot notöğri. Qayta urinib köring.", 'Неверные данные. Попробуйте ещё раз.'],
  STAGE_OFF: ['Супермаркет ҳозир ёпиқ.', 'Supermarket hozir yopiq.', 'Супермаркет сейчас закрыт.'],
  // Эга 2026-11-28: кўриниш ФАҚАТ «Ҳудудлар ва хизматлар» модул созламаси (supermarket) бўйича.
  GROUP_IN_USE: ['Бу гуруҳда фаол маҳсулотлар бор — аввал уларни бошқа гуруҳга ўтказинг ёки ўчиринг.', 'Bu guruhda faol mahsulotlar bor — avval ularni boşqa guruhga ötkazing yoki öçiring.', 'В этой группе есть активные товары — сначала перенесите или отключите их.'],
  MODULE_CLOSED: ['Супермаркет бу ҳудудда ҳозирча ишламайди.', 'Supermarket bu hududda hozirça işlamaydi.', 'Супермаркет пока не работает в этом районе.'],
  NOT_TESTER: ['Супермаркет ҳозир синов режимида.', 'Supermarket hozir sinov rejimida.', 'Супермаркет сейчас в тестовом режиме.'],
  DISTRICT_NOT_SERVED: ['Бу ҳудудга ҳозирча етказиб бермаймиз.', 'Bu hududga hozirça yetkazib bermaymiz.', 'В этот район пока не доставляем.'],
  DISTRICT_REQUIRED: ['Етказиш ҳудудини танланг.', 'Yetkaziş hududini tanlang.', 'Выберите район доставки.'],
  SLOT_UNAVAILABLE: ['Бу вақт оралиғи банд ёки ўтиб кетди. Бошқасини танланг.', "Bu vaqt oralığı band yoki ötib ketdi. Boşqasini tanlang.", 'Этот интервал недоступен. Выберите другой.'],
  PRODUCT_NOT_FOUND: ['Маҳсулот топилмади.', 'Mahsulot topilmadi.', 'Товар не найден.'],
  SAMPLE_NOT_FOR_SALE: ['Бу маҳсулот намуна — сотилмайди.', 'Bu mahsulot namuna — sotilmaydi.', 'Это образец — не продаётся.'],
  OFFER_NOT_OWNED: ['Бу таклиф сизники эмас.', 'Bu taklif sizniki emas.', 'Это предложение не ваше.'],
  // Эга 2026-12-03: сотиш учун «AVA ҳамкори» рўйхати + жорий оферта (код ўша — эски клиентлар учун).
  PARTNER_NOT_APPROVED: ['Маҳсулот сотиш учун «AVA ҳамкори» бўлиб рўйхатдан ўтинг ва офертани қабул қилинг.', "Mahsulot sotiş uçun «AVA hamkori» bölib röyxatdan öting va ofertani qabul qiling.", 'Чтобы продавать, зарегистрируйтесь как «Партнёр AVA» и примите оферту.'],
  PARTNER_SUSPENDED: ['Ҳамкорлигингиз AVA томонидан вақтинча тўхтатилган. Админ билан боғланинг.', "Hamkorligingiz AVA tomonidan vaqtinça töxtatilgan. Admin bilan boğlaning.", 'Ваше партнёрство временно приостановлено AVA. Свяжитесь с администратором.'],
  REGISTRATION_INVALID: ['Рўйхатдан ўтиш маълумоти тўлиқ эмас ёки нотўғри.', "Röyxatdan ötiş ma'lumoti töliq emas yoki notöğri.", 'Данные регистрации неполные или неверные.'],
  DIRECTION_NOT_SELECTED: ['Бу маҳсулот йўналишини танламагансиз. Кабинетда йўналишни қўшинг.', "Bu mahsulot yönalişini tanlamagansiz. Kabinetda yönalişni qöşing.", 'Вы не выбрали это направление товаров. Добавьте его в кабинете.'],
  PARTNER_NOT_FOUND: ['Ҳамкор топилмади.', 'Hamkor topilmadi.', 'Партнёр не найден.'],
  ALREADY_AVAILABLE: ['Бу маҳсулот ҳозир сотувда — буюртма беришингиз мумкин.', "Bu mahsulot hozir sotuvda — buyurtma berişingiz mumkin.", 'Этот товар сейчас в продаже — можно заказать.'],
  OFFER_REGION_MISMATCH: ['Бу маҳсулот сизнинг вилоятингизга етказилмайди.', "Bu mahsulot sizning viloyatingizga yetkazilmaydi.", 'Этот товар не доставляется в вашу область.'],
  WEIGHTS_REQUIRED: ['Тортиладиган маҳсулотларнинг ҳақиқий вазнини киритинг.', "Tortiladigan mahsulotlarning haqiqiy vaznini kiriting.", 'Введите фактический вес весовых товаров.'],
  RATES_INVALID: ['Ставкалар нотўғри.', "Stavkalar notöğri.", 'Неверные ставки.'],
  PRODUCT_UNAVAILABLE: ['Маҳсулот ҳозир сотувда йўқ.', "Mahsulot hozir sotuvda yöq.", 'Товар сейчас недоступен.'],
  OUT_OF_STOCK: ['Маҳсулот етарли эмас.', 'Mahsulot yetarli emas.', 'Недостаточно товара.'],
  QTY_STEP_INVALID: ['Миқдор нотўғри.', "Miqdor notöğri.", 'Неверное количество.'],
  PRICE_MISSING: ['Маҳсулот нархи белгиланмаган.', 'Mahsulot narxi belgilanmagan.', 'У товара нет цены.'],
  DUPLICATE_ITEM: ['Маҳсулот саватда икки марта.', 'Mahsulot savatda ikki marta.', 'Товар в корзине дважды.'],
  INSUFFICIENT_BALANCE: ['Ҳамёнда маблағ етарли эмас. Ҳамённи тўлдиринг.', "Hamyonda mablağ yetarli emas. Hamyonni töldiring.", 'Недостаточно средств в кошельке. Пополните кошелёк.'],
  USER_NOT_FOUND: ['Ҳисоб топилмади.', 'Hisob topilmadi.', 'Аккаунт не найден.'],
  ORDER_NOT_FOUND: ['Буюртма топилмади.', 'Buyurtma topilmadi.', 'Заказ не найден.'],
  ORDER_NOT_SUPERMARKET: ['Бу супермаркет буюртмаси эмас.', 'Bu supermarket buyurtmasi emas.', 'Это не заказ супермаркета.'],
  ORDER_STATE_LOCKED: ['Буюртма ҳолати ўзгарган — бу амални бажариб бўлмайди.', "Buyurtma holati özgargan — bu amalni bajarib bölmaydi.", 'Статус заказа изменился — действие недоступно.'],
  LINE_NOT_FOUND: ['Буюртмада бу маҳсулот йўқ.', "Buyurtmada bu mahsulot yöq.", 'В заказе нет этого товара.'],
  LINE_NOT_WEIGHED: ['Бу маҳсулот тортилмайди.', 'Bu mahsulot tortilmaydi.', 'Этот товар не взвешивается.'],
  LINE_ALREADY_SETTLED: ['Бу маҳсулот аллақачон тортилган.', 'Bu mahsulot allaqaçon tortilgan.', 'Этот товар уже взвешен.'],
  LINE_ALREADY_REMOVED: ['Бу маҳсулот буюртмадан олинган.', 'Bu mahsulot buyurtmadan olingan.', 'Этот товар уже удалён из заказа.'],
  ACTUAL_QTY_INVALID: ['Тортилган миқдор нотўғри.', "Tortilgan miqdor notöğri.", 'Неверный фактический вес.'],
  ACTUAL_QTY_OVER_LIMIT: ['Тортилган миқдор рухсат этилган чегарадан ортиқ.', 'Tortilgan miqdor ruxsat etilgan çegaradan ortiq.', 'Фактический вес превышает допустимый предел.'],
  LAST_LINE: ['Охирги маҳсулотни олиб бўлмайди — буюртмани бекор қилинг.', "Oxirgi mahsulotni olib bölmaydi — buyurtmani bekor qiling.", 'Нельзя удалить последний товар — отмените заказ.'],
  REASON_REQUIRED: ['Сабабни ёзинг.', 'Sababni yozing.', 'Укажите причину.'],
  TAXONOMY_INVALID: ['Бўлимлар рўйхати нотўғри.', "Bölimlar röyxati notöğri.", 'Неверный список категорий.'],
  TAXONOMY_MISSING: ['Бўлимлар рўйхати ҳали яратилмаган.', "Bölimlar röyxati hali yaratilmagan.", 'Список категорий ещё не создан.'],
  TAXONOMY_VERSION_CONFLICT: ['Бўлимлар бошқа админ томонидан ўзгартирилган. Саҳифани янгиланг.', "Bölimlar boşqa admin tomonidan özgartirilgan. Sahifani yangilang.", 'Категории изменены другим админом. Обновите страницу.'],
  EXPECTED_VERSION_INVALID: ['Версия нотўғри.', "Versiya notöğri.", 'Неверная версия.'],
  SETTINGS_INVALID: ['Созламалар нотўғри.', "Sozlamalar notöğri.", 'Неверные настройки.'],
  SETTINGS_VERSION_CONFLICT: ['Созламалар бошқа админ томонидан ўзгартирилган. Саҳифани янгиланг.', "Sozlamalar boşqa admin tomonidan özgartirilgan. Sahifani yangilang.", 'Настройки изменены другим админом. Обновите страницу.'],
  OFFER_INVALID: ['Таклиф маълумоти нотўғри.', "Taklif ma'lumoti notöğri.", 'Неверные данные предложения.'],
  GROUP_UNKNOWN: ['Бундай гуруҳ йўқ.', "Bunday guruh yöq.", 'Такой группы нет.'],
  TARIFF_NOT_CONFIGURED: ['Етказиш нархи ҳали созланмаган. Кейинроқ уриниб кўринг.', 'Yetkaziş narxi hali sozlanmagan. Keyinroq urinib köring.', 'Стоимость доставки ещё не настроена. Попробуйте позже.'],
  INTERNAL: ['Амални бажариб бўлмади. Қайта уриниб кўринг.', "Amalni bajarib bölmadi. Qayta urinib köring.", 'Не удалось выполнить. Попробуйте ещё раз.'],
  // 2-босқич: етишмовчилик (эга 2026-11-21)
  INSUFFICIENT_FUNDS: ['Алмаштириш учун ҳамёнда маблағ етарли эмас. Ҳамённи тўлдиринг ёки бошқа вариантни танланг.', "Almaştiriş uçun hamyonda mablağ yetarli emas. Hamyonni töldiring yoki boşqa variantni tanlang.", 'Для замены недостаточно средств в кошельке. Пополните кошелёк или выберите другой вариант.'],
  LINE_SHORTAGE_PENDING: ['Бу маҳсулот бўйича мижоз жавоби кутилмоқда.', "Bu mahsulot böyiça mijoz javobi kutilmoqda.", 'По этому товару ожидается ответ клиента.'],
  LINE_NO_SHORTAGE: ['Бу маҳсулот бўйича савол йўқ.', "Bu mahsulot böyiça savol yöq.", 'По этому товару нет вопроса.'],
  LINE_SHORTAGE_RESOLVED: ['Бу маҳсулот бўйича жавоб аллақачон берилган.', "Bu mahsulot böyiça javob allaqaçon berilgan.", 'Ответ по этому товару уже дан.'],
  SUBSTITUTE_INVALID: ['Алмаштириладиган маҳсулот нотўғри ёки сотувда йўқ.', "Almaştiriladigan mahsulot notöğri yoki sotuvda yöq.", 'Товар для замены неверный или недоступен.'],
  AVAILABLE_QTY_INVALID: ['Мавжуд миқдор нотўғри.', "Mavjud miqdor notöğri.", 'Неверное доступное количество.'],
  // «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29, sm_farmer_direct.js)
  DEPARTMENTS_INVALID: ['Йўналишлар маълумоти нотўғри.', "Yönalişlar ma'lumoti notöğri.", 'Неверные данные направлений.'],
  DEPARTMENTS_VERSION_CONFLICT: ['Йўналишлар бошқа админ томонидан ўзгартирилган. Саҳифани янгиланг.', "Yönalişlar boşqa admin tomonidan özgartirilgan. Sahifani yangilang.", 'Направления изменены другим админом. Обновите страницу.'],
  ATTR_REQUIRED: ['Маҳсулот ҳақидаги мажбурий маълумотларни тўлдиринг.', "Mahsulot haqidagi majburiy ma'lumotlarni töldiring.", 'Заполните обязательные характеристики товара.'],
  ATTRS_INVALID: ['Маҳсулот хусусиятлари нотўғри.', "Mahsulot xususiyatlari notöğri.", 'Неверные характеристики товара.'],
  PHOTO_REQUIRED: ['Маҳсулотнинг камида 1 та расмини юкланг.', "Mahsulotning kamida 1 ta rasmini yuklang.", 'Загрузите хотя бы 1 фото товара.'],
  // FARMER_CONTRACT_REQUIRED / FARMER_CONTRACT_INACTIVE — эга 2026-12-07 дан сервер ташламайди (гуруч — оддий маҳсулот);
  // матн эски клиент ва тарихий натижалар учун қолди.
  FARMER_CONTRACT_REQUIRED: ['Бу гуруҳга фақат AVA билан шартнома тузган деҳқон маҳсулот жойлай олади.', "Bu guruhga faqat AVA bilan şartnoma tuzgan dehqon mahsulot joylay oladi.", 'В эту группу могут выставлять товар только фермеры с договором AVA.'],
  FARMER_DIRECT_CLOSED: ['Деҳқонлардан буюртма ҳозирча очилмаган.', "Dehqonlardan buyurtma hozirça oçilmagan.", 'Заказы у фермеров пока недоступны.'],
  FARMER_CONTRACT_INACTIVE: ['Бу деҳқоннинг AVA билан шартномаси ҳозир кучда эмас.', "Bu dehqonning AVA bilan şartnomasi hozir kuçda emas.", 'Договор этого фермера с AVA сейчас не действует.'],
  REGION_NOT_SERVED: ['Бу деҳқон фақат ўз вилояти ичида етказиб беради.', "Bu dehqon faqat öz viloyati içida yetkazib beradi.", 'Этот фермер доставляет только в пределах своей области.'],
  PRICE_CHANGED: ['Нарх ўзгарди. Янги нархни кўриб, қайта тасдиқланг.', "Narx özgardi. Yangi narxni körib, qayta tasdiqlang.", 'Цена изменилась. Проверьте новую цену и подтвердите снова.'],
  MIN_QTY: ['Энг кам буюртма миқдоридан кам.', "Eng kam buyurtma miqdoridan kam.", 'Меньше минимального количества заказа.'],
  CONTRACT_INVALID: ['Шартнома маълумоти нотўғри.', "Şartnoma ma'lumoti notöğri.", 'Неверные данные договора.'],
  PROFILE_INCOMPLETE: ['Профилингизда маълумот етишмайди (ном, манзил, туман ёки харитадаги жой). Ҳамкор маълумотларини тўлдиринг.', "Profilingizda ma'lumot yetişmaydi (nom, manzil, tuman yoki xaritadagi joy). Hamkor ma'lumotlarini töldiring.", 'В профиле не хватает данных (название, адрес, район или точка на карте). Заполните данные партнёра.'],
  OFFER_VERSION_CHANGED: ['Оферта матни янгиланган. Янги матнни ўқиб, қайта тасдиқланг.', "Oferta matni yangilangan. Yangi matnni öqib, qayta tasdiqlang.", 'Текст оферты обновлён. Прочитайте новый текст и подтвердите снова.'],
  CONTRACT_SUSPENDED: ['Шартномангиз AVA томонидан тўхтатилган. Админ билан боғланинг.', "Şartnomangiz AVA tomonidan töxtatilgan. Admin bilan boğlaning.", 'Ваш договор приостановлен AVA. Свяжитесь с администратором.'],
  SELLER_NOT_FOUND: ['Сотувчи топилмади ёки тасдиқланмаган.', "Sotuvçi topilmadi yoki tasdiqlanmagan.", 'Продавец не найден или не одобрен.'],
  // Эга 2026-12-03: харидор оқими ва ҳамкор тузатишлари.
  GIFT_RECIPIENT_NOT_USER: ['Бу рақам AVA\'да рўйхатдан ўтмаган. Совға фақат AVA фойдаланувчисига юборилади.', "Bu raqam AVA'da röyxatdan ötmagan. Sovğa faqat AVA foydalanuvçisiga yuboriladi.", 'Этот номер не зарегистрирован в AVA. Подарок можно отправить только пользователю AVA.'],
  DELIVERY_CODE_REQUIRED: ['Харидордан 6 рақамли кодни сўраб киритинг.', "Xaridordan 6 raqamli kodni sörab kiriting.", 'Спросите у покупателя 6-значный код и введите его.'],
  DELIVERY_CODE_INVALID: ['Код нотўғри. Харидордан қайта сўранг.', "Kod notöğri. Xaridordan qayta sörang.", 'Неверный код. Уточните у покупателя.'],
  DELIVERY_CODE_LOCKED: ['Код кўп марта нотўғри киритилди. 15 дақиқадан кейин уриниб кўринг ёки диспетчер билан боғланинг.', "Kod köp marta notöğri kiritildi. 15 daqiqadan keyin urinib köring yoki dispetçer bilan boğlaning.", 'Код введён неверно слишком много раз. Повторите через 15 минут или свяжитесь с диспетчером.'],
  SKU_EXISTS: ['Бу артикул (SKU) билан маҳсулот бор. Бошқа артикул киритинг ёки ўша маҳсулотни таҳрирланг.', "Bu artikul (SKU) bilan mahsulot bor. Boşqa artikul kiriting yoki öşa mahsulotni tahrirlang.", 'Товар с таким артикулом (SKU) уже есть. Введите другой или отредактируйте тот товар.'],
  PARTNER_HAS_ACTIVE_ORDERS: ['Бажарилмаган буюртмаларингиз бор. Аввал уларни тайёрлаб топширинг.', "Bajarilmagan buyurtmalaringiz bor. Avval ularni tayyorlab topşiring.", 'У вас есть невыполненные заказы. Сначала подготовьте и передайте их.'],
  PARTNER_LEFT: ['Сиз ҳамкорликни тугатгансиз. Қайта ҳамкор бўлиш учун рўйхатдан ўтинг.', "Siz hamkorlikni tugatgansiz. Qayta hamkor böliş uçun röyxatdan öting.", 'Вы прекратили партнёрство. Чтобы снова стать партнёром, зарегистрируйтесь.'],
  IMAGE_URL_INVALID: ['Расмни иловадан юкланг.', 'Rasmni ilovadan yuklang.', 'Загрузите фото через приложение.'],
  // Эга 2026-12-25: админ ҳамкорга сотиш ҳуқуқини беради (йўналиш танлови + қисқа созлаш).
  DIRECTION_UNKNOWN: ['Бундай йўналиш йўқ. Рўйхатни янгилаб, қайта танланг.', 'Bunday yönaliş yöq. Röyxatni yangilab, qayta tanlang.', 'Такого направления нет. Обновите список и выберите заново.'],
  DIRECTIONS_REQUIRED: ['Камида битта йўналишни танланг ёки «Ҳаммаси»ни белгиланг.', 'Kamida bitta yönalişni tanlang yoki «Hammasi»ni belgilang.', 'Выберите хотя бы одно направление или отметьте «Все».'],
  GRANT_REQUIRED: ['Бу амал фақат админ рухсат берган ҳамкор учун.', 'Bu amal faqat admin ruxsat bergan hamkor uçun.', 'Это действие доступно только партнёру, которому доступ выдал администратор.'],
});

function messagesOf(code) {
  const m = MSG[code] || MSG.INTERNAL;
  return { uz_Cyrl: m[0], uz_Latn: m[1], ru: m[2] };
}

const has = (o, k) => Object.prototype.hasOwnProperty.call(o, k);
function isPlainObject(v) {
  if (v == null || typeof v !== 'object' || Array.isArray(v)) return false;
  const p = Object.getPrototypeOf(v);
  return p === Object.prototype || p === null;
}
function trimDeep(v) {
  if (typeof v === 'string') return v.trim();
  if (Array.isArray(v)) return v.map(trimDeep);
  if (isPlainObject(v)) {
    const o = {};
    for (const k of Object.keys(v)) o[k] = trimDeep(v[k]);
    return o;
  }
  return v;
}
function stableStringify(v) {
  if (Array.isArray(v)) return `[${v.map(stableStringify).join(',')}]`;
  if (isPlainObject(v)) return `{${Object.keys(v).sort().map((k) => `${JSON.stringify(k)}:${stableStringify(v[k])}`).join(',')}}`;
  return JSON.stringify(v === undefined ? null : v);
}

// ══════════════════════ МИҚДОР ВА ПУЛ (тоза) ══════════════════════

/** qty → милли-бирлик (бутун). Каср 3 хонадан ортиқ бўлса ёки сон бўлмаса — null. */
function toMilli(qty) {
  if (typeof qty !== 'number' || !Number.isFinite(qty)) return null;
  const m = Math.round(qty * 1000);
  if (Math.abs(qty * 1000 - m) > 1e-6) return null;
  return m;
}
const fromMilli = (m) => m / 1000;

/** Қатор суммаси: round_half_up(price × qMilli / 1000), бутун арифметика. */
function lineTotalOf(price, qMilli) {
  return Math.floor((price * qMilli + 500) / 1000);
}
/**
 * ТОРТИШ УШЛАБ ТУРИШИ (эга 2026-11-28): ставка bps (0.01 % аниқлик, «ҳамма жойда 0,01%»), яхлитлаш
 * ярмидан юқорига («ҳа бир хил бўлсин»; аввал ceil эди). Эски буюртма (holdRounding муҳри йўқ) — эски ceil,
 * қайта ҳисобда ўзгармайди (9-банд). Манба: settings/supermarket.weighHoldBps → weighHoldPercent×100 → 10 %.
 */
const HOLD_DEFAULT_BPS = 1000;
const HOLD_MAX_BPS = 5000;
const HOLD_ROUNDING = 'half_up';
const HOLD_LEGACY_ROUNDING = 'ceil';
/** Созлама ёки буюртмадан ушлаб туриш bps: weighHoldBps (янги) → weighHoldPercent×100 (эски) → 1000. */
function holdBpsOf(src) {
  const s = src || {};
  if (Number.isInteger(s.weighHoldBps)) return s.weighHoldBps;
  if (Number.isInteger(s.weighHoldPercent)) return s.weighHoldPercent * 100;
  return HOLD_DEFAULT_BPS;
}
/** Янги буюртма учун (созламадан): {bps, rounding:'half_up'}. */
function holdSpecOfSettings(settings) {
  return { bps: holdBpsOf(settings), rounding: HOLD_ROUNDING };
}
/** Мавжуд буюртма учун: муҳр бўлмаса — эски ceil. */
function holdSpecOfOrder(od) {
  const o = od || {};
  return { bps: holdBpsOf(o), rounding: o.holdRounding === HOLD_ROUNDING ? HOLD_ROUNDING : HOLD_LEGACY_ROUNDING };
}
/** hold: {bps, rounding} ёки сон (фоиз, ярмидан юқорига — эски чақирувлар/тестлар). */
function holdSpecNorm(hold) {
  if (hold && typeof hold === 'object') return { bps: Number(hold.bps), rounding: hold.rounding === HOLD_LEGACY_ROUNDING ? HOLD_LEGACY_ROUNDING : HOLD_ROUNDING };
  return { bps: Number(hold) * 100, rounding: HOLD_ROUNDING };
}
/** Тортиш ушлаб туриши: round(line × bps / 10000), бутун. Яхлитлаш — ягона манба money_math (T-4). */
function holdExtraOf(lineTotal, hold) {
  const { bps, rounding } = holdSpecNorm(hold);
  if (!(bps > 0) || !(lineTotal > 0)) return 0;
  if (Number.isInteger(bps) && Number.isInteger(lineTotal)) return moneyMath.bpsOf(lineTotal, bps, rounding, { unsafe: 'unchecked' });
  // Каср кириш амалда йўқ (lineTotalOf бутун, ставка бутун bps).
  return Math.floor((lineTotal * bps + (rounding === HOLD_LEGACY_ROUNDING ? 9999 : 5000)) / 10000);
}
/**
 * ЕТКАЗИШ ҲАҚИ — ягона манба unctions/platform_delivery_fee.js (T-1, жонли placeOrderPostPaid билан бир хил қоида;
 * номлар ва натижалар ўзгармади). Эквивалентлик: test/platform_delivery_fee.test.js.
 */
const { feeConfigFromApp, feeBpOf, feeOf } = require('./platform_delivery_fee');
const moneyMath = require('./money_math');
const courierPayoutCalc = require('./courier_payout_calc');
/**
 * Буюртма қаторларидан жорий «мақсад» ечим.
 * Олинган қатор — ҳисобга кирмайди; тортилмаган тортиладиган қатор — total + holdExtra;
 * тортилган — finalTotal; оддий — total. fee — goods'дан.
 * bp: сон (bps, эски шакл — ўзгармаган) ЁКИ { bp, farmerBp } (эга 2026-11-29: битта сават/битта буюртма — `farmer:true`
 * қаторларга AVA хизмат ҳақи farmerBp, қолганига bp; ҳар бўлак алоҳида яхлитланади). Деҳқон қатори йўқ — натижа айнан эски.
 */
function computeCharge(lines, bp) {
  const split = bp != null && typeof bp === 'object';
  let goods = 0;
  let farmerGoods = 0;
  let extras = 0;
  for (const l of lines) {
    if (l.removed) continue;
    let value;
    if (l.weighed && l.actualQty == null) {
      value = l.total;
      extras += l.holdExtra || 0;
    } else {
      value = l.finalTotal != null ? l.finalTotal : l.total;
    }
    if (split && l.farmer === true) farmerGoods += value;
    else goods += value;
  }
  if (!split) {
    const fee = feeOf(goods, bp);
    return { goods, extras, fee, target: goods + extras + fee };
  }
  const feeRegular = feeOf(goods, bp.bp);
  const feeFarmer = feeOf(farmerGoods, bp.farmerBp);
  const all = goods + farmerGoods;
  const fee = feeRegular + feeFarmer;
  return { goods: all, extras, fee, feeRegular, feeFarmer, farmerGoods, target: all + extras + fee };
}

/** Буюртмадаги муҳрланган ставкалар → computeCharge `bp` (деҳқон қатори бор буюртмада — объект). */
function feeSpecOfOrder(od) {
  const bp = feeBpOf(od && od.deliveryFeePercent);
  return od && od.farmerFeePercent != null ? { bp, farmerBp: feeBpOf(od.farmerFeePercent) } : bp;
}

// ══════════════════════ ВАҚТ ОРАЛИҚЛАРИ ══════════════════════

function tashkentParts(nowMs) {
  const t = new Date(nowMs + TZ_OFFSET_MS);
  const pad = (n) => String(n).padStart(2, '0');
  return {
    dateKey: `${t.getUTCFullYear()}-${pad(t.getUTCMonth() + 1)}-${pad(t.getUTCDate())}`,
    minutes: t.getUTCHours() * 60 + t.getUTCMinutes(),
  };
}

/**
 * Бугун: бошланишигача ≥ cutoffMin қолган оралиқлар (PROPOSED талқин); эртага: барчаси.
 * @returns {{today: object[], tomorrow: object[]}}
 */
function availableSlots(settings, nowMs) {
  const s = settings || {};
  const slots = Array.isArray(s.slots) ? s.slots : [];
  const cutoff = Number.isInteger(s.cutoffMin) ? s.cutoffMin : 0;
  const today = tashkentParts(nowMs);
  const tomorrow = tashkentParts(nowMs + DAY_MS);
  const view = (sl, date) => ({ id: sl.id, names: sl.names, startMin: sl.startMin, endMin: sl.endMin, date });
  return {
    today: slots.filter((sl) => today.minutes <= sl.startMin - cutoff).map((sl) => view(sl, today.dateKey)),
    tomorrow: slots.map((sl) => view(sl, tomorrow.dateKey)),
  };
}

// ══════════════════════ ҲАМКОР МОДЕЛИ (эга 2026-11-28, а-вариант) ══════════════════════
// AVA'нинг ўз маҳсулоти ЙЎҚ: ҳар таклиф ҲАМКОР (тасдиқланган Улгуржи сотувчиси) ники; харидор «AVA Супермаркет»ни кўради.
// Оммавий ҳужжатда фақат шаффоф калит smPartnerKey (телефон эмас, 40-банд); ҳақиқий сотувчи — private/partner.
// Ҳамкорга тўлов КЕЙИНГА қолдирилган: буюртмада orders/{id}/private/partner_lines (кейинги ҳисобот учун), ҳамён ўтказмаси ЙЎҚ.
const PARTNER_PREFIX = 'ps_';
const PARTNER_SKU_RE = /^[A-Za-z0-9_-]{1,40}$/;
const MODERATION = Object.freeze(['pending', 'approved', 'rejected']);
/** Сотувчи ID → шаффоф калит (соф, детерминистик; 16 hex). */
function partnerKeyOf(sellerId) {
  return require('crypto').createHash('sha256').update(`sm_partner|${String(sellerId)}`).digest('hex').slice(0, 16);
}
/** Ҳамкор таклифи ID: ps_{калит}_{sku} (соф); нотўғри — ''. */
function partnerProductId(sellerId, sku) {
  const s = String(sku || '').trim();
  if (!PARTNER_SKU_RE.test(s)) return '';
  const id = `${PARTNER_PREFIX}${partnerKeyOf(sellerId)}_${s}`;
  return PRODUCT_ID_RE.test(id) ? id : '';
}
/** Харидорга кўринадиган ҳолат (соф): модерация тасдиқланмаса — hidden. */
function effectiveSmStatus(moderation, partnerStatus) {
  return moderation === 'approved' && SM_STATUSES.includes(partnerStatus) ? partnerStatus : 'hidden';
}
/** Харидорга кўринадиган мазмун (эга 2026-12-03 «қайта текшир»): тасдиқлангач булар ўзгарса — қўлда режимда қайта текширув. */
const OFFER_CONTENT_KEYS = Object.freeze(['name', 'imageUrls', 'description', 'smVariety', 'smQuality', 'smAttrs', 'smGroupId', 'packLabel', 'packQty', 'packUnit', 'packKind', 'unit']);
/** Ҳамкор расми фақат AVA Firebase Storage'идан (иловадан юкланган) — ташқи ҳавола эмас. */
function ownStorageUrl(u) {
  try {
    const x = new URL(String(u || ''));
    return x.protocol === 'https:' && x.hostname === 'firebasestorage.googleapis.com';
  } catch (_) {
    return false;
  }
}
/** Ҳамкор ёзуви учун модерация (соф): янги — auto бўйича; рад этилгани қайта ёзилса — pending; бошқаси — ўзгармайди. */
function nextModeration(cur, autoApprove) {
  if (!cur || !MODERATION.includes(cur)) return autoApprove ? 'approved' : 'pending';
  if (cur === 'rejected') return autoApprove ? 'approved' : 'pending';
  return cur;
}

/** Таксономиядан олиб ташланаётган гуруҳ id'лари (соф; эга 2026-11-28 «Тоифалар ва гуруҳлар» таҳрирловчиси). */
function removedGroupIds(curCategories, nextCategories) {
  const ids = (cats) => new Set((Array.isArray(cats) ? cats : []).flatMap((c) => (Array.isArray(c && c.groups) ? c.groups : []).map((g) => g && g.id)).filter(Boolean));
  const next = ids(nextCategories);
  return [...ids(curCategories)].filter((id) => !next.has(id)).sort();
}

// ══════════════════════ ДАРВОЗА (gate) ══════════════════════

/**
 * Эга 2026-11-28: супермаркет кўриниши ФАҚАТ мавжуд модул созламаси («Ҳудудлар ва хизматлар»: config/module_defaults
 * → geo_district_modules → service_area_modules, модул 'supermarket') — клиент ServiceConfig мантиғининг серверда
 * нусхаси `module_gate.js`. settings/supermarket даги эски stage/districtIds/testerIds ЭЪТИБОРСИЗ (бўлса ҳам).
 * Соф қисм: модул ҳолати → қарор; requireDistrict=true бўлса бўш туман рад.
 */
function gateFromModuleStatus(status, { districtId, requireDistrict, role } = {}) {
  const d = String(districtId || '').trim();
  if (!d && requireDistrict) return { allowed: false, reason: 'DISTRICT_REQUIRED', status: status || 'unknown' };
  // Эга 2026-11-28: «Админ устун бўлсин» — admin/superadmin модул ёпиқ туманда ҳам ўтади (туман шарти қолади).
  if (ADMIN_ROLES.includes(String(role || ''))) return { allowed: true, reason: '', status: status || 'admin', admin: true };
  // 'unknown' — module_gate FAIL-OPEN (конфиг йўқ/ўқиш хатоси) — модул дарвозасининг мавжуд қоидаси.
  if (status === 'enabled' || status === 'unknown') return { allowed: true, reason: '', status };
  return { allowed: false, reason: 'MODULE_CLOSED', status: status || 'hidden' };
}

/**
 * Эга 2026-12-22 (тезлик): `users` ҳужжати чақирувчида АЛЛАҚАЧОН ўқилган бўлса — дарвоза учун ўша ҳудуд (module_gate
 * `userGeo` нинг айнан нусхаси: ҳужжат йўқ → иккаласи ''; бор → String(...).trim()). ФАҚАТ `userDocRef(uid)` натижаси
 * билан ишлатилади ва uid — `canonicalUid` (callerUidOrThrow): у ҳолда userDocRef ўқийдиган id'лар ва тартиби
 * (12 хоналиси устун, кейин 9 хоналиси) `userGeo`/`phoneDocIds` билан бир хил — дарвоза натижаси ўзгармайди.
 * serviceAreaId АТАЙЛАБ берилади: фаол туман = яшаш тумани бўлса МФЙ (service_area_modules) override'и ишлайди.
 */
function gateGeoOfUser(user) {
  const u = (user && user.data) || {};
  return { districtId: String(u.districtId || '').trim(), serviceAreaId: String(u.serviceAreaId || '').trim() };
}

/**
 * Фойдаланувчи (ва фаол/манзил тумани) учун супермаркет дарвозаси (async, модул созламаси кэши 60 с).
 * `geo` (ихтиёрий, эга 2026-12-22) — [gateGeoOfUser] натижаси: берилса module_gate `users`ни қайта ўқимайди.
 */
async function supermarketGate(db, { uid, districtId, requireDistrict, nowMs, role, geo }) {
  const d = String(districtId || '').trim();
  if (!d && requireDistrict) return gateFromModuleStatus('hidden', { districtId: d, requireDistrict });
  if (ADMIN_ROLES.includes(String(role || ''))) return gateFromModuleStatus('admin', { districtId: d, requireDistrict, role });
  const r = await moduleGate.moduleOpenFor(db, 'supermarket', uid, { activeDistrictId: d, nowMs, ...(geo ? { geo } : {}) });
  return gateFromModuleStatus(r.open ? (r.status === 'enabled' ? 'enabled' : 'unknown') : r.status, { districtId: d, requireDistrict, role });
}

// ══════════════════════ ВАЛИДАТОРЛАР ══════════════════════

function makeErr() {
  const errors = [];
  const err = (code, p) => { if (errors.length < LIMITS.maxErrors) errors.push(p ? `${code} ${p}` : code); };
  return { errors, err };
}
function checkLocalized(v, p, kind, max, err) {
  if (!isPlainObject(v)) { err(`${kind}_MISSING`, p); return; }
  for (const lang of LANGS) {
    const s = v[lang];
    if (typeof s !== 'string' || !s.trim()) err(`${kind}_MISSING`, `${p}.${lang}`);
    else if (s.length > max) err(`${kind}_TOO_LONG`, `${p}.${lang}`);
  }
  for (const k of Object.keys(v)) if (!LANGS.includes(k)) err('UNKNOWN_KEY', `${p}.${k}`);
}
function unknownKeys(o, allowed, p, err) {
  for (const k of Object.keys(o)) if (!allowed.includes(k)) err('UNKNOWN_KEY', p ? `${p}.${k}` : k);
}
/** qtyStep: 0.001..1000, 3 хонагача каср. */
function stepOk(step) {
  const m = toMilli(step);
  return m != null && m >= 1 && m <= 1000 * 1000;
}

// ── Йўналишлар (эга 2026-12-01): бош экрандаги плиткалар — категориялардан юқори даража ──
// taxonomy/supermarket ичида: departments[], departmentsVersion, departmentsUpdatedAt/By. Ягона ёзувчи —
// adminSetSupermarketDepartments; категория ёзувчилари (adminSetSupermarketTaxonomy, seed) уларни САҚЛАЙДИ.
const DEPARTMENT_KEYS = ['id', 'order', 'names', 'icon', 'imageUrl', 'categoryIds'];
const DEPARTMENT_FIELDS = ['departments', 'departmentsVersion', 'departmentsUpdatedAt', 'departmentsUpdatedBy'];
const DEPARTMENTS_MAX = 12;

/** Категория ёзилганда йўналиш майдонларини йўқотмаслик учун (t.set бутун ҳужжатни алмаштиради). */
function keepDepartments(cur) {
  const out = {};
  if (!isPlainObject(cur)) return out;
  for (const k of DEPARTMENT_FIELDS) if (cur[k] !== undefined) out[k] = cur[k];
  return out;
}

/**
 * departments [{id, order, names{3 тил}, icon?, imageUrl?, categoryIds[]}] → {ok, errors}. Ҳар категория ≤ 1 йўналишда;
 * категория id'лари жорий таксономияда бўлиши шарт. Бўш categoryIds — мумкин (мижозга «Тез орада»).
 */
function validateSupermarketDepartments(list, categories) {
  const { errors, err } = makeErr();
  const done = () => ({ ok: errors.length === 0, errors });
  if (!Array.isArray(list) || list.length === 0) { err('DEPARTMENTS_EMPTY', 'departments'); return done(); }
  if (list.length > DEPARTMENTS_MAX) { err('DEPARTMENTS_TOO_MANY', 'departments'); return done(); }
  const known = new Set((Array.isArray(categories) ? categories : []).map((c) => c && c.id).filter(Boolean));
  const ids = new Set();
  const owner = new Map();
  list.forEach((d, i) => {
    const p = `departments[${i}]`;
    if (!isPlainObject(d)) { err('DEPARTMENT_NOT_OBJECT', p); return; }
    unknownKeys(d, DEPARTMENT_KEYS, p, err);
    if (typeof d.id !== 'string' || !ID_RE.test(d.id)) err('DEPARTMENT_ID_INVALID', `${p}.id`);
    else if (ids.has(d.id)) err('DEPARTMENT_ID_DUPLICATE', `${p}.id`);
    else ids.add(d.id);
    if (!Number.isInteger(d.order) || d.order < 0 || d.order > 999) err('ORDER_INVALID', `${p}.order`);
    checkLocalized(d.names, `${p}.names`, 'NAME', LIMITS.name, err);
    if (d.icon != null && (typeof d.icon !== 'string' || (d.icon !== '' && !ID_RE.test(d.icon)))) err('ICON_INVALID', `${p}.icon`);
    if (d.imageUrl != null && d.imageUrl !== '' && (typeof d.imageUrl !== 'string' || !/^https:\/\//.test(d.imageUrl) || d.imageUrl.length > LIMITS.imageUrl)) {
      err('IMAGE_URL_INVALID', `${p}.imageUrl`);
    }
    if (!Array.isArray(d.categoryIds)) { err('CATEGORY_IDS_INVALID', `${p}.categoryIds`); return; }
    d.categoryIds.forEach((c, j) => {
      const cp = `${p}.categoryIds[${j}]`;
      if (typeof c !== 'string' || !known.has(c)) err('CATEGORY_UNKNOWN', cp);
      else if (owner.has(c)) err('CATEGORY_IN_TWO_DEPARTMENTS', cp);
      else owner.set(c, d.id);
    });
  });
  return done();
}

// mixed (эга 2026-12-01, ихтиёрий): харидорга категория ичидаги барча гуруҳ таклифлари битта аралаш рўйхатда.
const CATEGORY_KEYS = ['id', 'order', 'icon', 'names', 'groups', 'mixed', 'imageUrl'];
// imageUrl (эга 2026-12-01, ихтиёрий): плитка расми (https, ≤ LIMITS.imageUrl).
// imageV (эга 2026-12-22, ихтиёрий): гуруҳ расми ҚИСҚА шаклда — юклаш вақти (ms, мусбат бутун). Файл детерминистик:
// `platform_images/sm_grp_{groupId}_{imageV}.jpg` (Storage read очиқ); URL клиентда ясалади. Сабаб: 322 та тўлиқ
// download URL (~205 B) ҳужжатни 164 KB → ~231 KB га (LIMITS.maxBytes 200 KB дан ошиб) чиқарарди; imageV ~23 B.
const GROUP_KEYS = ['id', 'order', 'names', 'unit', 'step', 'weighed', 'synonyms', 'pairs', 'imageUrl', 'imageV', 'attrs', 'varieties'];
const taxImageVOk = (v) => v === undefined || (Number.isSafeInteger(v) && v > 0);
// varieties (эга 2026-12-02, ихтиёрий): сотувчи формасидаги тайёр нав тугмалари (масалан гуруч: Кенжа, Нукус). Админ
// бошқармайди; сотувчи «Бошқа нав»ни эркин ёзади (offer.smVariety). Харидорга фақат таклифлардаги навлар кўринади.
const VARIETIES_MAX = 40;
function validateGroupVarieties(list, gp, err) {
  if (list === undefined) return;
  if (!Array.isArray(list) || list.length > VARIETIES_MAX) { err('VARIETIES_INVALID', `${gp}.varieties`); return; }
  const seen = new Set();
  list.forEach((v, k) => {
    const p = `${gp}.varieties[${k}]`;
    if (!isPlainObject(v)) { err('VARIETY_NOT_OBJECT', p); return; }
    unknownKeys(v, ['id', 'names'], p, err);
    if (typeof v.id !== 'string' || !ID_RE.test(v.id)) err('VARIETY_ID_INVALID', `${p}.id`);
    else if (seen.has(v.id)) err('VARIETY_ID_DUPLICATE', `${p}.id`);
    else seen.add(v.id);
    checkLocalized(v.names, `${p}.names`, 'NAME', LIMITS.name, err);
  });
}

// ── Гуруҳ хусусиятлари (эга 2026-12-01, 4-қадам): ҳар гуруҳнинг ўз майдонлари; ҳамкор формаси шулардан қурилади,
// мажбурийлари серверда текширилади. Шакл: attrs:[{key, names{3}, type text|select|number|date, required?, options?, unit?}].
const ATTR_TYPES = ['text', 'select', 'number', 'date'];
const ATTR_LIMITS = Object.freeze({ attrs: 12, options: 30, text: 100, unit: 10, numberMax: 1000000 });
const ATTR_KEYS = ['key', 'names', 'type', 'required', 'options', 'unit'];
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const dateOk = (s) => typeof s === 'string' && DATE_RE.test(s) && !Number.isNaN(Date.parse(`${s}T00:00:00Z`))
  && new Date(`${s}T00:00:00Z`).toISOString().slice(0, 10) === s;

function validateGroupAttrs(attrs, gp, err) {
  if (attrs === undefined) return;
  if (!Array.isArray(attrs) || attrs.length > ATTR_LIMITS.attrs) { err('ATTRS_INVALID', `${gp}.attrs`); return; }
  const keys = new Set();
  attrs.forEach((a, k) => {
    const ap = `${gp}.attrs[${k}]`;
    if (!isPlainObject(a)) { err('ATTR_NOT_OBJECT', ap); return; }
    unknownKeys(a, ATTR_KEYS, ap, err);
    if (typeof a.key !== 'string' || !ID_RE.test(a.key)) err('ATTR_KEY_INVALID', `${ap}.key`);
    else if (keys.has(a.key)) err('ATTR_KEY_DUPLICATE', `${ap}.key`);
    else keys.add(a.key);
    checkLocalized(a.names, `${ap}.names`, 'NAME', LIMITS.name, err);
    if (!ATTR_TYPES.includes(a.type)) err('ATTR_TYPE_INVALID', `${ap}.type`);
    if (a.required !== undefined && typeof a.required !== 'boolean') err('ATTR_REQUIRED_INVALID', `${ap}.required`);
    if (a.unit !== undefined && (typeof a.unit !== 'string' || a.unit.length > ATTR_LIMITS.unit || a.type !== 'number')) err('ATTR_UNIT_INVALID', `${ap}.unit`);
    if (a.type === 'select') {
      if (!Array.isArray(a.options) || a.options.length < 2 || a.options.length > ATTR_LIMITS.options) { err('ATTR_OPTIONS_INVALID', `${ap}.options`); return; }
      const ids = new Set();
      a.options.forEach((o, j) => {
        const op = `${ap}.options[${j}]`;
        if (!isPlainObject(o)) { err('ATTR_OPTION_INVALID', op); return; }
        unknownKeys(o, ['id', 'names'], op, err);
        if (typeof o.id !== 'string' || !ID_RE.test(o.id) || ids.has(o.id)) err('ATTR_OPTION_ID_INVALID', `${op}.id`);
        else ids.add(o.id);
        checkLocalized(o.names, `${op}.names`, 'NAME', LIMITS.name, err);
      });
    } else if (a.options !== undefined) err('ATTR_OPTIONS_INVALID', `${ap}.options`);
  });
}

/**
 * Таклиф хусусиятлари гуруҳ таърифига кўра: фақат таърифланган калитлар, тури бўйича нормаллаштирилади; мажбурийси
 * йўқ бўлса — ATTR_REQUIRED. → {ok, attrs (нормал), errors[]}. Таъриф йўқ гуруҳ — attrs = null.
 */
function checkOfferAttrs(groupAttrs, raw) {
  const errors = [];
  const defs = Array.isArray(groupAttrs) ? groupAttrs : [];
  if (!defs.length) return { ok: true, attrs: null, errors };
  const src = isPlainObject(raw) ? raw : {};
  const out = {};
  for (const k of Object.keys(src)) if (!defs.some((d) => d.key === k)) errors.push(`ATTR_UNKNOWN ${k}`);
  for (const d of defs) {
    let v = src[d.key];
    if (typeof v === 'string') v = v.trim();
    const empty = v === undefined || v === null || v === '';
    if (empty) { if (d.required === true) errors.push(`ATTR_REQUIRED ${d.key}`); continue; }
    if (d.type === 'number') {
      const n = typeof v === 'number' ? v : Number(String(v).replace(',', '.'));
      if (!Number.isFinite(n) || n < 0 || n > ATTR_LIMITS.numberMax) errors.push(`ATTR_VALUE_INVALID ${d.key}`);
      else out[d.key] = Math.round(n * 1000) / 1000;
    } else if (d.type === 'select') {
      if (typeof v !== 'string' || !(d.options || []).some((o) => o.id === v)) errors.push(`ATTR_VALUE_INVALID ${d.key}`);
      else out[d.key] = v;
    } else if (d.type === 'date') {
      if (!dateOk(v)) errors.push(`ATTR_VALUE_INVALID ${d.key}`);
      else out[d.key] = v;
    } else if (typeof v !== 'string' || v.length > ATTR_LIMITS.text) errors.push(`ATTR_VALUE_INVALID ${d.key}`);
    else out[d.key] = v;
  }
  return { ok: errors.length === 0, attrs: Object.keys(out).length ? out : null, errors };
}
const taxImageOk = (u) => u === undefined || u === '' || (typeof u === 'string' && /^https:\/\//.test(u) && u.length <= LIMITS.imageUrl);
const PAIRS_MAX = 10; // «бирга олинади» (cross-sell) — гуруҳга ≤10 бошқа гуруҳ (эга 2026-11-21)

/** taxonomy {categories:[...]} → {ok, errors}. Гуруҳ id'лари БУТУН таксономияда ягона (таклиф smGroupId'ни ишлатади). */
function validateSupermarketTaxonomy(obj) {
  const { errors, err } = makeErr();
  const done = () => ({ ok: errors.length === 0, errors });
  if (!isPlainObject(obj)) { err('TAXONOMY_NOT_OBJECT'); return done(); }
  let bytes;
  try { bytes = Buffer.byteLength(JSON.stringify(obj), 'utf8'); } catch (_) { err('TAXONOMY_NOT_SERIALIZABLE'); return done(); }
  if (bytes > LIMITS.maxBytes) { err('TAXONOMY_TOO_LARGE', `${bytes}`); return done(); }
  unknownKeys(obj, ['categories'], '', err);
  if (!Array.isArray(obj.categories) || obj.categories.length === 0) { err('CATEGORIES_EMPTY', 'categories'); return done(); }
  const catIds = new Set();
  const groupIds = new Set();
  const pairChecks = [];
  obj.categories.forEach((c, i) => {
    const cp = `categories[${i}]`;
    if (!isPlainObject(c)) { err('CATEGORY_NOT_OBJECT', cp); return; }
    unknownKeys(c, CATEGORY_KEYS, cp, err);
    if (typeof c.id !== 'string' || !ID_RE.test(c.id)) err('CATEGORY_ID_INVALID', `${cp}.id`);
    else if (catIds.has(c.id)) err('CATEGORY_ID_DUPLICATE', `${cp}.id`);
    else catIds.add(c.id);
    if (!Number.isInteger(c.order)) err('ORDER_INVALID', `${cp}.order`);
    if (typeof c.icon !== 'string' || !/^[a-z0-9_]{1,40}$/.test(c.icon)) err('ICON_INVALID', `${cp}.icon`);
    if (c.mixed !== undefined && typeof c.mixed !== 'boolean') err('MIXED_INVALID', `${cp}.mixed`);
    if (!taxImageOk(c.imageUrl)) err('IMAGE_URL_INVALID', `${cp}.imageUrl`);
    checkLocalized(c.names, `${cp}.names`, 'NAME', LIMITS.name, err);
    if (!Array.isArray(c.groups) || c.groups.length === 0) { err('GROUPS_EMPTY', `${cp}.groups`); return; }
    c.groups.forEach((g, j) => {
      const gp = `${cp}.groups[${j}]`;
      if (!isPlainObject(g)) { err('GROUP_NOT_OBJECT', gp); return; }
      unknownKeys(g, GROUP_KEYS, gp, err);
      if (typeof g.id !== 'string' || !ID_RE.test(g.id)) err('GROUP_ID_INVALID', `${gp}.id`);
      else if (groupIds.has(g.id)) err('GROUP_ID_DUPLICATE', `${gp}.id`);
      else groupIds.add(g.id);
      if (!Number.isInteger(g.order)) err('ORDER_INVALID', `${gp}.order`);
      checkLocalized(g.names, `${gp}.names`, 'NAME', LIMITS.name, err);
      if (!UNITS.includes(g.unit)) err('UNIT_INVALID', `${gp}.unit`);
      if (!stepOk(g.step)) err('STEP_INVALID', `${gp}.step`);
      if (typeof g.weighed !== 'boolean') err('WEIGHED_INVALID', `${gp}.weighed`);
      if (!taxImageOk(g.imageUrl)) err('IMAGE_URL_INVALID', `${gp}.imageUrl`);
      if (!taxImageVOk(g.imageV)) err('IMAGE_V_INVALID', `${gp}.imageV`);
      validateGroupAttrs(g.attrs, gp, err);
      validateGroupVarieties(g.varieties, gp, err);
      if (!Array.isArray(g.synonyms) || g.synonyms.length > LIMITS.synonyms) err('SYNONYMS_INVALID', `${gp}.synonyms`);
      else g.synonyms.forEach((s, k) => {
        if (typeof s !== 'string' || !s.trim() || s.length > LIMITS.synonym) err('SYNONYM_INVALID', `${gp}.synonyms[${k}]`);
      });
      // pairs — ихтиёрий; мавжуд гуруҳ id'лари (ўзи эмас, такрорсиз) — ҳамма гуруҳ йиғилгандан кейин текширилади.
      if (g.pairs !== undefined) {
        if (!Array.isArray(g.pairs) || g.pairs.length > PAIRS_MAX) err('PAIRS_INVALID', `${gp}.pairs`);
        else pairChecks.push({ gp, id: g.id, pairs: g.pairs });
      }
    });
  });
  for (const { gp, id, pairs } of pairChecks) {
    const seen = new Set();
    pairs.forEach((p, k) => {
      if (typeof p !== 'string' || !groupIds.has(p)) err('PAIR_UNKNOWN', `${gp}.pairs[${k}]`);
      else if (p === id) err('PAIR_SELF', `${gp}.pairs[${k}]`);
      else if (seen.has(p)) err('PAIR_DUPLICATE', `${gp}.pairs[${k}]`);
      else seen.add(p);
    });
  }
  return done();
}

/** {category, group} ёки null. */
function findGroup(taxonomy, groupId) {
  const cats = (taxonomy && Array.isArray(taxonomy.categories)) ? taxonomy.categories : [];
  for (const c of cats) {
    for (const g of (Array.isArray(c.groups) ? c.groups : [])) {
      if (g && g.id === groupId) return { category: c, group: g };
    }
  }
  return null;
}

const SETTINGS_KEYS = ['stage', 'testerIds', 'districtIds', 'slots', 'cutoffMin', 'weighHoldPercent', 'weighHoldBps', 'courierPayout'];
const COURIER_PAYOUT_MODES = Object.freeze(['percent', 'fixed']);

const COURIER_PAYOUT_BPS_MAX = 10000;

/**
 * Курьер тўлови созламаси (эга 2026-11-26; 0.01 % аниқлик — эга 2026-11-28):
 *   {mode:'percent', percentBps:0..10000} (янги, буюртма deliveryFee'дан) ёки эски {mode:'percent', percent:0..100 бутун}
 *   (ўқилади = percent×100; иккаласи бирга — хато), ёки {mode:'fixed', fixedAmount:≥0 сўм}.
 * undefined/null — созланмаган. Хатолар рўйхати қайтади.
 */
function courierPayoutProblems(cp, p = 'courierPayout') {
  if (cp === undefined || cp === null) return [];
  const out = [];
  if (!isPlainObject(cp)) return [`COURIER_PAYOUT_INVALID ${p}`];
  for (const k of Object.keys(cp)) if (!['mode', 'percent', 'percentBps', 'fixedAmount'].includes(k)) out.push(`UNKNOWN_KEY ${p}.${k}`);
  if (!COURIER_PAYOUT_MODES.includes(cp.mode)) out.push(`COURIER_PAYOUT_MODE_INVALID ${p}.mode`);
  if (cp.mode === 'percent') {
    const hasPct = cp.percent !== undefined;
    const hasBps = cp.percentBps !== undefined;
    if (hasPct && hasBps) out.push(`COURIER_PAYOUT_PERCENT_AMBIGUOUS ${p}.percentBps`);
    else if (hasBps) {
      if (!Number.isInteger(cp.percentBps) || cp.percentBps < 0 || cp.percentBps > COURIER_PAYOUT_BPS_MAX) out.push(`COURIER_PAYOUT_PERCENT_BPS_INVALID ${p}.percentBps`);
    } else if (!Number.isInteger(cp.percent) || cp.percent < 0 || cp.percent > 100) out.push(`COURIER_PAYOUT_PERCENT_INVALID ${p}.percent`);
    if (cp.fixedAmount !== undefined) out.push(`UNKNOWN_KEY ${p}.fixedAmount`);
  } else if (cp.mode === 'fixed') {
    if (!Number.isInteger(cp.fixedAmount) || cp.fixedAmount < 0 || cp.fixedAmount > LIMITS.priceMax) out.push(`COURIER_PAYOUT_FIXED_INVALID ${p}.fixedAmount`);
    if (cp.percent !== undefined) out.push(`UNKNOWN_KEY ${p}.percent`);
    if (cp.percentBps !== undefined) out.push(`UNKNOWN_KEY ${p}.percentBps`);
  }
  return out;
}

/** Текширилган созлама → {mode:'percent', percentBps} | {mode:'fixed', fixedAmount} (эски percent = ×100). */
function normalizeCourierPayout(cp) {
  if (cp.mode === 'percent') return { mode: 'percent', percentBps: cp.percentBps !== undefined ? cp.percentBps : cp.percent * 100 };
  return { mode: 'fixed', fixedAmount: cp.fixedAmount };
}

/**
 * Буюртма яратилганда курьер тўлови нусхаси (кейинги созлама ўзгариши эски буюртмага таъсир қилмайди, 9-банд).
 * Ҳисоб — ягона манба courier_payout_calc: percent → half_up(deliveryFee × bps / 10000) (эга 2026-11-28; аввал
 * floor), fixed → fixedAmount. amount null + reason: созланмаган/бузуқ → 'not_configured'; deliveryFee ≤ 0 ёки
 * бутун эмас → 'fee_unknown' («ҳисобланмади», эга 2026-11-28 «ҳа» — аввал 0 эди).
 */
function courierPayoutSnapshot(cp, deliveryFee, settingsVersion) {
  const version = Number.isInteger(settingsVersion) ? settingsVersion : 0;
  if (cp == null || courierPayoutProblems(cp).length) return { mode: null, amount: null, reason: 'not_configured', settingsVersion: version };
  const n = normalizeCourierPayout(cp);
  const r = courierPayoutCalc.supermarketPayout(n, deliveryFee);
  const head = n.mode === 'percent'
    ? { mode: 'percent', percentBps: n.percentBps, percent: n.percentBps / 100, rounding: courierPayoutCalc.ROUNDING }
    : { mode: 'fixed', fixedAmount: n.fixedAmount };
  return { ...head, amount: r.amount, ...(r.reason ? { reason: r.reason } : {}), settingsVersion: version };
}
const SLOT_KEYS = ['id', 'names', 'startMin', 'endMin'];

function validateSupermarketSettings(obj) {
  const { errors, err } = makeErr();
  const done = () => ({ ok: errors.length === 0, errors });
  if (!isPlainObject(obj)) { err('SETTINGS_NOT_OBJECT'); return done(); }
  unknownKeys(obj, SETTINGS_KEYS, '', err);
  // Эга 2026-11-28: stage/testerIds/districtIds (кўриниш — модул созламасида), slots/cutoffMin (етказиш — имкон қадар
  // тез) ЭСКИ ва ИХТИЁРИЙ: юборилса — аввалгидек текширилади (эски админ), юборилмаса — йўқ.
  if (obj.stage !== undefined && !STAGES.includes(obj.stage)) err('STAGE_INVALID', 'stage');
  if (obj.testerIds === undefined) { /* ихтиёрий */ } else if (!Array.isArray(obj.testerIds) || obj.testerIds.length > LIMITS.testers) err('TESTERS_INVALID', 'testerIds');
  else {
    const seen = new Set();
    obj.testerIds.forEach((t, i) => {
      if (typeof t !== 'string' || !TESTER_RE.test(t)) err('TESTER_INVALID', `testerIds[${i}]`);
      else if (seen.has(t)) err('TESTER_DUPLICATE', `testerIds[${i}]`);
      else seen.add(t);
    });
  }
  if (obj.districtIds === undefined) { /* ихтиёрий */ } else if (!Array.isArray(obj.districtIds) || obj.districtIds.length > LIMITS.districts) err('DISTRICTS_INVALID', 'districtIds');
  else {
    const seen = new Set();
    obj.districtIds.forEach((d, i) => {
      if (typeof d !== 'string' || !DISTRICT_RE.test(d)) err('DISTRICT_INVALID', `districtIds[${i}]`);
      else if (seen.has(d)) err('DISTRICT_DUPLICATE', `districtIds[${i}]`);
      else seen.add(d);
    });
  }
  if (obj.slots === undefined) { /* ихтиёрий */ } else if (!Array.isArray(obj.slots) || obj.slots.length > LIMITS.slots) err('SLOTS_INVALID', 'slots');
  else {
    const seen = new Set();
    obj.slots.forEach((s, i) => {
      const sp = `slots[${i}]`;
      if (!isPlainObject(s)) { err('SLOT_NOT_OBJECT', sp); return; }
      unknownKeys(s, SLOT_KEYS, sp, err);
      if (typeof s.id !== 'string' || !SLOT_ID_RE.test(s.id)) err('SLOT_ID_INVALID', `${sp}.id`);
      else if (seen.has(s.id)) err('SLOT_ID_DUPLICATE', `${sp}.id`);
      else seen.add(s.id);
      checkLocalized(s.names, `${sp}.names`, 'NAME', 40, err);
      if (!Number.isInteger(s.startMin) || s.startMin < 0 || s.startMin > 1439) err('SLOT_START_INVALID', `${sp}.startMin`);
      if (!Number.isInteger(s.endMin) || s.endMin > 1440 || !(s.endMin > s.startMin)) err('SLOT_END_INVALID', `${sp}.endMin`);
    });
  }
  if (obj.cutoffMin !== undefined && (!Number.isInteger(obj.cutoffMin) || obj.cutoffMin < 0 || obj.cutoffMin > 720)) err('CUTOFF_INVALID', 'cutoffMin');
  // Тортиш ушлаши: янги weighHoldBps (0..5000, 0.01 %) ёки эски weighHoldPercent (0..50 бутун); камида биттаси.
  const hasHoldPct = obj.weighHoldPercent !== undefined;
  const hasHoldBps = obj.weighHoldBps !== undefined;
  const holdPctOk = Number.isInteger(obj.weighHoldPercent) && obj.weighHoldPercent >= 0 && obj.weighHoldPercent <= 50;
  const holdBpsOk = Number.isInteger(obj.weighHoldBps) && obj.weighHoldBps >= 0 && obj.weighHoldBps <= HOLD_MAX_BPS;
  if (hasHoldBps && !holdBpsOk) err('WEIGH_HOLD_BPS_INVALID', 'weighHoldBps');
  if ((hasHoldPct || !hasHoldBps) && !holdPctOk) err('WEIGH_HOLD_PERCENT_INVALID', 'weighHoldPercent');
  if (hasHoldPct && hasHoldBps && holdPctOk && holdBpsOk && obj.weighHoldBps !== obj.weighHoldPercent * 100) {
    err('WEIGH_HOLD_MISMATCH', 'weighHoldBps');
  }
  for (const e of courierPayoutProblems(obj.courierPayout)) {
    const i = e.indexOf(' ');
    err(e.slice(0, i), e.slice(i + 1));
  }
  return done();
}

// Импортда «ўзгармади» таққослаш майдонлари (upsertOfferTx).
const IMPORT_COMPARE_KEYS = Object.freeze(['name', 'price', 'unit', 'qtyStep', 'weighed', 'stock', 'smStatus', 'smGroupId',
  'smCategoryId', 'smVariety', 'smQuality', 'packLabel', 'packQty', 'packUnit', 'smImageSrc', 'imageUrl']);

const farmerDirect = require('./sm_farmer_direct');
const OFFER_KEYS = ['smGroupId', 'smVariety', 'smQuality', 'packLabel', 'unit', 'qtyStep', 'weighed', 'stock',
  'smStatus', 'packQty', 'packUnit', 'packKind', 'price', 'name', 'description', 'imageUrl', 'imageUrls', 'smAttrs', ...farmerDirect.EXTRA_KEYS];

/** Таклиф (adminUpsertSupermarketOffer `offer`) — тоза текширув. */
function validateOffer(o) {
  const { errors, err } = makeErr();
  const done = () => ({ ok: errors.length === 0, errors });
  if (!isPlainObject(o)) { err('OFFER_NOT_OBJECT'); return done(); }
  unknownKeys(o, OFFER_KEYS, 'offer', err);
  if (typeof o.smGroupId !== 'string' || !ID_RE.test(o.smGroupId)) err('GROUP_ID_INVALID', 'offer.smGroupId');
  if (!isPlainObject(o.smVariety)) err('VARIETY_INVALID', 'offer.smVariety');
  else {
    unknownKeys(o.smVariety, ['id', 'names'], 'offer.smVariety', err);
    if (typeof o.smVariety.id !== 'string' || !ID_RE.test(o.smVariety.id)) err('VARIETY_ID_INVALID', 'offer.smVariety.id');
    checkLocalized(o.smVariety.names, 'offer.smVariety.names', 'NAME', LIMITS.name, err);
  }
  if (o.smQuality != null) checkLocalized(o.smQuality, 'offer.smQuality', 'QUALITY', 30, err);
  if (o.packLabel != null && (typeof o.packLabel !== 'string' || o.packLabel.length > LIMITS.packLabel)) err('PACK_LABEL_INVALID', 'offer.packLabel');
  if (o.unit != null && !UNITS.includes(o.unit)) err('UNIT_INVALID', 'offer.unit');
  if (o.qtyStep != null && !stepOk(o.qtyStep)) err('STEP_INVALID', 'offer.qtyStep');
  if (o.weighed != null && typeof o.weighed !== 'boolean') err('WEIGHED_INVALID', 'offer.weighed');
  // packQty + packUnit — бирга (бирлик нархи учун, масалан 1.5 л шиша → литр нархи).
  if (o.packQty != null || o.packUnit != null) {
    const pm = toMilli(o.packQty);
    if (pm == null || pm <= 0 || pm > 100000 * 1000) err('PACK_QTY_INVALID', 'offer.packQty');
    if (!PACK_UNITS.includes(o.packUnit)) err('PACK_UNIT_INVALID', 'offer.packUnit');
  }
  if (o.packKind != null && (!PACK_KINDS.includes(o.packKind) || o.packQty == null)) err('PACK_KIND_INVALID', 'offer.packKind');
  const sm = toMilli(o.stock);
  if (sm == null || sm < 0 || sm > LIMITS.stockMax * 1000) err('STOCK_INVALID', 'offer.stock');
  if (!SM_STATUSES.includes(o.smStatus)) err('SM_STATUS_INVALID', 'offer.smStatus');
  if (!Number.isInteger(o.price) || o.price <= 0 || o.price > LIMITS.priceMax) err('PRICE_INVALID', 'offer.price');
  if (o.name != null && (typeof o.name !== 'string' || !o.name.trim() || o.name.length > LIMITS.offerName)) err('NAME_INVALID', 'offer.name');
  if (o.description != null && (typeof o.description !== 'string' || o.description.length > LIMITS.description)) err('DESCRIPTION_INVALID', 'offer.description');
  const urlOk = (u) => typeof u === 'string' && /^https:\/\//.test(u) && u.length <= LIMITS.imageUrl;
  if (o.imageUrl != null && o.imageUrl !== '' && !urlOk(o.imageUrl)) err('IMAGE_URL_INVALID', 'offer.imageUrl');
  if (o.imageUrls != null && (!Array.isArray(o.imageUrls) || o.imageUrls.length > LIMITS.images || !o.imageUrls.every(urlOk))) {
    err('IMAGE_URLS_INVALID', 'offer.imageUrls');
  }
  // Деҳқон таклифи қўшимчалари (ҳосил йили, қадоқлар, энг кам буюртма) — ихтиёрий; қадоқ/минимум qtyStep каррали.
  const stepMilli = o.qtyStep != null && stepOk(o.qtyStep) ? toMilli(o.qtyStep) : null;
  for (const e of farmerDirect.validateOfferExtras(o, { stepMilli })) err(...e.split(' '));
  // Хусусиятлар (4-қадам): шакл — бу ерда; гуруҳ таърифига мослиги — upsertOfferTx (таксономия ўқилгач).
  if (o.smAttrs != null && (!isPlainObject(o.smAttrs) || Object.keys(o.smAttrs).length > ATTR_LIMITS.attrs
    || Object.values(o.smAttrs).some((v) => !(typeof v === 'string' || typeof v === 'number' || v === null)))) {
    err('ATTRS_INVALID', 'offer.smAttrs');
  }
  return done();
}

/**
 * Эга 2026-12-01: таклифда камида 1 та расм МАЖБУРИЙ (ҳамкор, админ, Excel импорт — ҳаммаси). Сақланадиган ҳолат =
 * patch (юборилган расм майдонлари) устига cur (юборилмаганлари). Эски расмсиз таклифларга тегилмайди — қоида фақат
 * ёзишда (вариант А).
 */
function offerHasPhoto(patch, cur) {
  const has = (u) => typeof u === 'string' && u !== '';
  const urls = patch.imageUrls !== undefined ? patch.imageUrls : (cur && cur.imageUrls);
  const url = patch.imageUrl !== undefined ? patch.imageUrl : (cur && cur.imageUrl);
  return (Array.isArray(urls) && urls.some(has)) || has(url);
}

function validateCost(c) {
  const { errors, err } = makeErr();
  if (!isPlainObject(c)) { err('COST_NOT_OBJECT'); return { ok: false, errors }; }
  unknownKeys(c, ['purchasePrice', 'supplier'], 'cost', err);
  if (!Number.isInteger(c.purchasePrice) || c.purchasePrice < 0 || c.purchasePrice > LIMITS.priceMax) err('PURCHASE_PRICE_INVALID', 'cost.purchasePrice');
  if (typeof c.supplier !== 'string' || c.supplier.length > LIMITS.supplier) err('SUPPLIER_INVALID', 'cost.supplier');
  return { ok: errors.length === 0, errors };
}

/** Таклиф қидирув токенлари: ном → нав → гуруҳ (+синоним) → сифат/қадоқ → бўлим. */
function offerSearchTokens({ name, variety, quality, packLabel, group, category }) {
  const loc = (o) => (isPlainObject(o) ? LANGS.map((l) => o[l] || '').join(' ') : '');
  return buildSearchTokens([
    String(name || ''),
    loc(variety && variety.names),
    loc(group && group.names),
    (group && Array.isArray(group.synonyms) ? group.synonyms : []).join(' '),
    `${loc(quality)} ${packLabel || ''}`,
    loc(category && category.names),
  ]);
}

// ══════════════════════ БУЮРТМА НАРХИ (тоза) ══════════════════════

/**
 * Каталогдан қайта нархлаш. products: { [productId]: data|null }.
 * @returns {{ok:true, lines, goods, extras, fee, hold, stockOps} | {ok:false, code, details}}
 */
function priceSupermarketOrder({ items, products, feeBp, weighHoldPercent, hold, farmerIds }) {
  const holdArg = hold !== undefined ? hold : weighHoldPercent;
  const lines = [];
  const partnerLines = [];
  const markupLines = [];
  const stockOps = [];
  for (let i = 0; i < items.length; i += 1) {
    const { productId, qMilli } = items[i];
    const d = products[productId];
    if (!d) return { ok: false, code: 'PRODUCT_NOT_FOUND', details: { productId } };
    // Эга 2026-11-28: эски «AVA» маҳсулотлари — харидорга кўринадиган НАМУНА, сотилмайди.
    if (d.smSample === true) return { ok: false, code: 'SAMPLE_NOT_FOR_SALE', details: { productId } };
    if (!d.smGroupId || d.smStatus === 'hidden' || (d.smStatus !== 'active' && d.smStatus !== 'out_of_stock')) {
      return { ok: false, code: 'PRODUCT_UNAVAILABLE', details: { productId } };
    }
    if (d.smStatus === 'out_of_stock') return { ok: false, code: 'OUT_OF_STOCK', details: { productId, available: 0 } };
    const price = d.price;
    if (!Number.isInteger(price) || price <= 0) return { ok: false, code: 'PRICE_MISSING', details: { productId } };
    const stepMilli = stepOk(d.qtyStep) ? toMilli(d.qtyStep) : 1000;
    if (qMilli % stepMilli !== 0) return { ok: false, code: 'QTY_STEP_INVALID', details: { productId, step: fromMilli(stepMilli) } };
    const stockMilli = toMilli(Number(d.stock));
    const available = stockMilli == null || stockMilli < 0 ? 0 : stockMilli;
    if (qMilli > available) return { ok: false, code: 'OUT_OF_STOCK', details: { productId, available: fromMilli(available) } };
    const unit = UNITS.includes(d.unit) ? d.unit : 'piece';
    const weighed = d.weighed === true;
    const total = lineTotalOf(price, qMilli);
    if (total <= 0) return { ok: false, code: 'QTY_STEP_INVALID', details: { productId } };
    // «AVA устамаси» (эга 2026-12-07): `price` — харидор нархи (applyMarkupToOffer'дан кейин); ҳамкор нархи — `_partnerPrice`.
    // Устамасиз (эски чақирувлар/тестлар) — иккиси бир хил, натижа айнан эски.
    const partnerPrice = Number.isInteger(d._partnerPrice) ? d._partnerPrice : price;
    const line = {
      productId,
      inventoryId: productId,
      name: String(d.name || productId).slice(0, LIMITS.offerName),
      price,
      qty: fromMilli(qMilli),
      unit: UNIT_LABELS[unit].uz_Cyrl,
      smUnit: unit,
      qtyStep: fromMilli(stepMilli),
      total,
      weighed,
      holdExtra: weighed ? holdExtraOf(total, holdArg) : 0,
      groupId: String(d.smGroupId),
    };
    if (d.smVariety && typeof d.smVariety.id === 'string') line.varietyId = d.smVariety.id;
    if (typeof d.packLabel === 'string' && d.packLabel) line.packLabel = d.packLabel;
    // Деҳқон қатори (эга 2026-11-29): computeCharge унга AVA хизмат ҳақини (farmerBp) қўллайди; кейинги қайта ҳисоб ҳам шу белги билан.
    if (farmerIds && farmerIds.has(productId)) line.farmer = true;
    lines.push(line);
    stockOps.push({ productId, newStockMilli: available - qMilli });
    // Ҳамкор қатори (ички, мижозга кўрсатилмайди): калит + ҳамкор нархи — кейинги ҳисоб-китоб учун.
    // Ҳамкор суммаси — ҲАМКОР нархидан (воситачилик ҳақи ва тўлов шундан; устама — AVA даромади, private/sm_markup).
    if (typeof d.smPartnerKey === 'string' && d.smPartnerKey) {
      partnerLines.push({ productId, partnerKey: d.smPartnerKey, partnerPrice, qty: line.qty, total: partnerPrice === price ? total : lineTotalOf(partnerPrice, qMilli) });
    }
    markupLines.push(smMarkup.markupLineOf(productId, d, price));
  }
  const c = computeCharge(lines, feeBp);
  return {
    ok: true, lines, goods: c.goods, extras: c.extras, fee: c.fee, hold: c.target, stockOps, partnerLines, markupLines,
    ...(c.feeFarmer != null ? { feeRegular: c.feeRegular, feeFarmer: c.feeFarmer, farmerGoods: c.farmerGoods } : {}),
  };
}

/**
 * Тортиш натижасини қўллаш (тоза). lines — буюртмадаги қаторлар нусхаси.
 * @returns {{ok:true, lines, changed:boolean, stockDeltas:{[productId]:milli}} | {ok:false, code, details}}
 */
/** hold: {bps, rounding} ёки сон (фоиз). Чегара (миқдор, пул эмас): floor(q × (10000 + bps) / 10000). */
function applyWeights(lines, input, hold) {
  const holdBps = holdSpecNorm(hold).bps;
  const out = lines.map((l) => ({ ...l }));
  const stockDeltas = {};
  let changed = false;
  const seen = new Set();
  for (const row of input) {
    const pid = row.productId;
    if (seen.has(pid)) return { ok: false, code: 'DUPLICATE_ITEM', details: { productId: pid } };
    seen.add(pid);
    const l = out.find((x) => x.productId === pid);
    if (!l) return { ok: false, code: 'LINE_NOT_FOUND', details: { productId: pid } };
    if (l.removed) return { ok: false, code: 'LINE_ALREADY_REMOVED', details: { productId: pid } };
    if (!l.weighed) return { ok: false, code: 'LINE_NOT_WEIGHED', details: { productId: pid } };
    if (linePending(l)) return { ok: false, code: 'LINE_SHORTAGE_PENDING', details: { productId: pid } };
    const aMilli = toMilli(row.actualQty);
    if (aMilli == null || aMilli <= 0) return { ok: false, code: 'ACTUAL_QTY_INVALID', details: { productId: pid } };
    const qMilli = toMilli(l.qty);
    const limitMilli = Math.floor(qMilli * (10000 + holdBps) / 10000);
    if (aMilli > limitMilli) return { ok: false, code: 'ACTUAL_QTY_OVER_LIMIT', details: { productId: pid, maxQty: fromMilli(limitMilli) } };
    if (l.actualQty != null) {
      if (toMilli(l.actualQty) === aMilli) continue; // қайта юбориш — идемпотент
      return { ok: false, code: 'LINE_ALREADY_SETTLED', details: { productId: pid, actualQty: l.actualQty } };
    }
    l.actualQty = fromMilli(aMilli);
    l.finalTotal = lineTotalOf(l.price, aMilli);
    stockDeltas[pid] = (stockDeltas[pid] || 0) + (qMilli - aMilli);
    changed = true;
  }
  return { ok: true, lines: out, changed, stockDeltas };
}

/** Жорий ечим ва мақсаддан янги ечим/қайтим. Ҳеч қачон ошмайди. */
function adjustment(charged, target) {
  const next = Math.min(charged, target);
  return { next, refund: charged - next, capDiscount: Math.max(0, target - charged) };
}

// ══════════════════════ ЕТИШМОВЧИЛИК (тоза, 2-босқич) ══════════════════════

const linePending = (l) => !!(l && !l.removed && l.shortage && l.shortage.state === 'pending');
// Эга 2026-12-03 «В»: етишмовчилик белгиланган қатор (қисман бўлса ҳам) — йўқ миқдор омборга ҚАЙТАРИЛМАЙДИ; таклиф
// қолдиғи 0 қилинади (partner/adminReportSupermarketShortage), ҳамкор ҳақиқий миқдорни қайта киритади.
const shortageNoReturn = (l) => !!(l && l.shortage);
const stepMilliOf = (l) => (stepOk(l && l.qtyStep) ? toMilli(l.qtyStep) : 1000);
const bad = (code, details) => ({ ok: false, code, details: details || {} });

/** Каталог таклифи алмаштиришга яроқлими (сотувда, нархи бор, stock > 0). */
/**
 * Харидорга КЎРСАТИЛАДИГАН нарх (эга 2026-12-07 «AVA устамаси»): таклифдаги `smBuyerPrice` (сервер ёзади), йўқ — `price`
 * (эски таклиф / устамасиз). Фақат кўрсатиш/тахмин учун — буюртма нархи транзакцияда созламадан қайта ҳисобланади.
 */
const SM_MARKUP_PRIVATE_DOC = 'sm_markup'; // orders/{id}/private/sm_markup — устама нусхаси (фақат админ)
function buyerPriceOf(d) {
  const x = d || {};
  return Number.isInteger(x.smBuyerPrice) && x.smBuyerPrice > 0 ? x.smBuyerPrice : x.price;
}

function offerSellable(d) {
  if (!d || !d.smGroupId || d.smStatus !== 'active') return false;
  if (!Number.isInteger(d.price) || d.price <= 0) return false;
  const s = toMilli(Number(d.stock));
  return s != null && s > 0;
}

/** Мижозга кўрсатиладиган алмаштириш нусхаси (нарх — маълумот учун; жавобда каталогдан қайта олинади). */
function substituteView(offerId, d) {
  const unit = UNITS.includes(d.unit) ? d.unit : 'piece';
  const v = {
    offerId, name: String(d.name || offerId).slice(0, LIMITS.offerName), price: buyerPriceOf(d), smUnit: unit,
    unit: UNIT_LABELS[unit].uz_Cyrl, qtyStep: stepOk(d.qtyStep) ? d.qtyStep : 1, weighed: d.weighed === true,
  };
  if (typeof d.packLabel === 'string' && d.packLabel) v.packLabel = d.packLabel;
  if (typeof d.imageUrl === 'string' && d.imageUrl) v.imageUrl = d.imageUrl;
  return v;
}

/**
 * Админ: қаторни «етишмовчилик» ҳолатига ўтказади (пулга тегмайди). subs: [{offerId, data|null}].
 * Кутилаётган ҳолатни қайта юбориш — идемпотент (changed:false).
 */
function applyShortageReport(lines, { productId, availableQty, subs, actor, nowMs }) {
  const idx = lines.findIndex((l) => l.productId === productId);
  if (idx < 0) return bad('LINE_NOT_FOUND', { productId });
  const l = lines[idx];
  if (l.removed) return bad('LINE_ALREADY_REMOVED', { productId });
  if (l.shortage && l.shortage.state !== 'pending') return bad('LINE_SHORTAGE_RESOLVED', { productId });
  if (l.weighed && l.actualQty != null) return bad('LINE_ALREADY_SETTLED', { productId });
  const qMilli = toMilli(l.qty);
  const aMilli = toMilli(availableQty);
  if (aMilli == null || aMilli < 0 || aMilli >= qMilli || aMilli % stepMilliOf(l) !== 0) {
    return bad('AVAILABLE_QTY_INVALID', { productId, qty: l.qty, step: fromMilli(stepMilliOf(l)) });
  }
  const inOrder = new Set(lines.filter((x) => !x.removed).map((x) => x.productId));
  const options = [];
  for (const { offerId, data } of subs) {
    if (offerId === productId || inOrder.has(offerId) || !offerSellable(data)) return bad('SUBSTITUTE_INVALID', { offerId });
    options.push(substituteView(offerId, data));
  }
  const core = { state: 'pending', availableQty: fromMilli(aMilli), substitutes: options };
  if (linePending(l) && stableStringify({ state: l.shortage.state, availableQty: l.shortage.availableQty, substitutes: l.shortage.substitutes }) === stableStringify(core)) {
    return { ok: true, changed: false, lines };
  }
  const next = lines.map((x, i) => (i === idx
    ? { ...x, shortage: { ...core, reportedBy: actor, reportedAtMs: nowMs, answerByMs: nowMs + SHORTAGE_ANSWER_MS } }
    : x));
  return { ok: true, changed: true, lines: next, stockDeltas: {}, pricing: 'none', info: { name: String(l.name || '') } };
}

/**
 * Мижоз жавоби (тоза). offerData — алмаштириш таклифи (транзакцияда ўқилган, ЖОРИЙ нарх/stock).
 * stockDeltas: милли-бирлик, мусбат — омборга қайтади, манфий — ечилади.
 * pricing: 'delta' — алмаштириш (фарқ ечилади ёки қайтади), 'cap' — камайтириш/олиш (adminRemove математикаси).
 */
function applyShortageChoice(lines, { productId, choice, offerId, qty, offerData, feeBp, weighHoldPercent, hold, actor, nowMs }) {
  const holdArg = hold !== undefined ? hold : weighHoldPercent;
  const idx = lines.findIndex((l) => l.productId === productId);
  if (idx < 0) {
    // Аллақачон алмаштирилган (қатор энди бошқа productId) — «жавоб берилган».
    if (lines.some((l) => l.substitutedFrom && l.substitutedFrom.productId === productId)) return bad('LINE_SHORTAGE_RESOLVED', { productId });
    return bad('LINE_NOT_FOUND', { productId });
  }
  const l = lines[idx];
  if (!l.shortage) return bad('LINE_NO_SHORTAGE', { productId });
  if (!linePending(l)) return bad('LINE_SHORTAGE_RESOLVED', { productId });
  const oldQ = toMilli(l.qty);
  const resolved = { ...l.shortage, state: 'resolved', choice, resolvedBy: actor, resolvedAtMs: nowMs };
  const replace = (nl) => lines.map((x, i) => (i === idx ? nl : x));

  if (choice === 'substitute') {
    const opt = (l.shortage.substitutes || []).find((s) => s.offerId === offerId);
    if (!opt) return bad('SUBSTITUTE_INVALID', { offerId });
    if (lines.some((x, i) => i !== idx && !x.removed && x.productId === offerId)) return bad('SUBSTITUTE_INVALID', { offerId });
    if (!offerSellable(offerData)) return bad('SUBSTITUTE_INVALID', { offerId });
    const qMilli = qty == null ? oldQ : toMilli(qty);
    if (qMilli == null || qMilli <= 0 || qMilli > LIMITS.qtyMilliMax) return bad('QTY_STEP_INVALID', { productId: offerId });
    const priced = priceSupermarketOrder({ items: [{ productId: offerId, qMilli }], products: { [offerId]: offerData }, feeBp, hold: holdArg });
    if (!priced.ok) return bad(priced.code, priced.details);
    const nl = {
      ...priced.lines[0],
      substitutedFrom: { productId: l.productId, name: l.name, price: l.price, qty: l.qty, total: l.total },
      shortage: resolved,
    };
    // «В» (эга 2026-12-03): эски маҳсулот омборга қайтмайди — ҳамкор «етишмайди» деган.
    const back = shortageNoReturn(l) ? {} : { [l.productId]: oldQ };
    // Устама нусхаси (эга 2026-12-07): алмаштирилган қатор ҳам private/sm_markup'га қўшилади (adjustOrder).
    return { ok: true, changed: true, lines: replace(nl), stockDeltas: { ...back, [offerId]: -qMilli }, pricing: 'delta', markupAdded: priced.markupLines };
  }
  if (choice === 'reduce') {
    const aMilli = toMilli(l.shortage.availableQty);
    const qMilli = qty == null ? aMilli : toMilli(qty);
    if (qMilli == null || qMilli <= 0 || qMilli > aMilli || qMilli % stepMilliOf(l) !== 0) {
      return bad('QTY_STEP_INVALID', { productId, maxQty: fromMilli(aMilli || 0), step: fromMilli(stepMilliOf(l)) });
    }
    const total = lineTotalOf(l.price, qMilli);
    const nl = {
      ...l, qty: fromMilli(qMilli), total, holdExtra: l.weighed ? holdExtraOf(total, holdArg) : 0,
      reducedFrom: { qty: l.qty, total: l.total }, shortage: resolved,
    };
    // «В» (эга 2026-12-03): камайтирилган миқдор омборга қайтмайди (у аслида йўқ).
    return { ok: true, changed: true, lines: replace(nl), stockDeltas: {}, pricing: 'cap' };
  }
  if (choice === 'remove') {
    if (lines.filter((x) => !x.removed).length <= 1) return bad('LAST_LINE');
    const nl = { ...l, removed: { reason: 'shortage', by: actor, atMs: nowMs }, shortage: resolved };
    return { ok: true, changed: true, lines: replace(nl), stockDeltas: shortageNoReturn(l) ? {} : { [productId]: oldQ }, pricing: 'cap' };
  }
  return bad('INVALID_REQUEST');
}

/**
 * Янги ечим. 'cap' — мавжуд adjustment (ҳеч қачон ошмайди); 'delta' — charged + (янги мақсад − эски мақсад),
 * фақат мижоз танлаган алмаштиришда (ошса — ҳамёндан фарқ ечилади). Ҳеч қачон манфий эмас.
 */
function chargeAfter(charged, oldLines, newLines, bp, pricing) {
  const target = computeCharge(newLines, bp).target;
  if (pricing === 'none') return { next: charged, refund: 0, debit: 0, capDiscount: 0, target };
  if (pricing !== 'delta') {
    const a = adjustment(charged, target);
    return { next: a.next, refund: a.refund, debit: 0, capDiscount: a.capDiscount, target };
  }
  const next = Math.max(0, charged + (target - computeCharge(oldLines, bp).target));
  return { next, refund: Math.max(0, charged - next), debit: Math.max(0, next - charged), capDiscount: 0, target };
}

// ══════════════════════ ҲАФТАЛИК САВАТ (тоза, 2-босқич) ══════════════════════

/** remind ({enabled, weekday 1=Душанба..7=Якшанба, minute 0..1439}) шакли тўғрими. */
function remindOk(r) {
  return isPlainObject(r) && typeof r.enabled === 'boolean' && Number.isInteger(r.weekday) && r.weekday >= 1 && r.weekday <= 7
    && Number.isInteger(r.minute) && r.minute >= 0 && r.minute <= 1439
    && Object.keys(r).every((k) => ['enabled', 'weekday', 'minute'].includes(k));
}

/** Рўйхат ҳужжати муаммоси ('' — тўғри). rules list ичини айланолмайди — қатор шакли шу ерда. */
function listShapeProblem(d) {
  const x = d || {};
  if (typeof x.name !== 'string' || !x.name.trim() || x.name.length > 40) return 'NAME_INVALID';
  if (!Array.isArray(x.items) || x.items.length > 100) return 'ITEMS_INVALID';
  for (const it of x.items) {
    if (!isPlainObject(it) || !Object.keys(it).every((k) => ['groupId', 'varietyId', 'offerId', 'qty'].includes(k))) return 'ITEM_INVALID';
    if (typeof it.groupId !== 'string' || !ID_RE.test(it.groupId)) return 'ITEM_INVALID';
    if (it.varietyId != null && (typeof it.varietyId !== 'string' || !ID_RE.test(it.varietyId))) return 'ITEM_INVALID';
    if (it.offerId != null && (typeof it.offerId !== 'string' || !PRODUCT_ID_RE.test(it.offerId))) return 'ITEM_INVALID';
    const q = toMilli(it.qty);
    if (q == null || q <= 0 || q > LIMITS.qtyMilliMax) return 'ITEM_INVALID';
  }
  if (!remindOk(x.remind)) return 'REMIND_INVALID';
  // Байрам саватчаси (эга 2026-11-26): ихтиёрий holiday_occasions id.
  if (x.occasionId != null && (typeof x.occasionId !== 'string' || !ID_RE.test(x.occasionId))) return 'OCCASION_INVALID';
  return '';
}

/** Тошкент вақти бўйича кейинги эслатма (мс), қатъий nowMs дан кейин; ўчиқ/бузуқ — null. */
function nextRemindAtMs(remind, nowMs) {
  if (!remindOk(remind) || remind.enabled !== true) return null;
  const t = new Date(nowMs + TZ_OFFSET_MS);
  const dow = ((t.getUTCDay() + 6) % 7) + 1;
  const dayStart = Date.UTC(t.getUTCFullYear(), t.getUTCMonth(), t.getUTCDate()) - TZ_OFFSET_MS;
  let at = dayStart + ((remind.weekday - dow + 7) % 7) * DAY_MS + remind.minute * 60000;
  if (at <= nowMs) at += WEEK_MS;
  return at;
}

/** Юборилгандан кейин: 7 кунлик қадам билан келажакдаги биринчи момент (тизим тўхтаб турса ҳам спам йўқ). */
function advanceRemindMs(dueMs, nowMs) {
  if (dueMs > nowMs) return dueMs;
  return dueMs + (Math.floor((nowMs - dueMs) / WEEK_MS) + 1) * WEEK_MS;
}

// ══════════════════════ CLOUD FUNCTIONS ══════════════════════

function attachSupermarket(exportsObj, deps) {
  const {
    functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, settlementLedger, notifyUserInApp,
  } = deps;
  // Буюртма ҳолати патчи — мавжуд ягона манба (index.js, админ доскаси билан бир хил); тестда йўқ бўлса — минимал.
  const buildOrderStatusPatch = deps.buildOrderStatusPatch
    || ((s) => ({ status: s, statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp() }));
  // Буюртмани бекор қилиш + ҳамёнга тўлиқ қайтим — мавжуд ягона йўл (index.js, админ «рад» билан бир хил; эга 2026-12-03 аудит).
  const { prepareOrderCancelInTx, commitOrderCancelInTx } = deps;
  const HttpsError = functions.https.HttpsError;
  const FV = admin.firestore.FieldValue;
  const ts = () => FV.serverTimestamp();
  const fail = (status, code, extra = {}) => new HttpsError(status, messagesOf(code).uz_Cyrl, { code, messages: messagesOf(code), ...extra });
  const log = (fields) => console.log(JSON.stringify({ module: MODULE, ...fields }));
  const now = () => (deps.nowMs ? deps.nowMs() : Date.now());
  const requireAdmin = async (context) => {
    try {
      return await requireCallerRoles(context, ADMIN_ROLES, 'Admin role required');
    } catch (e) {
      if (e instanceof HttpsError) throw fail(e.code, e.code === 'unauthenticated' ? 'UNAUTHENTICATED' : 'PERMISSION_DENIED');
      throw e;
    }
  };
  // Тортиш/қаторни олиш: admin + superadmin + dispatcher (эга 2026-11-20); аудитда роль сақланади.
  const requireOperator = async (context) => {
    let uid;
    try {
      uid = await requireCallerRoles(context, OPERATOR_ROLES, 'Operator role required');
    } catch (e) {
      if (e instanceof HttpsError) throw fail(e.code, e.code === 'unauthenticated' ? 'UNAUTHENTICATED' : 'PERMISSION_DENIED');
      throw e;
    }
    const snap = await db.collection('users').doc(uid).get();
    return { uid, role: String((snap.data() || {}).role || '') };
  };
  const rethrow = (e, action, fields) => {
    const code = (e && e.details && e.details.code) || 'INTERNAL';
    log({ action, result: 'error', errorCode: code, ...fields });
    if (e instanceof HttpsError) throw e;
    console.error(JSON.stringify({ module: MODULE, action, error: String((e && e.message) || e) }));
    throw fail('internal', 'INTERNAL');
  };
  async function userDocRef(uid12) {
    const uid9 = uid12.length === 12 && uid12.startsWith('998') ? uid12.slice(3) : uid12;
    // 12 ва 9 хонали вариант БИТТА сўровда (эга 2026-12-04 «супермаркет экранлари секин очилади»); 12 хоналиси устун.
    const refs = [db.collection('users').doc(uid12), ...(uid9 !== uid12 ? [db.collection('users').doc(uid9)] : [])];
    const snaps = await db.getAll(...refs);
    const i = snaps.findIndex((s) => s.exists);
    return i < 0 ? null : { ref: refs[i], data: snaps[i].data() || {} };
  }

  // ── 1. Таксономия ──
  exportsObj.adminSetSupermarketTaxonomy = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const actor = await requireAdmin(context);
    const expectedVersion = data ? data.expectedVersion : undefined;
    if (!Number.isInteger(expectedVersion) || expectedVersion < 0) throw fail('invalid-argument', 'EXPECTED_VERSION_INVALID');
    const taxonomy = trimDeep(data ? data.taxonomy : undefined);
    const v = validateSupermarketTaxonomy(taxonomy);
    if (!v.ok) {
      log({ action: 'adminSetSupermarketTaxonomy', result: 'error', errorCode: 'TAXONOMY_INVALID', userId: actor, errorCount: v.errors.length });
      throw fail('invalid-argument', 'TAXONOMY_INVALID', { errors: v.errors });
    }
    const ref = db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]);
    // Фаол таклифи бор гуруҳни ўчириш мумкин эмас (эга 2026-11-28). Ҳар 30 тадан in сўрови.
    const pre = await ref.get();
    const removed = removedGroupIds(pre.exists ? (pre.data() || {}).categories : [], taxonomy.categories);
    const inUse = [];
    for (let i = 0; i < removed.length; i += 30) {
      const q = await db.collection(PRODUCTS).where('smGroupId', 'in', removed.slice(i, i + 30)).get();
      for (const d of q.docs) {
        const x = d.data() || {};
        if ((x.active === true || x.smStatus === 'active') && !inUse.includes(x.smGroupId)) inUse.push(x.smGroupId);
      }
    }
    if (inUse.length) throw fail('failed-precondition', 'GROUP_IN_USE', { groupIds: inUse.sort() });
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const snap = await t.get(ref);
        const cur = snap.exists ? (snap.data() || {}) : {};
        const currentVersion = Number.isInteger(cur.version) ? cur.version : 0;
        const same = snap.exists && stableStringify(cur.categories) === stableStringify(taxonomy.categories);
        if (same && (expectedVersion === currentVersion || expectedVersion + 1 === currentVersion)) {
          return { version: currentVersion, changed: false };
        }
        if (expectedVersion !== currentVersion) throw fail('failed-precondition', 'TAXONOMY_VERSION_CONFLICT', { currentVersion });
        const version = currentVersion + 1;
        const docs = buildTaxonomyVersionDocs({ categories: taxonomy.categories, version, previousVersion: snap.exists ? currentVersion : null, actor, ts: ts() });
        // Эга 2026-12-01: йўналишлар шу ҳужжатда — категория ёзилганда йўқолмасин.
        t.set(ref, { ...keepDepartments(cur), ...docs.doc });
        t.create(db.collection(HISTORY_COLLECTION).doc(`${HISTORY_PREFIX}${version}`), docs.history);
        t.set(db.collection(ADMIN_AUDIT).doc(), docs.audit);
        return { version, changed: true };
      });
    } catch (e) {
      rethrow(e, 'adminSetSupermarketTaxonomy', { userId: actor, expectedVersion });
    }
    log({ action: 'adminSetSupermarketTaxonomy', result: 'ok', userId: actor, ...out, categories: taxonomy.categories.length, duration: Date.now() - started });
    return { ok: true, ...out };
  });

  // ── 1b. Йўналишлар (эга 2026-12-01) ──
  exportsObj.adminSetSupermarketDepartments = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const expectedVersion = data ? data.expectedVersion : undefined;
    if (!Number.isInteger(expectedVersion) || expectedVersion < 0) throw fail('invalid-argument', 'EXPECTED_VERSION_INVALID');
    const departments = trimDeep(data ? data.departments : undefined);
    const ref = db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]);
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const snap = await t.get(ref);
        if (!snap.exists) throw fail('failed-precondition', 'TAXONOMY_MISSING');
        const cur = snap.data() || {};
        const v = validateSupermarketDepartments(departments, cur.categories);
        if (!v.ok) throw fail('invalid-argument', 'DEPARTMENTS_INVALID', { errors: v.errors });
        const sorted = [...departments].sort((a, b) => a.order - b.order);
        const currentVersion = Number.isInteger(cur.departmentsVersion) ? cur.departmentsVersion : 0;
        const same = Array.isArray(cur.departments) && stableStringify(cur.departments) === stableStringify(sorted);
        if (same && (expectedVersion === currentVersion || expectedVersion + 1 === currentVersion)) {
          return { version: currentVersion, changed: false };
        }
        if (expectedVersion !== currentVersion) throw fail('failed-precondition', 'DEPARTMENTS_VERSION_CONFLICT', { currentVersion });
        const version = currentVersion + 1;
        t.update(ref, { departments: sorted, departmentsVersion: version, departmentsUpdatedAt: ts(), departmentsUpdatedBy: actor });
        t.set(db.collection(ADMIN_AUDIT).doc(), {
          kind: 'supermarket_departments_set', actor, target: `taxonomy/supermarket departments v${version}`, version,
          before: Array.isArray(cur.departments) ? cur.departments : null, after: sorted, at: ts(),
        });
        return { version, changed: true };
      });
    } catch (e) {
      rethrow(e, 'adminSetSupermarketDepartments', { userId: actor, expectedVersion });
    }
    log({ action: 'adminSetSupermarketDepartments', result: 'ok', userId: actor, ...out, departments: departments.length });
    return { ok: true, ...out };
  });

  // ── 3. Созламалар ──
  exportsObj.adminSetSupermarketSettings =functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const expectedVersion = data ? data.expectedVersion : undefined;
    if (!Number.isInteger(expectedVersion) || expectedVersion < 0) throw fail('invalid-argument', 'EXPECTED_VERSION_INVALID');
    const settings = trimDeep(data ? data.settings : undefined);
    const v = validateSupermarketSettings(settings);
    if (!v.ok) throw fail('invalid-argument', 'SETTINGS_INVALID', { errors: v.errors });
    const reason = typeof (data && data.reason) === 'string' ? data.reason.trim().slice(0, LIMITS.reason) : '';
    const ref = db.collection(SETTINGS_DOC[0]).doc(SETTINGS_DOC[1]);
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const snap = await t.get(ref);
        const cur = snap.exists ? (snap.data() || {}) : {};
        const currentVersion = Number.isInteger(cur.version) ? cur.version : 0;
        const pick = (o) => Object.fromEntries(SETTINGS_KEYS.map((k) => [k, o[k] === undefined ? null : o[k]]));
        const same = snap.exists && stableStringify(pick(cur)) === stableStringify(pick(settings));
        if (same && (expectedVersion === currentVersion || expectedVersion + 1 === currentVersion)) {
          return { version: currentVersion, changed: false };
        }
        if (expectedVersion !== currentVersion) throw fail('failed-precondition', 'SETTINGS_VERSION_CONFLICT', { currentVersion });
        const version = currentVersion + 1;
        t.set(ref, { ...settings, version, updatedAt: ts(), updatedBy: actor });
        t.set(db.collection(ADMIN_AUDIT).doc(), {
          kind: 'supermarket_settings_set', actor, target: `settings/supermarket v${version}`, version,
          before: snap.exists ? pick(cur) : null, after: pick(settings), reason, at: ts(),
        });
        return { version, changed: true };
      });
    } catch (e) {
      rethrow(e, 'adminSetSupermarketSettings', { userId: actor });
    }
    log({ action: 'adminSetSupermarketSettings', result: 'ok', userId: actor, ...out });
    return { ok: true, ...out };
  });

  async function loadGateContext(uid) {
    const [settingsSnap, appSnap, user] = await Promise.all([
      db.collection(SETTINGS_DOC[0]).doc(SETTINGS_DOC[1]).get(),
      db.collection(APP_SETTINGS_DOC[0]).doc(APP_SETTINGS_DOC[1]).get(),
      userDocRef(uid),
    ]);
    return {
      settings: settingsSnap.exists ? (settingsSnap.data() || {}) : null,
      feeConfig: feeConfigFromApp(appSnap.exists ? appSnap.data() : {}),
      user,
    };
  }
  function callerUidOrThrow(context) {
    if (!context || !context.auth) throw fail('unauthenticated', 'UNAUTHENTICATED');
    const uid = canonicalUid(callerPhone(context));
    if (!uid || uid.length < 9) throw fail('unauthenticated', 'UNAUTHENTICATED');
    return uid;
  }

  async function loadFarmerSettings() {
    const s = await db.collection(farmerDirect.SETTINGS_DOC[0]).doc(farmerDirect.SETTINGS_DOC[1]).get();
    return farmerDirect.farmerSettingsOf(s.exists ? s.data() : null);
  }
  /** Хизмат ҳудудлари (эга 2026-12-03): қўшни вилоят туманини яқинроқ вилоят марказига бириктириш (админ). */
  async function loadServiceRegions() {
    const s = await db.collection(smPartners.SERVICE_REGIONS_DOC[0]).doc(smPartners.SERVICE_REGIONS_DOC[1]).get();
    return smPartners.serviceRegionsOf(s.exists ? s.data() : null);
  }
  /** Туманнинг хизмат вилояти (geo_districts.regionId + админ бириктириши); туман номаълум — ''. */
  async function serviceRegionOfDistrict(districtId, sr) {
    if (!DISTRICT_RE.test(String(districtId || ''))) return '';
    const [d, regions] = await Promise.all([db.collection('geo_districts').doc(districtId).get(), sr ? Promise.resolve(sr) : loadServiceRegions()]);
    const geo = d.exists ? String((d.data() || {}).regionId || '') : '';
    return geo ? smPartners.serviceRegionOf(districtId, geo, regions) : '';
  }

  /** Клиентга (UI): деҳқон гуруҳлари очиқми, хизмат ҳақи %, нарх кафолати, топшириш муддати. Ҳисоб — серверда. */
  function farmerAccessView(fs, uid, role) {
    const open = farmerDirect.farmerDirectOpen(fs, { uid, role });
    return open
      ? { enabled: true, groupIds: fs.groupIds, feeBps: fs.feeBps, feePercent: fs.feeBps / 100, priceGraceMin: fs.priceGraceMin, prepHours: fs.prepHours, stage: fs.stage, tariffVersion: farmerDirect.TARIFF_VERSION }
      : { enabled: false, groupIds: fs ? fs.groupIds : [] };
  }

  /**
   * Совуқ стартсиз callable (эга 2026-12-04, «1-йўл»): логда кабинет очилишида функциялар орасида 2.6–3.7 с совуқ старт
   * кўринди. Фақат супермаркет ва ҳамкор кабинетини очадиган 5 та функция доим битта иссиқ нусхада (ойлик доимий нарх).
   * Қолган созламалар — сукут (60 с, 256 MB, us-central1).
   * Эга 2026-12-22: getSupermarketAccess (12-20), partnerGetSmRegistration ва partnerListSupermarketOffers'нинг уйғоқлиги
   * Европа нусхаларига (`…Eu`, home_callables_eu.js) кўчди — бу builder'да энди фақат 2 таси қолди.
   */
  const warmHttps = functions.runWith({ minInstances: 1 }).https;

  // Эга 2026-12-20 (splash V2): доим уйғоқлик Европа нусхасига (`getSupermarketAccessEu`) кўчди — Америка нусхаси
  // энди уйғоқ эмас (фақат эски APK'лар, 5 кунда 9 чақирув).
  exportsObj.getSupermarketAccess = functions.https.onCall(async (data, context) => {
    const uid = callerUidOrThrow(context);
    // Эга 2026-12-22 (тезлик): config/module_defaults бошқа ўқишлар билан параллел кэшга (дарвоза кейин кэшдан олади).
    const [{ settings, feeConfig, user }, farmerSettings, partnerDoc] = await Promise.all([
      loadGateContext(uid), loadFarmerSettings(), partnerDocOf(uid), moduleGate.prefetchDefaults(db, now()),
    ]);
    const reqDistrict = typeof (data && data.districtId) === 'string' ? data.districtId.trim() : '';
    const districtId = reqDistrict || String((user && user.data.districtId) || '').trim();
    // Вилоят бўйича каталог (эга 2026-12-03): харидор хизмат вилояти — туман ҳужжати + админ бириктириши.
    // Вилоят ва туман текшируви бир-бирига боғлиқ эмас — параллел (эга 2026-12-04 «секин очилади»).
    // Эга 2026-12-22: `user` — шу uid учун userDocRef (loadGateContext) → дарвоза `users`ни қайта ўқимайди ([gateGeoOfUser]).
    const [regionId, g] = await Promise.all([
      serviceRegionOfDistrict(districtId),
      supermarketGate(db, { uid, districtId, requireDistrict: true, nowMs: now(), role: String((user && user.data.role) || 'user'), geo: gateGeoOfUser(user) }),
    ]);
    // Эга 2026-11-28: оддий буюртма — имкон қадар тез (вақт оралиғи йўқ). Эски клиент учун settings.slots бўлса — берилади.
    const slots = g.allowed ? availableSlots(settings, now()) : { today: [], tomorrow: [] };
    return {
      allowed: g.allowed,
      reason: g.reason,
      ...(g.reason ? { messages: messagesOf(g.reason) } : {}),
      districtId,
      regionId,
      // «AVA ҳамкори» (эга 2026-12-03): 'none' | 'active' | 'suspended' | 'offer_update' — бош экран тугмаси учун.
      partnerState: smPartners.partnerAccessState(partnerDoc && partnerDoc.data),
      // Эга 2026-12-08: янги оферта версияси — фақат хабар (ҳамкор сотишда давом этади).
      newerOfferAvailable: smPartners.newerOfferAvailable(partnerDoc && partnerDoc.data),
      // Эга 2026-12-25: админ рухсати — { byAdmin, needsSetup } (partnerState қийматлари ўзгармайди; эски APK эътиборсиз қолдиради).
      grant: smPartners.grantView(partnerDoc && partnerDoc.data),
      slots,
      feePercent: feeConfig ? feeConfig.percent : null,
      ...(g.allowed && !feeConfig ? { allowed: false, reason: 'TARIFF_NOT_CONFIGURED', messages: messagesOf('TARIFF_NOT_CONFIGURED') } : {}),
      // 0.01 % аниқлик (эга 2026-11-28): эски APK weighHoldPercent'ни toInt қилади; янгиси weighHoldBps'ни ўқийди.
      weighHoldPercent: holdBpsOf(settings) / 100,
      weighHoldBps: holdBpsOf(settings),
      tariffVersion: TARIFF_VERSION,
      // «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29).
      farmerDirect: farmerAccessView(farmerSettings, uid, String((user && user.data.role) || 'user')),
      // Байрам/совға (эга 2026-11-26): withDates=true бўлса — бугундан +14 кунгача санага оралиқлар.
      ...(data && data.withDates === true && g.allowed ? {
        maxAheadDays: hol().MAX_AHEAD_DAYS,
        // Совға/байрам саватчаси учун фақат САНА (бугун..+14); вақт оралиғи йўқ.
        deliveryDates: Array.from({ length: hol().MAX_AHEAD_DAYS + 1 }, (_, i) => hol().addDays(tashkentParts(now()).dateKey, i)),
        dateSlots: Array.from({ length: hol().MAX_AHEAD_DAYS + 1 }, (_, i) => {
          const date = hol().addDays(tashkentParts(now()).dateKey, i);
          return { date, slots: hol().slotsForDate(settings, now(), date) };
        }).filter((x) => x.slots.length),
      } : {}),
    };
  });

  // ── 2. Таклиф (admin) ──
  exportsObj.adminUpsertSupermarketOffer = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const productId = typeof (data && data.productId) === 'string' ? data.productId.trim() : '';
    if (!PRODUCT_ID_RE.test(productId)) throw fail('invalid-argument', 'OFFER_INVALID', { errors: ['PRODUCT_ID_INVALID productId'] });
    const offer = trimDeep(data && data.offer);
    const v = validateOffer(offer);
    if (!v.ok) throw fail('invalid-argument', 'OFFER_INVALID', { errors: v.errors });
    const cost = data && data.cost != null ? trimDeep(data.cost) : null;
    if (cost) {
      const cv = validateCost(cost);
      if (!cv.ok) throw fail('invalid-argument', 'OFFER_INVALID', { errors: cv.errors });
    }
    let out;
    try {
      out = await db.runTransaction((t) => upsertOfferTx(t, { productId, offer, cost, actor }));
    } catch (e) {
      rethrow(e, 'adminUpsertSupermarketOffer', { userId: actor, productId });
    }
    log({ action: 'adminUpsertSupermarketOffer', result: 'ok', userId: actor, productId, ...out });
    return { ok: true, productId, ...out };
  });

  /**
   * «Намуна»ни олиб ташлаш (эга 2026-12-03): ҳақиқий ҳамкор маҳсулоти биринчи марта сотувга чиққанда — битта намуна
   * яширилади (аввал шу гуруҳдан, бўлмаса исталгани), токи ҳаммаси кетмагунча. Транзакция ичида: ЎҚИШ шу ерда, ЁЗИШ
   * чақирувчи ҳамма ўқишни тугатгандан кейин (қайтган `write` орқали) — бир таклиф учун бир марта (smSampleRetireDone).
   * @returns {Promise<object>} таклифга қўшиладиган майдонлар (+ ички `__sampleWrite`).
   */
  async function retireSampleTx(t, { groupId }) {
    const base = db.collection(PRODUCTS).where('smSample', '==', true).where('smStatus', '==', 'active');
    let snap = await t.get(base.where('smGroupId', '==', groupId).limit(1));
    if (snap.empty) snap = await t.get(base.limit(1));
    const sample = snap.empty ? null : snap.docs[0];
    return { smSampleRetireDone: true, smRetiredSampleId: sample ? sample.id : null, __sampleRef: sample ? sample.ref : null };
  }
  /** retireSampleTx натижасини ёзиш (ўқишлардан кейин). patch'дан ички калит олиб ташланади. */
  function writeRetiredSample(t, patch, { productId, actor }) {
    const ref = patch.__sampleRef;
    delete patch.__sampleRef;
    if (!ref) return;
    t.update(ref, { smStatus: 'hidden', smSampleRetired: true, smSampleRetiredBy: productId, updatedAt: ts() });
    t.set(db.collection(ADMIN_AUDIT).doc(), { kind: 'supermarket_sample_retired', actor, target: `${PRODUCTS}/${ref.id}`, byProductId: productId, at: ts() });
  }

  /**
   * Таклифни ёзиш — ЯГОНА йўл (callable ва Excel импорт): таксономия текшируви, searchTokens, нарх/харид аудити.
   * imp: {batchId, imageSrc} — импортдан; эски (smGroupId'сиз) ҳужжатга импорт ёзмайди (SKU_NOT_SUPERMARKET).
   */
  async function upsertOfferTx(t, { productId, offer, cost, actor, imp, partner, autoApprove, createOnly = false, stockSeen = null }) {
    const ref = db.collection(PRODUCTS).doc(productId);
    const costRef = ref.collection('private').doc('cost');
    const partnerRef = ref.collection('private').doc('partner');
    const taxRef = db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]);
    const contractRef = partner ? db.collection(farmerDirect.CONTRACTS).doc(partner.id) : null;
    const markupRef = db.collection(smMarkup.MARKUP_DOC[0]).doc(smMarkup.MARKUP_DOC[1]);
    const [taxSnap, snap, costSnap, contractSnap, markupSnap] = await Promise.all([
      t.get(taxRef), t.get(ref), t.get(costRef), contractRef ? t.get(contractRef) : Promise.resolve(null), t.get(markupRef),
    ]);
    // Ҳамкор (эга 2026-11-28): фақат ЎЗ таклифи (калит + ID префикси); намунага ва бошқанинг таклифига — рад.
    if (partner) {
      const curP = snap.exists ? (snap.data() || {}) : null;
      const prefix = `${PARTNER_PREFIX}${partner.key}_`;
      if (!productId.startsWith(prefix) || (curP && (curP.smPartnerKey !== partner.key || curP.smSample === true))) {
        throw fail('permission-denied', 'OFFER_NOT_OWNED', { productId });
      }
    }
    if (!taxSnap.exists) throw fail('failed-precondition', 'TAXONOMY_MISSING');
    const found = findGroup(taxSnap.data() || {}, offer.smGroupId);
    if (!found) throw fail('invalid-argument', 'GROUP_UNKNOWN', { groupId: offer.smGroupId });
    const { group, category } = found;
    // Ҳамкор фақат ўзи танлаган йўналишларга (эга 2026-12-03); йўналиши йўқ категория — чекланмайди.
    if (partner && Array.isArray(partner.directions)) {
      const dir = smPartners.directionAllowed(taxSnap.data() || {}, category.id, partner.directions);
      if (!dir.ok) throw fail('failed-precondition', 'DIRECTION_NOT_SELECTED', { departmentId: dir.departmentId, groupId: group.id });
    }
    // Деҳқон гуруҳи: эга 2026-12-07 «гуруч ҳам оддий маҳсулот» — шартнома ТАЛАБ ЭМАС (аввал FARMER_CONTRACT_REQUIRED
    // эди); исталган ҳамкор жойлайди. Шартнома бўлса — smSeller нусхаси (қуйида) ва буюртмада деҳқон шартлари.
    const contract = contractSnap && contractSnap.exists ? (contractSnap.data() || {}) : null;
    const todayKey = tashkentParts(now()).dateKey;
    const cur = snap.exists ? (snap.data() || {}) : null;
    if (imp && cur && !cur.smGroupId) throw fail('failed-precondition', 'SKU_NOT_SUPERMARKET', { productId });
    // «Янги маҳсулот» (эга 2026-12-03 аудит): мавжуд артикул жимгина устидан ёзилмасин. Ўчирилган (smDeleted) — қайта яратиш мумкин.
    if (createOnly && cur && cur.smDeleted !== true) throw fail('failed-precondition', 'SKU_EXISTS', { productId });
    const unit = offer.unit || group.unit;
    const qtyStep = offer.qtyStep != null ? offer.qtyStep : group.step;
    const weighed = offer.weighed != null ? offer.weighed : group.weighed;
    const name = offer.name || `${group.names.uz_Cyrl} ${offer.smVariety.names.uz_Cyrl}`.slice(0, LIMITS.offerName);
    const patch = {
      name,
      price: offer.price,
      unit,
      qtyStep,
      weighed,
      stock: fromMilli(toMilli(offer.stock)),
      smStatus: offer.smStatus,
      smAutoOutOfStock: false,
      smGroupId: group.id,
      smCategoryId: category.id,
      smVariety: offer.smVariety,
      smQuality: offer.smQuality || null,
      packLabel: offer.packLabel || '',
      packQty: offer.packQty != null ? fromMilli(toMilli(offer.packQty)) : null,
      packUnit: offer.packQty != null ? offer.packUnit : null,
      searchTokens: offerSearchTokens({
        name, variety: offer.smVariety, quality: offer.smQuality, packLabel: offer.packLabel, group, category,
      }),
      updatedAt: ts(),
    };
    // «AVA устамаси» (эга 2026-12-07): харидор нархи шу транзакцияда (созлама шу ерда ўқилган) — ҳамкор нархи ўзгарса
    // дарҳол қайта ҳисобланади. Устама фоизи/суммаси таклифга ЁЗИЛМАЙДИ (ҳамкор кўрмасин) — фақат якуний нарх.
    patch.smBuyerPrice = smMarkup.buyerPriceFor(smMarkup.markupOf(markupSnap.exists ? markupSnap.data() : null), productId,
      { price: offer.price, smGroupId: group.id, smCategoryId: category.id, smPartnerKey: partner ? partner.key : (cur && cur.smPartnerKey) || null }).finalPrice;
    if (offer.description != null) patch.description = offer.description;
    // Қадоқ тури: қадоқсиз — йўқ; юборилмаса (админ/импорт) — жорийси қолади.
    if (offer.packQty == null) patch.packKind = null;
    else if (offer.packKind !== undefined) patch.packKind = offer.packKind || null;
    // Қолдиқ устидан ёзилмасин (эга 2026-12-03 аудит): ҳамкор формани очганда кўрган миқдорни (stockSeen) ўзгартирмаган
    // бўлса — жорий қолдиқ сақланади (орада сотилгани «тикланиб» ортиқча сотув бўлмасин). Ўзгартирган бўлса — янги миқдор.
    const stockKept = !!(partner && cur && stockSeen != null && toMilli(stockSeen) === toMilli(offer.stock));
    if (stockKept) patch.stock = cur.stock == null ? null : fromMilli(Math.max(0, toMilli(Number(cur.stock)) || 0));
    // Қолдиқ базаси (эга 2026-12-03): сотувчи киритган миқдор — «20 % қолди» огоҳлантириши шундан ҳисобланади.
    if (!stockKept && (!cur || toMilli(Number(cur.stock)) !== toMilli(offer.stock))) Object.assign(patch, { smStockBase: patch.stock, smLowStockAlerted: false });
    if (cur && cur.smDeleted === true) Object.assign(patch, { smDeleted: false, smDeletedAt: null });
    // Деҳқон қўшимчалари: ҳамкор ёзса — тўлиқ (йўқ = null, эски қиймат қолмасин); админ/импорт — фақат юборилганлари
    // (эски админ экрани юбормаса деҳқон қадоқлари ўчиб кетмасин).
    const extras = {
      smHarvestYear: offer.smHarvestYear != null ? offer.smHarvestYear : null,
      smPacks: offer.smPacks != null ? offer.smPacks.map((v) => fromMilli(toMilli(v))) : null,
      smMinQty: offer.smMinQty != null ? fromMilli(toMilli(offer.smMinQty)) : null,
    };
    for (const k of farmerDirect.EXTRA_KEYS) if (partner || offer[k] !== undefined) patch[k] = extras[k];
    // Оммавий сотувчи нусхаси (хўжалик номи, ҳудуд, шартнома муддати) — фақат шартномаси бор ҳамкор (40-банд: рақам/скан йўқ).
    if (partner) patch.smSeller = contract ? farmerDirect.sellerSnapshot(contract, todayKey) : null;
    if (offer.imageUrls != null) {
      patch.imageUrls = offer.imageUrls;
      patch.imageUrl = offer.imageUrls[0] || '';
    } else if (offer.imageUrl != null) {
      patch.imageUrl = offer.imageUrl;
      patch.imageUrls = offer.imageUrl ? [offer.imageUrl] : [];
    }
    if (!offerHasPhoto(patch, cur)) throw fail('invalid-argument', 'PHOTO_REQUIRED', { productId });
    // Гуруҳ хусусиятлари (эга 2026-12-01): юборилган (ёки юборилмаса — сақланган) қийматлар гуруҳ таърифига кўра;
    // мажбурийси йўқ — ATTR_REQUIRED. Гуруҳ ўзгарса — эски гуруҳнинг калитлари ташланади.
    const sameGroup = cur && cur.smGroupId === group.id;
    const attrSrc = offer.smAttrs !== undefined ? offer.smAttrs : (sameGroup ? cur.smAttrs : undefined);
    const ac = checkOfferAttrs(group.attrs, attrSrc);
    if (!ac.ok) throw fail('invalid-argument', ac.errors.some((e) => e.startsWith('ATTR_REQUIRED')) ? 'ATTR_REQUIRED' : 'ATTRS_INVALID', { errors: ac.errors });
    patch.smAttrs = ac.attrs;
    if (imp) {
      patch.smImageSrc = imp.imageSrc || '';
      patch.smImportBatchId = imp.batchId;
    }
    if (partner) {
      // Расм фақат AVA омборидан (эга 2026-12-03 аудит): ташқи сайт ҳаволаси қабул қилинмайди. Импорт расмни ўзи
      // юклаб AVA омборига қайта сақлайди (supermarket_import writeRow) — у ерда текширув шарт эмас.
      const urls = Array.isArray(patch.imageUrls) ? patch.imageUrls : [];
      if (!imp && (offer.imageUrls != null || offer.imageUrl != null)) {
        for (const u of urls) if (!ownStorageUrl(u)) throw fail('invalid-argument', 'IMAGE_URL_INVALID', { productId });
      }
      // Тасдиқлангандан кейин мазмун ўзгарса — қайта текширув (эга 2026-12-03 «қайта текшир»). Нарх/миқдор/ҳолат — йўқ.
      let moderation = nextModeration(cur && cur.smModeration, autoApprove === true);
      if (cur && moderation === 'approved' && autoApprove !== true && OFFER_CONTENT_KEYS.some((k) => has(patch, k)
          && stableStringify(cur[k] === undefined ? null : cur[k]) !== stableStringify(patch[k] === undefined ? null : patch[k]))) {
        moderation = 'pending';
      }
      // Қолдиқ 0 — «фаол» бўлиб қайтмасин (аудит): тизим «тугади» қилади, миқдор киритилса ўзи фаоллашади.
      const partnerStatus = offer.smStatus;
      const zeroStock = patch.stock != null && (toMilli(Number(patch.stock)) || 0) <= 0;
      Object.assign(patch, {
        smPartnerKey: partner.key, smPartnerStatus: partnerStatus, smModeration: moderation,
        smStatus: effectiveSmStatus(moderation, partnerStatus),
      });
      if (zeroStock && patch.smStatus === 'active') Object.assign(patch, { smStatus: 'out_of_stock', smAutoOutOfStock: true });
      if (cur && cur.smModeration === 'rejected') patch.smModerationReason = '';
      // Вилоят бўйича кўриниш (эга 2026-12-03): таклиф вилояти — ҳамкор манзилидан (клиентдан эмас, 18-банд).
      if (partner.regionId) patch.smRegionId = partner.regionId;
      // Биринчи марта сотувга чиққанда — битта «Намуна» олиб ташланади (эга 2026-12-03). Ўқиш — ёзишлардан олдин.
      if (patch.smStatus === 'active' && !(cur && cur.smSampleRetireDone === true)) {
        Object.assign(patch, await retireSampleTx(t, { groupId: group.id, productId, actor }));
      }
    } else if (cur && cur.smPartnerKey) {
      // Админ ҳамкор таклифини таҳрирлади (тўлиқ назорат): ҳолат — админники, ҳамкор белгиси сақланади.
      patch.smPartnerStatus = offer.smStatus;
    }
    const prevCost = costSnap.exists ? (costSnap.data() || {}) : null;
    const costChanged = !!cost && (!prevCost || prevCost.purchasePrice !== cost.purchasePrice || prevCost.supplier !== cost.supplier);
    // Импорт: ҳеч нарса ўзгармаган қатор — ёзилмайди (қайта юклаш идемпотент, аудит шовқини йўқ).
    if (imp && cur && !costChanged && !patch.__sampleRef && IMPORT_COMPARE_KEYS.every((k) => stableStringify(cur[k] === undefined ? null : cur[k]) === stableStringify(patch[k] === undefined ? null : patch[k]))) {
      return { created: false, priceChanged: false, costChanged: false, unchanged: true };
    }
    const priceChanged = !cur || cur.price !== offer.price;
    if (priceChanged) patch.priceUpdatedAt = ts();
    // Мажбурият 4 (эга 2026-11-29): олдинги нарх — кафолат муддатида кўрган харидор эски нархда олади (resolveSeenPrice).
    if (priceChanged && cur && Number.isInteger(cur.price)) patch.smPrevPrice = cur.price;
    if (!cur) {
      // Эски Улгуржи/«Тавсия»/бозор лентаси `active == true` ни кутади — супермаркет таклифи у ерга тушмасин.
      Object.assign(patch, { active: false, showInMarket: false, featuredOnHome: false, sortOrder: 0, createdAt: ts() });
    }
    if (has(patch, '__sampleRef')) writeRetiredSample(t, patch, { productId, actor });
    t.set(ref, patch, { merge: true });
    if (partner && !cur) t.set(partnerRef, { partnerKey: partner.key, sellerId: partner.id, companyName: partner.companyName || '', createdAt: ts() });
    const src = { ...(imp ? { source: 'import', batchId: imp.batchId } : {}), ...(partner ? { partnerKey: partner.key } : {}) };
    if (priceChanged) {
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'supermarket_offer_price', actor, target: `${PRODUCTS}/${productId}`,
        oldPrice: cur && Number.isInteger(cur.price) ? cur.price : null, newPrice: offer.price, ...src, at: ts(),
      });
    }
    if (costChanged) {
      t.set(costRef, { purchasePrice: cost.purchasePrice, supplier: cost.supplier, updatedAt: ts(), updatedBy: actor });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'supermarket_offer_cost', actor, target: `${PRODUCTS}/${productId}`,
        oldPurchasePrice: prevCost && Number.isInteger(prevCost.purchasePrice) ? prevCost.purchasePrice : null,
        newPurchasePrice: cost.purchasePrice,
        supplierChanged: !prevCost || prevCost.supplier !== cost.supplier, ...src, at: ts(),
      });
    }
    return { created: !cur, priceChanged, costChanged, unchanged: false };
  }

  // ── 4. Буюртма ──
  function parseAddress(a) {
    if (!isPlainObject(a)) return null;
    const str = (v, max) => (typeof v === 'string' ? v.trim().slice(0, max) : '');
    const districtId = str(a.districtId, 40);
    const phone = String(a.phone || '').replace(/\D/g, '');
    if (!DISTRICT_RE.test(districtId) || phone.length < 9 || phone.length > 12) return null;
    const out = {
      districtId,
      mahalla: str(a.mahalla, LIMITS.addressPart),
      street: str(a.street, LIMITS.addressPart),
      house: str(a.house, 40),
      landmark: str(a.landmark, LIMITS.landmark),
      phone: canonicalUid(phone),
    };
    const lat = Number(a.lat);
    const lng = Number(a.lng);
    if (a.lat != null && a.lng != null && Number.isFinite(lat) && Number.isFinite(lng)
        && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && !(lat === 0 && lng === 0)) {
      out.lat = lat;
      out.lng = lng;
    }
    return out;
  }
  function parseItems(raw) {
    if (!Array.isArray(raw) || raw.length < 1 || raw.length > LIMITS.items) return { code: 'INVALID_REQUEST' };
    const items = [];
    const seen = new Set();
    for (const it of raw) {
      const productId = isPlainObject(it) && typeof it.productId === 'string' ? it.productId.trim() : '';
      if (!productId || productId.length > 128 || productId.includes('/')) return { code: 'INVALID_REQUEST' };
      if (seen.has(productId)) return { code: 'DUPLICATE_ITEM', productId };
      seen.add(productId);
      const qMilli = toMilli(it.qty);
      if (qMilli == null || qMilli <= 0 || qMilli > LIMITS.qtyMilliMax) return { code: 'QTY_STEP_INVALID', productId };
      // seenPrice — харидор кўрган нарх (ихтиёрий; фақат деҳқон таклифида — мажбурият 4, resolveSeenPrice).
      const seenPrice = it.seenPrice == null ? null : it.seenPrice;
      if (seenPrice != null && (!Number.isInteger(seenPrice) || seenPrice <= 0 || seenPrice > LIMITS.priceMax)) return { code: 'INVALID_REQUEST', productId };
      items.push({ productId, qMilli, seenPrice });
    }
    return { items };
  }

  /**
   * Супермаркет буюртмасида бонус режаси — буюртма (placeSupermarketOrder) ВА тўлов экрани олдиндан ҳисоби
   * (previewSupermarketIncentive) учун ЯГОНА йўл (эга 2026-12-25 «тўлов экранини тузат»: экран min(бонус, товар) кўрсатарди —
   * 50% қоидасини, энг кам буюртмани ва сарф тўхташини билмасди). [get] — `(ref) => t.get(ref)` ёки `(ref) => ref.get()`;
   * [grantDocs] — ҳисоб ҳужжати id'си бўйича ФАОЛ грантлар; [goods] — товарлар суммаси (етказиш ҳақи кирмайди).
   * → { grants (режага кирган грантлар), plan }.
   */
  async function smIncentivePlan(get, userDocId, userData, grantDocs, goods) {
    const grants = hol().supermarketGrants(grantDocs, goods);
    // «AVA оилавий бонус» (эга 2026-12-24 D5): буюртма товарларининг ≤50% — БАРЧА грантлар бирга; энг кам буюртма — конфигдан
    const fb = require('./family_bonus');
    const rules = await fb.readSpendRules(get, db, userDocId, userData);
    return { grants, plan: fb.planWithRules(grants, [{ category: hol().BONUS_BUCKET, total: goods }], now(), rules, goods) };
  }

  /**
   * Тўлов экрани учун бонус олдиндан ҳисоби (ёзув йўқ): data { goodsTotal } → { ok, incentiveTotal }.
   * [goodsTotal] — илова ҳисоблаган товарлар суммаси: ФАҚАТ кўрсатиш учун (буюртмада нархни сервер ўзи ҳисоблайди —
   * мижоз юборган суммага ишонилмайди). Ҳисоб буюртмадаги билан бир функция ([smIncentivePlan]).
   * Ўқиш: ҳисоб ҳужжати (1–2) + фаол грантлар сўрови + (супермаркет гранти бўлса) бонус конфиги.
   */
  exportsObj.previewSupermarketIncentive = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = callerUidOrThrow(context);
    const goods = data ? data.goodsTotal : undefined;
    if (!Number.isSafeInteger(goods) || goods < 0) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'goodsTotal' });
    try {
      const user = goods > 0 ? await userDocRef(uid) : null;
      let total = 0;
      if (user) {
        const gSnap = await db.collection('incentive_grants').where('uid', '==', user.ref.id).where('status', '==', 'active').get();
        // Супермаркет гранти йўқ — конфиг ўқилмайди (кўпчилик харидорда бонус йўқ).
        if (hol().supermarketGrants(gSnap.docs, goods).length) {
          total = (await smIncentivePlan((ref) => ref.get(), user.ref.id, user.data, gSnap.docs, goods)).plan.total;
        }
      }
      log({ action: 'previewSupermarketIncentive', result: 'ok', userTail: uid.slice(-4), applies: total > 0, duration: Date.now() - started });
      return { ok: true, incentiveTotal: total };
    } catch (e) {
      return rethrow(e, 'previewSupermarketIncentive', { userTail: uid.slice(-4), duration: Date.now() - started });
    }
  });

  exportsObj.placeSupermarketOrder = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = callerUidOrThrow(context);
    const d = data || {};
    const clientRequestId = typeof d.clientRequestId === 'string' ? d.clientRequestId.trim() : '';
    if (!CLIENT_REQ_RE.test(clientRequestId)) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'clientRequestId' });
    const idemRef = db.collection(IDEM).doc(`sm_order_${uid}_${clientRequestId}`);
    const prior = await idemRef.get();
    if (prior.exists) return { ...(prior.data().result || {}), duplicate: true };

    const parsed = parseItems(d.items);
    if (parsed.code) throw fail('invalid-argument', parsed.code, parsed.productId ? { productId: parsed.productId } : {});
    const address = parseAddress(d.address);
    if (!address) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'address' });
    // Сана: эски клиент — day ('today'|'tomorrow'); янги — deliveryDate 'YYYY-MM-DD' (бугун..+14 кун, эга 2026-11-26).
    const deliveryDate = d.deliveryDate == null ? null : String(d.deliveryDate);
    const day = deliveryDate == null ? String(d.day || '') : '';
    // Эга 2026-11-28: slotId ИХТИЁРИЙ — йўқ бўлса имкон қадар тез (бугун) ёки deliveryDate куни (совға/байрам).
    // Эски клиент (slotId + day/deliveryDate) — аввалги текширув.
    const slotId = d.slotId == null || d.slotId === '' ? '' : String(d.slotId);
    if (slotId) {
      if ((deliveryDate == null ? !DAYS.includes(day) : !hol().validDateKey(deliveryDate)) || !SLOT_ID_RE.test(slotId)) {
        throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'slot' });
      }
    } else if ((deliveryDate != null && !hol().validDateKey(deliveryDate)) || (d.day != null && d.day !== '' && !DAYS.includes(day))) {
      throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'deliveryDate' });
    }
    // 3-босқич: буюртма манбаи (аналитика учун; эски клиент юбормайди → 'catalog').
    const origin = d.origin == null ? 'catalog' : d.origin;
    if (!ORDER_ORIGINS.includes(origin)) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'origin' });
    const occasionId = d.occasionId == null ? null : d.occasionId;
    const basketId = d.basketId == null ? null : d.basketId;
    if ((occasionId != null && (typeof occasionId !== 'string' || !ID_RE.test(occasionId)))
        || (basketId != null && (typeof basketId !== 'string' || !ID_RE.test(basketId)))) {
      throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'occasion' });
    }
    // Совға (эга 2026-11-26): олувчи исми/телефони/хабар; нарх олувчига кўрсатилмайди (hidePrice).
    const giftParsed = hol().parseGift(d.gift, canonicalUid);
    if (giftParsed.code) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'gift' });
    const gift = giftParsed.gift;
    // Тўлов усули (эга 2026-12-08): 'wallet' — аввалгидек (сукут, эски клиент); 'on_delivery' — буюртмада ҲЕЧ НАРСА
    // ечилмайди, курьер якуний суммани (тортишдан кейин) нақд/карта олади (мавжуд courierSubmitPayment, cashDue).
    // Эга 2026-12-22: 'on_delivery' — янги буюртмада рад (эски APK учун аниқ код); қуйидаги `onDelivery` энди доим false.
    const paymentMethod = d.paymentMethod == null ? 'wallet' : d.paymentMethod;
    if (SM_REMOVED_PAYMENT_METHODS.includes(paymentMethod)) {
      log({ action: 'placeSupermarketOrder', result: 'error', errorCode: 'ON_DELIVERY_REMOVED', userId: uid });
      throw fail('failed-precondition', 'ON_DELIVERY_REMOVED');
    }
    if (!SM_PAYMENT_METHODS.includes(paymentMethod)) throw fail('invalid-argument', 'PAYMENT_METHOD_INVALID', { allowed: SM_PAYMENT_METHODS });
    const onDelivery = paymentMethod === 'on_delivery';
    // Совғада олувчи нархни кўрмайди (hidePrice) — у тўлай олмайди: совға фақат ҳамёндан (эга қарори кутилмоқда).
    if (onDelivery && gift) throw fail('failed-precondition', 'ON_DELIVERY_NOT_FOR_GIFT');
    // Рағбат (бонус) — фақат ҳамён йўлида (бугунгидек); «олиб келганда тўлаш»да қўлланмайди (эга қарори кутилмоқда).
    const useIncentive = d.useIncentive === true && !onDelivery;

    const { settings, feeConfig, user } = await loadGateContext(uid);
    if (!user) throw fail('not-found', 'USER_NOT_FOUND');
    // Совға олувчи — фақат AVA фойдаланувчиси (эга 2026-12-03): топшириш кодини ўз иловасида кўради.
    if (gift && !(await userDocRef(canonicalUid(gift.recipientPhone)))) throw fail('failed-precondition', 'GIFT_RECIPIENT_NOT_USER');
    // Эга 2026-12-22 (тезлик): `user` — шу uid учун userDocRef → дарвоза `users`ни қайта ўқимайди ([gateGeoOfUser]).
    const gate = await supermarketGate(db, { uid, districtId: address.districtId, requireDistrict: true, nowMs: now(), role: String(user.data.role || 'user'), geo: gateGeoOfUser(user) });
    if (!gate.allowed) {
      log({ action: 'placeSupermarketOrder', result: 'refused', errorCode: gate.reason, userTail: uid.slice(-4) });
      throw fail('failed-precondition', gate.reason);
    }
    const todayKey = tashkentParts(now()).dateKey;
    let slot;
    if (slotId) {
      const slotList = deliveryDate == null ? (availableSlots(settings, now())[day] || []) : hol().slotsForDate(settings, now(), deliveryDate);
      slot = slotList.find((s) => s.id === slotId);
      if (!slot) throw fail('failed-precondition', 'SLOT_UNAVAILABLE');
    } else {
      // Имкон қадар тез (бугун) ёки танланган кун; slot.date — статистика/эслатмалар/PII тозалаш асоси (ўзгармаган).
      const date = deliveryDate || (day === 'tomorrow' ? hol().addDays(todayKey, 1) : todayKey);
      const ahead = hol().daysBetween(todayKey, date);
      if (ahead < 0 || ahead > hol().MAX_AHEAD_DAYS) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'deliveryDate' });
      slot = { id: date === todayKey ? 'asap' : 'date', date, asap: date === todayKey };
    }
    const aheadDays = hol().daysBetween(todayKey, slot.date);
    const slotDay = DAYS[aheadDays] || 'scheduled';
    const hold = holdSpecOfSettings(settings);
    if (!feeConfig) {
      console.error(JSON.stringify({ module: MODULE, action: 'placeSupermarketOrder', result: 'denied', errorCode: 'TARIFF_NOT_CONFIGURED' }));
      throw fail('failed-precondition', 'TARIFF_NOT_CONFIGURED');
    }
    const feePercent = feeConfig.percent;
    const feeBp = feeConfig.bps;
    // Деҳқон буюртмаси учун (эга 2026-11-29): созлама + харидор тумани вилояти (geo_districts.regionId — статик, транзакциядан ташқарида).
    // Воситачилик ҳақи ставкалари + йўналишлар (эга 2026-12-03) — муҳр учун, транзакциядан ташқарида (версия муҳрланади).
    const [farmerSettings, buyerDistrictSnap, commissionRates, taxForCommission, serviceRegions] = await Promise.all([
      loadFarmerSettings(),
      db.collection('geo_districts').doc(address.districtId).get(),
      loadCommissionRates(),
      db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]).get(),
      loadServiceRegions(),
    ]);
    // Хизмат вилояти (эга 2026-12-03): туман вилояти ёки админ бириктирган яқинроқ вилоят.
    const buyerGeoRegion = buyerDistrictSnap.exists ? String((buyerDistrictSnap.data() || {}).regionId || '') : '';
    const buyerRegionId = buyerGeoRegion ? smPartners.serviceRegionOf(address.districtId, buyerGeoRegion, serviceRegions) : '';
    const role = String(user.data.role || 'user');
    const orderRef = db.collection(ORDERS).doc();
    const userRef = user.ref;

    let dup = null;
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const idemSnap = await t.get(idemRef);
        if (idemSnap.exists) { dup = idemSnap.data().result || {}; return null; }
        const refs = parsed.items.map((it) => db.collection(PRODUCTS).doc(it.productId));
        const snaps = await Promise.all(refs.map((r) => t.get(r)));
        const products = {};
        snaps.forEach((s, i) => { products[parsed.items[i].productId] = s.exists ? (s.data() || {}) : null; });
        // «AVA устамаси» (эга 2026-12-07): устама созламаси ШУ транзакцияда ўқилади; таклиф нархи ХАРИДОР нархига ўгирилади
        // (ҳужжатга ёзилмайди) — seenPrice текшируви, деҳқон кафолати, қатор суммаси ва ечим шу нархдан. Ҳамкор нархи
        // `_partnerPrice`да (partner_lines, воситачилик ҳақи — ўзгармаган). Клиент нархига ишонилмайди (18-банд).
        const markupSnap = await t.get(db.collection(smMarkup.MARKUP_DOC[0]).doc(smMarkup.MARKUP_DOC[1]));
        const markupCfg = smMarkup.markupOf(markupSnap.exists ? markupSnap.data() : null);
        for (const pid of Object.keys(products)) products[pid] = smMarkup.applyMarkupToOffer(markupCfg, pid, products[pid]);
        // Ҳамкор таклифлари: ички сотувчи ID (private/partner) — фақат ёзув учун (ўқиш ёзишдан олдин).
        const partnerSellers = {};
        const pRefs = parsed.items.filter((it) => products[it.productId] && products[it.productId].smPartnerKey)
          .map((it) => refs[parsed.items.indexOf(it)].collection('private').doc('partner'));
        for (const ps of await Promise.all(pRefs.map((r) => t.get(r)))) {
          const x = ps.exists ? (ps.data() || {}) : {};
          if (x.partnerKey && x.sellerId) partnerSellers[x.partnerKey] = x.sellerId;
        }
        // Ҳамкор профиллари (эга 2026-12-03, 2-босқич): олиш нуқтаси (харитадаги жой) ва номи — курьер ва ҳамкор бўлаги учун.
        // Эски (рўйхатдан ўтмаган) сотувчи — wholesale_sellers манзили; ҳеч бири бўлмаса — нуқтасиз (диспетчер ҳал қилади).
        const partnerProfiles = {};
        for (const [key, sellerId] of Object.entries(partnerSellers)) {
          const [pSnap, wSnap] = await Promise.all([t.get(db.collection(PARTNERS).doc(sellerId)), t.get(db.collection(SELLERS).doc(sellerId))]);
          // Тўхтатилган / чиқиб кетган ҳамкор (эга 2026-12-03): таклифларни яшириш алоҳида (fan-out) — у ярим қолса ҳам
          // буюртма шу ерда рад этилади (ягона ишончли текширув — транзакция ичида).
          // Эга 2026-12-03 аудит «тузат»: янги офертани ҳали қабул қилмаган ҳамкор ҳам сотмайди (partnerActive) — акс ҳолда
          // буюртмани кабинетдан очолмайдиган ҳамкорга буюртма тушарди.
          if (pSnap.exists && !smPartners.partnerActive(pSnap.data() || {})) {
            const it = parsed.items.find((x) => products[x.productId] && products[x.productId].smPartnerKey === key);
            throw fail('failed-precondition', 'PRODUCT_UNAVAILABLE', { productId: it ? it.productId : '' });
          }
          partnerProfiles[key] = { sellerId, ...(pSnap.exists ? pSnap.data() : (wSnap.exists ? wSnap.data() : {})) };
        }
        // Вилоят бўйича (эга 2026-12-03): ҳамкор таклифи фақат ўз вилоятига. Вилояти ёзилмаган эски таклиф — ўтказилади (26-банд).
        for (const it of parsed.items) {
          const pd = products[it.productId];
          const offerRegion = pd && pd.smPartnerKey ? String(pd.smRegionId || '') : '';
          if (offerRegion && offerRegion !== buyerRegionId) throw fail('failed-precondition', 'OFFER_REGION_MISMATCH', { productId: it.productId });
        }
        // ── «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29) ──
        // Эга 2026-11-29: сават БЎЛИНМАЙДИ — битта буюртма, битта тўлов; ҳар деҳқон қатори алоҳида текширилади,
        // сотувчилар бўйича тақсимлаш — кейин (private/partner_lines ҳар қаторда сотувчини сақлайди).
        // Эга 2026-12-07 «гуруч ҳам оддий маҳсулот»: деҳқон гуруҳидаги ҳамкор қатори — деҳқон шартлари билан ФАҚАТ
        // кучдаги шартнома бўлса (транзакцияда ўқилади); шартномасиз / тўхтатилган / муддати ўтган — оддий қатор
        // (мавжуд %, оддий қоидалар). Аввал бундай қатор FARMER_CONTRACT_INACTIVE билан рад этиларди.
        const candidates = farmerDirect.planFarmerOrder(parsed.items, products, farmerSettings);
        const contractOf = {};
        for (const key of candidates.partnerKeys) {
          const sellerId = partnerSellers[key];
          const cSnap = sellerId ? await t.get(db.collection(farmerDirect.CONTRACTS).doc(sellerId)) : null;
          const contract = cSnap && cSnap.exists ? (cSnap.data() || {}) : null;
          if (farmerDirect.contractActive(contract, todayKey)) contractOf[key] = { sellerId, contract };
        }
        const fPlan = farmerDirect.planFarmerOrder(parsed.items, products, farmerSettings, new Set(Object.keys(contractOf)));
        let farmer = null;
        let pricedProducts = products;
        if (fPlan.farmer) {
          if (!farmerDirect.farmerDirectOpen(farmerSettings, { uid, role })) throw fail('failed-precondition', 'FARMER_DIRECT_CLOSED');
          const contracts = {};
          for (const key of fPlan.partnerKeys) {
            const { sellerId, contract } = contractOf[key];
            // Вилоят ичида етказиш — AVA курьери (эга 2026-11-29).
            const pk = contract.pickup || {};
            const farmRegion = smPartners.serviceRegionOf(String(pk.districtId || ''), String(pk.regionId || ''), serviceRegions);
            if (!buyerRegionId || buyerRegionId !== farmRegion) throw fail('failed-precondition', 'REGION_NOT_SERVED', { partnerKey: key });
            contracts[key] = { sellerId, contract };
          }
          pricedProducts = { ...products };
          const honored = [];
          for (const it of parsed.items) {
            if (!fPlan.farmerIds.has(it.productId)) continue;
            const pd = products[it.productId];
            const mq = farmerDirect.minQtyProblem(pd, it.qMilli);
            if (mq) throw fail('failed-precondition', 'MIN_QTY', { productId: it.productId, min: mq.min });
            const changedAtMs = pd.priceUpdatedAt && typeof pd.priceUpdatedAt.toMillis === 'function' ? pd.priceUpdatedAt.toMillis() : NaN;
            const r = farmerDirect.resolveSeenPrice({
              current: pd.price, prev: pd.smPrevPrice, changedAtMs, seen: it.seenPrice, nowMs: now(), graceMin: farmerSettings.priceGraceMin,
            });
            if (!r.ok) throw fail('failed-precondition', 'PRICE_CHANGED', { productId: it.productId, price: r.price });
            // Эски нарх кафолати: харидор эски ХАРИДОР нархини, ҳамкор эски ҲАМКОР нархини олади (устама — эга 2026-12-07).
            if (r.price !== pd.price) {
              pricedProducts[it.productId] = { ...pd, price: r.price, ...(r.honoredOld && Number.isInteger(pd._partnerPrevPrice) ? { _partnerPrice: pd._partnerPrevPrice } : {}) };
            }
            if (r.honoredOld) honored.push({ productId: it.productId, price: r.price, current: pd.price });
          }
          farmer = { contracts, honored };
        }
        // Нарх ошди (эга 2026-12-03 «тузат»): оддий қаторда ҳам харидор кўрган нарх (seenPrice) текширилади — ОШГАН бўлса
        // буюртма тўхтайди (жимгина қиммат ечилмасин), арзонлашган бўлса — жорий (арзон) нарх. Эски клиент юбормайди — аввалгидек.
        for (const it of parsed.items) {
          if (fPlan.farmerIds.has(it.productId) || it.seenPrice == null) continue;
          const pd = products[it.productId];
          if (pd && Number.isInteger(pd.price) && pd.price > it.seenPrice) {
            throw fail('failed-precondition', 'PRICE_CHANGED', { productId: it.productId, price: pd.price });
          }
        }
        // Энг кам буюртма (эга 2026-12-03 «тузат»: заводлар учун ҳам) — ҳар қандай ҳамкор таклифида (деҳқонники юқорида).
        for (const it of parsed.items) {
          if (fPlan.farmerIds.has(it.productId)) continue;
          const pd = products[it.productId];
          const mq = pd && pd.smPartnerKey ? farmerDirect.minQtyProblem(pd, it.qMilli) : null;
          if (mq) throw fail('failed-precondition', 'MIN_QTY', { productId: it.productId, min: mq.min });
        }
        const userSnap = await t.get(userRef);
        // Деҳқон қатори бор — { bp, farmerBp } (оддий қаторларга мавжуд %, деҳқонникига AVA хизмат ҳақи); йўқ — эски сон.
        const usedFeeBp = farmer ? { bp: feeBp, farmerBp: farmerSettings.feeBps } : feeBp;
        const priced = priceSupermarketOrder({ items: parsed.items, products: pricedProducts, feeBp: usedFeeBp, hold, farmerIds: fPlan.farmerIds });
        if (!priced.ok) throw fail('failed-precondition', priced.code, priced.details);
        // Рағбат (қариндошлар бонуси, эга 2026-11-26): фақат `supermarket` туркумли грантлар, minOrderAmount ≤ goods,
        // фақат маҳсулот суммасидан (етказиш ҳақи — ҳамёндан). Мавжуд рағбат тизимининг computeIncentivePlan'и.
        // БАРЧА супермаркет буюртмаларида (эга 2026-11-27, фақат байрам эмас) ва барча телефон шаклларида: грант `uid` —
        // ҳисоб ҳужжати id'си (users/998… ёки эски 9 хонали; holiday.js grantRelativesBonus), сарф ҳам шу ҳужжатга.
        let incentiveGrants = [];
        let plan = { total: 0, perGrant: [] };
        if (useIncentive) {
          const gSnap = await t.get(db.collection('incentive_grants').where('uid', '==', userRef.id).where('status', '==', 'active'));
          // Режа — тўлов экрани олдиндан ҳисоби билан ЯГОНА йўл ([smIncentivePlan]): кўрсатилган = ечилган.
          ({ grants: incentiveGrants, plan } = await smIncentivePlan((ref) => t.get(ref), userRef.id, userSnap.data(), gSnap.docs, priced.goods));
        }
        const incentiveApplied = plan.total;
        // «Олиб келганда тўлаш» (эга 2026-12-08): ечим ва ушлаб туриш ЙЎҚ — курьерга тўланадиган сумма = маҳсулот + етказиш
        // (тортиш ушлаб туриши кирмайди; тортилгач cashDue қайта ҳисобланади — adjustOrder).
        const cashDue = onDelivery ? priced.goods + priced.fee : 0;
        const walletDebit = onDelivery ? 0 : priced.hold - incentiveApplied;
        const balance = parseInt(String((userSnap.data() || {}).bonusBalance ?? 0), 10) || 0;
        if (balance < walletDebit) throw fail('failed-precondition', 'INSUFFICIENT_BALANCE', { required: walletDebit, balance });
        const bonusCtx = onDelivery ? null : await settlementLedger.prepareBonusInTx(t, db, userRef.id, { idempotencyKey: `sm_order_${orderRef.id}` });

        // ── ёзишлар ──
        priced.stockOps.forEach((op, i) => {
          t.update(refs[i], { stock: fromMilli(op.newStockMilli), ...(op.newStockMilli === 0 ? { smStatus: 'out_of_stock', smAutoOutOfStock: true } : {}) });
        });
        if (walletDebit > 0) {
          // Журнал бор, буюртма эса янги — аномалия: аввал bonusBalance журналсиз ечиларди, энди рад.
          if (bonusCtx.jExists) throw fail('failed-precondition', 'INVALID_REQUEST', { errorCode: 'JOURNAL_EXISTS' });
          // Ягона ёзиш йўли (W-1): журнал + bonusBalance (мутлақ, шу транзакцияда ўқилган) + wallet_ledger.
          settlementLedger.walletPost(t, bonusCtx, {
            delta: -walletDebit, kind: 'order_wallet', refType: 'order', refId: orderRef.id,
            meta: { module: 'platform', subtype: 'supermarket', orderTotal: walletDebit, walletDebit, cashDue: 0, ...(incentiveApplied > 0 ? { incentiveApplied, grossTotal: priced.hold } : {}) },
            postedBy: userRef.id, postedRole: 'client',
            nextBalance: balance - walletDebit,
            walletLedgerType: 'purchase_debit',
            walletLedger: {
              module: 'platform', refType: 'order', refId: orderRef.id,
              meta: { orderTotal: walletDebit, cashDue: 0, subtype: 'supermarket', weighHold: priced.extras, ...(incentiveApplied > 0 ? { incentiveApplied } : {}) },
              createdBy: 'client',
            },
          });
        }
        if (incentiveApplied > 0) incentivesLib.applyIncentiveSpendInTx(t, db, admin, { uid: userRef.id, grants: incentiveGrants, plan, orderId: orderRef.id });
        const addrText = [address.mahalla, address.street, address.house, address.landmark].filter(Boolean).join(', ');
        const order = {
          type: 'platform',
          subtype: 'supermarket',
          userName: String(user.data.name || user.data.fullName || '').trim().slice(0, 80),
          userPhone: uid,
          phone: uid,
          // Совғада — олувчи телефони (курьер мавжуд қоида бўйича буюртмадан ўқийди; харидор ўзи киритган).
          contactPhone: gift ? gift.recipientPhone : address.phone,
          address: addrText.slice(0, 300),
          addressParts: address,
          districtId: address.districtId,
          ...(user.data.regionId ? { regionId: String(user.data.regionId) } : {}),
          items: priced.lines,
          inventoryDecrements: [],
          itemsTotal: priced.goods,
          deliveryFee: priced.fee,
          // deliveryFee — жами (оддий + деҳқон қаторлари AVA хизмат ҳақи); тафсилот — feeBreakdown, ставка — farmerFeePercent.
          deliveryFeePercent: feePercent,
          deliveryFeeVersion: feeConfig.version,
          // Муҳр (9-банд): ставка bps + яхлитлаш — кейинги қайта ҳисоб (тортиш/алмаштириш) шу билан.
          weighHoldPercent: hold.bps / 100,
          weighHoldBps: hold.bps,
          holdRounding: hold.rounding,
          weighHold: onDelivery ? 0 : priced.extras,
          smHold: onDelivery ? 0 : priced.hold,
          tariffVersion: farmer ? farmerDirect.TARIFF_VERSION : TARIFF_VERSION,
          total: onDelivery ? cashDue : walletDebit,
          balanceApplied: walletDebit,
          walletUserDocId: userRef.id,
          cashDue,
          cashPaid: 0,
          status: 'new',
          fulfillmentStatus: 'pending',
          // «Олиб келганда тўлаш»: 'unpaid' — курьер мавжуд «Пулни олдим» (courierSubmitPayment) билан 'paid' қилади.
          paymentStatus: onDelivery ? 'unpaid' : 'paid',
          paymentMethod,
          ...(onDelivery ? { payOnDelivery: true } : {}),
          paidAmount: walletDebit,
          ...(onDelivery ? {} : { paidAt: ts() }),
          fulfillmentMode: 'delivery',
          slot: slot.startMin != null
            ? { id: slot.id, day: slotDay, date: slot.date, startMin: slot.startMin, endMin: slot.endMin, names: slot.names }
            : { id: slot.id, day: slotDay, date: slot.date, asap: slot.asap === true },
          deliveryDate: slot.date,
          smClientRequestId: clientRequestId,
          smOrigin: origin,
          ...(occasionId ? { smOccasionId: occasionId } : {}),
          ...(basketId ? { smBasketId: basketId } : {}),
          smAdjustSeq: 0,
          smWeighPending: priced.lines.some((l) => l.weighed),
          // Топшириш коди талаб қилинади (эга 2026-12-03); эски буюртмаларда йўқ — курьер кодсиз якунлайди (26-банд).
          smDeliveryCodeRequired: true,
          createdAt: ts(),
          statusUpdatedAt: ts(),
        };
        if (address.lat != null) { order.lat = address.lat; order.lng = address.lng; }
        if (farmer) {
          // Харидорга: кимдан (хўжалик, мақом, ҳудуд); курьерга: олиш жойлари (шартнома мажбурияти 2 — деҳқон розилиги
          // билан). Битта буюртмада бир нечта деҳқон бўлиши мумкин (эга 2026-11-29: сават бўлинмайди).
          order.smFarmers = fPlan.partnerKeys.map((key) => {
            const c = farmer.contracts[key].contract;
            const p = c.pickup || {};
            return {
              partnerKey: key, farmName: String(c.farmName || '').slice(0, 120), sellerType: c.sellerType,
              regionId: String(p.regionId || ''), districtId: String(p.districtId || ''), obligationsVersion: c.obligationsVersion || farmerDirect.OBLIGATIONS_VERSION,
              productIds: parsed.items.filter((it) => products[it.productId].smPartnerKey === key).map((it) => it.productId),
            };
          });
          order.smPickups = fPlan.partnerKeys.map((key) => {
            const c = farmer.contracts[key].contract;
            const p = c.pickup || {};
            return { partnerKey: key, address: String(p.address || '').slice(0, 300), districtId: String(p.districtId || ''), lat: p.lat, lng: p.lng, label: String(c.farmName || '').slice(0, 120) };
          });
          // Ставкалар муҳри (9-банд): оддий қаторлар — deliveryFeePercent, деҳқон қаторлари — farmerFeePercent.
          order.farmerFeePercent = farmerSettings.feeBps / 100;
          order.farmerFeeVersion = farmerSettings.version;
          order.feeBreakdown = { regular: priced.feeRegular, farmer: priced.feeFarmer, farmerGoods: priced.farmerGoods };
          order.feeIncludesDelivery = true;
          // Мажбурият 7: курьерга топшириш муддати.
          order.smPrepDeadline = admin.firestore.Timestamp.fromMillis(now() + farmerSettings.prepHours * 3600000);
          order.smPrepState = 'waiting'; // smFarmerPrepWatch кузатади (эга 2026-11-29 «тузат»)
          if (farmer.honored.length) order.smPriceHonored = farmer.honored;
        }
        // Ҳамкор бўлаклари + олиш нуқталари (эга 2026-12-03, 2-босқич): ҳар ҳамкорда ўз маҳсулотлари, «Тайёр» белгиси;
        // курьерга ҳамма ҳамкорнинг олиш жойи (деҳқонники — шартномадан, қолганлари — ҳамкор харитадаги жойи).
        if (priced.partnerLines.length) {
          Object.assign(order, smPartners.buildPartnerParts({
            partnerLines: priced.partnerLines, profiles: partnerProfiles, existingPickups: order.smPickups || [],
          }));
        }
        // Ҳамкор олиш нуқталари харидорга кўринмасин (эга 2026-12-03): буюртма ҳужжатини харидор ўқийди — нуқталар
        // private/sm_pickups'да (админ + шу буюртма курьери). Буюртмада фақат курьер радиуси учун ~1 км яхлит нуқта.
        let pickupsPrivate = null;
        if (Array.isArray(order.smPickups) && order.smPickups.length) {
          pickupsPrivate = order.smPickups;
          delete order.smPickups;
          order.smPickupCount = pickupsPrivate.length;
          const first = pickupsPrivate.find((x) => x && Number.isFinite(Number(x.lat)) && Number.isFinite(Number(x.lng)));
          if (first) order.smOriginApprox = { lat: Math.round(Number(first.lat) * 100) / 100, lng: Math.round(Number(first.lng) * 100) / 100 };
        }
        if (incentiveApplied > 0) {
          // Мавжуд рағбат майдонлари (placeOrderPostPaid билан бир хил): бекор қилишда грант тикланади.
          Object.assign(order, { grossTotal: priced.hold, incentiveApplied, incentiveUid: userRef.id, incentiveGrants: plan.perGrant });
        }
        if (gift) {
          order.gift = gift;
          // PII тозалаш (smGiftPiiSweep, ҳар соат): етказиш санасидан кейин кўрилади, етказилган/бекор қилингандан 1 кун ўтгач — тозаланади.
          order.giftPurgeAfter = admin.firestore.Timestamp.fromMillis(hol().startOfKeyMs(slot.date) + (hol().GIFT_PURGE_DAYS + 1) * DAY_MS);
        }
        t.set(orderRef, order);
        // Курьер тўлови нусхаси (эга 2026-11-26) — ИЧКИ харажат (14-банд): мижоз ўқийдиган буюртма ҳужжатида эмас,
        // orders/{id}/private/courier_payout (фақат админ ўқийди, ёзиш фақат CF). Пул тизимда ЮРМАЙДИ.
        if (priced.partnerLines.length) {
          // Ҳамкор тўлови КЕЙИНГА қолдирилган (эга 2026-11-28): фақат ёзув — ҳамён/пул ўтказмаси ЙЎҚ.
          // Воситачилик ҳақи МУҲРИ (эга 2026-12-03, 9-банд): ҳар қаторга ставка (bps) + даража + ставкалар версияси.
          // Сумма ҲИСОБЛАНМАЙДИ (тортиш қаторни ўзгартиради) — тақсимлаш кейин, шу ставка билан.
          const taxData = taxForCommission.exists ? (taxForCommission.data() || {}) : {};
          t.set(orderRef.collection('private').doc('partner_lines'), {
            orderId: orderRef.id,
            lines: priced.partnerLines.map((l) => {
              const sellerId = partnerSellers[l.partnerKey] || null;
              const pd = products[l.productId] || {};
              const categoryId = String(pd.smCategoryId || '');
              const dep = smPartners.directionAllowed(taxData, categoryId, []);
              const c = smPartners.resolveCommission(commissionRates, {
                partnerId: sellerId, groupId: String(pd.smGroupId || ''), categoryId, departmentId: dep.departmentId,
              });
              return { ...l, sellerId, commissionBps: c.bps, commissionLevel: c.level };
            }),
            commissionVersion: commissionRates.version,
            payoutStatus: 'postponed', createdAt: ts(),
          });
        }
        // «AVA устамаси» нусхаси (эга 2026-12-07, 9/14-банд): ҳар қатор — ҳамкор нархи, устама (bps, даража, сумма), якуний
        // нарх + созлама версияси. ЎЗГАРМАС (кейинги устама ўзгариши эски буюртмага таъсир қилмайди). Фақат админ ўқийди.
        t.set(orderRef.collection('private').doc(SM_MARKUP_PRIVATE_DOC), {
          orderId: orderRef.id, markupVersion: markupCfg.version, lines: priced.markupLines, createdAt: ts(),
        });
        t.set(orderRef.collection('private').doc('courier_payout'), {
          ...courierPayoutSnapshot((settings || {}).courierPayout, priced.fee, (settings || {}).version), orderId: orderRef.id, createdAt: ts(),
        });
        if (pickupsPrivate) t.set(orderRef.collection('private').doc('sm_pickups'), { pickups: pickupsPrivate, orderId: orderRef.id, createdAt: ts() });
        // Топшириш коди сири (эга 2026-12-03): курьер якунлашда харидор айтган 6 рақамни киритади.
        t.set(orderRef.collection('private').doc(smDeliveryCode.DELIVERY_DOC), {
          secret: smDeliveryCode.newDeliverySecret(), fails: 0, lockedUntil: null, createdAt: ts(),
        });
        const result = {
          ok: true, orderId: orderRef.id, itemsTotal: priced.goods, weighHold: order.weighHold,
          deliveryFee: priced.fee, deliveryFeePercent: order.deliveryFeePercent, deliveryFeeVersion: order.deliveryFeeVersion, total: order.total, walletDebit,
          paymentMethod, cashDue, paymentStatus: order.paymentStatus, tariffVersion: order.tariffVersion, slotDate: slot.date, asap: slot.asap === true,
          ...(farmer ? { farmer: true, feeIncludesDelivery: true, farmerFeePercent: order.farmerFeePercent, feeBreakdown: order.feeBreakdown } : {}),
          ...(incentiveApplied > 0 ? { grossTotal: priced.hold, incentiveApplied } : {}),
          ...(gift ? { gift: true } : {}),
        };
        t.set(idemRef, { type: 'placeSupermarketOrder', result, createdAt: ts() });
        return result;
      });
    } catch (e) {
      rethrow(e, 'placeSupermarketOrder', { userTail: uid.slice(-4), items: parsed.items.length, duration: Date.now() - started });
    }
    if (dup) return { ...dup, duplicate: true };
    if (out.farmer) await notifyFarmerNewOrder(out.orderId);
    await notifyPartnersNewOrder(out.orderId);
    // Совға олувчига хабар бу ерда ЮБОРИЛМАЙДИ (эга 2026-11-27) — курьер олганда (onSupermarketOrderCancelStock).
    log({
      action: 'placeSupermarketOrder', result: 'ok', orderId: out.orderId, userTail: uid.slice(-4),
      items: parsed.items.length, total: out.total, paymentMethod, incentive: out.incentiveApplied || 0, gift: !!gift, duration: Date.now() - started,
    });
    return out;
  });

  // ── Топшириш коди (эга 2026-12-03: «Буюртма коди тасдиқлансин») ──
  const CODE_OPEN_STATUSES = new Set(['new', 'accepted', 'ready', 'courier', 'in_delivery']);

  /** Харидор ёки совға олувчи (AVA фойдаланувчиси) ўз кодини олади: { orderId } → { code }. */
  exportsObj.smGetDeliveryCode = functions.https.onCall(async (data, context) => {
    const uid = callerUidOrThrow(context);
    const orderId = String((data && data.orderId) || '');
    if (!PRODUCT_ID_RE.test(orderId)) throw fail('invalid-argument', 'INVALID_REQUEST');
    const ref = db.collection(ORDERS).doc(orderId);
    const [oSnap, sSnap] = await Promise.all([ref.get(), ref.collection('private').doc(smDeliveryCode.DELIVERY_DOC).get()]);
    const od = oSnap.exists ? (oSnap.data() || {}) : null;
    if (!od || od.subtype !== 'supermarket') throw fail('not-found', 'ORDER_NOT_FOUND');
    const role = smDeliveryCode.codeViewerRole(od, uid, canonicalUid);
    if (!role) throw fail('permission-denied', 'PERMISSION_DENIED');
    if (!sSnap.exists || !CODE_OPEN_STATUSES.has(String(od.status || ''))) return { ok: true, code: null, status: String(od.status || '') };
    log({ action: 'smGetDeliveryCode', result: 'ok', orderId, role });
    return { ok: true, code: smDeliveryCode.deliveryCodeFor(orderId, (sSnap.data() || {}).secret), status: String(od.status || '') };
  });

  /**
   * Курьер якунлашда (index.js courierSubmitPayment) — супермаркет буюртмаси коди. Кодсиз эски буюртма (сир йўқ) — ўтказилади.
   * Хато киритиш санаб борилади (5 → 15 дақиқа қулф); транзакция — параллел уринишлар ҳисобдан қочмасин.
   */
  async function verifySmDeliveryCode({ orderId, code, courierId }) {
    const ref = db.collection(ORDERS).doc(orderId);
    const sRef = ref.collection('private').doc(smDeliveryCode.DELIVERY_DOC);
    const res = await db.runTransaction(async (t) => {
      const [oSnap, sSnap] = await Promise.all([t.get(ref), t.get(sRef)]);
      const od = oSnap.exists ? (oSnap.data() || {}) : {};
      if (od.subtype !== 'supermarket' || !sSnap.exists) return { ok: true, skipped: true };
      // «Олиб келганда тўлаш» (эга 2026-12-08): код аввал АЛОҲИДА тасдиқланади — қайта тасдиқ идемпотент (уриниш санамайди).
      const pod = od.payOnDelivery === true;
      if (pod && od.smDeliveryCodeVerifiedAt) return { ok: true, already: true };
      const s = sSnap.data() || {};
      const nowMs = now();
      if (smDeliveryCode.codeLockRemainingMs(s, nowMs) > 0) return { ok: false, code: 'DELIVERY_CODE_LOCKED' };
      if (code == null || String(code).trim() === '') return { ok: false, code: 'DELIVERY_CODE_REQUIRED' };
      if (smDeliveryCode.verifyDeliveryCode(orderId, s.secret, code)) {
        t.update(sRef, { verifiedAt: ts(), verifiedBy: courierId, fails: 0, lockedUntil: null });
        // Буюртмада белги (курьер/харидор иловаси кўради; сир эмас) + ҳодиса. Буюртма ЁПИЛМАЙДИ, тўлов — «Пулни олдим»да.
        if (pod) {
          t.update(ref, { smDeliveryCodeVerifiedAt: ts(), smDeliveryCodeVerifiedBy: String(courierId || '') });
          t.set(ref.collection('payment_events').doc(), {
            action: 'sm_delivery_code_verified', actorType: 'courier', actorId: String(courierId || ''), at: ts(),
          });
        }
        return { ok: true };
      }
      const next = smDeliveryCode.registerFailedCodeAttempt(s, nowMs);
      t.update(sRef, next);
      return { ok: false, code: next.lockedUntil ? 'DELIVERY_CODE_LOCKED' : 'DELIVERY_CODE_INVALID' };
    });
    log({ action: 'verifySmDeliveryCode', result: res.ok ? 'ok' : 'refused', errorCode: res.code || null, orderId, courierTail: String(courierId || '').slice(-4) });
    if (!res.ok) throw fail('failed-precondition', res.code);
    return res;
  }

  /**
   * Диспетчер: топшириш коди қулфини очиш (эга 2026-12-03 аудит «тузат»: 5 хатодан кейин очадиган йўл йўқ эди).
   * { orderId } → хато ҳисоби 0, қулф йўқ; код ўзгармайди. Аудит (41-банд). Қулф бўлмаса ҳам — идемпотент.
   */
  exportsObj.adminUnlockSmDeliveryCode = functions.https.onCall(async (data, context) => {
    const { uid: actor, role: actorRole } = await requireOperator(context);
    const orderId = String((data && data.orderId) || '').trim();
    if (!PRODUCT_ID_RE.test(orderId)) throw fail('invalid-argument', 'INVALID_REQUEST');
    const ref = db.collection(ORDERS).doc(orderId);
    const sRef = ref.collection('private').doc(smDeliveryCode.DELIVERY_DOC);
    const out = await db.runTransaction(async (t) => {
      const [oSnap, sSnap] = await Promise.all([t.get(ref), t.get(sRef)]);
      const od = oSnap.exists ? (oSnap.data() || {}) : null;
      if (!od || od.subtype !== 'supermarket') throw fail('not-found', 'ORDER_NOT_FOUND');
      if (!sSnap.exists) return { unlocked: false, noCode: true };
      const s = sSnap.data() || {};
      const wasLocked = smDeliveryCode.codeLockRemainingMs(s, now()) > 0;
      t.update(sRef, { fails: 0, lockedUntil: null, unlockedAt: ts(), unlockedBy: actor });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'sm_delivery_code_unlock', actor, actorRole, target: `${ORDERS}/${orderId}`, wasLocked, fails: Number(s.fails) || 0, at: ts(),
      });
      return { unlocked: true, wasLocked };
    });
    log({ action: 'adminUnlockSmDeliveryCode', result: 'ok', orderId, userId: actor, ...out });
    return { ok: true, ...out };
  });

  // Ҳамкорга янги буюртма (эга 2026-12-03, 2-босқич) — 3 тил; харидор маълумоти ЙЎҚ.
  const PARTNER_ORDER_TEXT = Object.freeze({
    uz_Cyrl: { title: 'Янги буюртма — AVA Супермаркет', body: '№{no}: {n} та маҳсулотингиз буюртма қилинди. Тайёрлаб, кабинетда «Тайёр» тугмасини босинг — курьер олиб кетади.' },
    uz_Latn: { title: 'Yangi buyurtma — AVA Supermarket', body: "№{no}: {n} ta mahsulotingiz buyurtma qilindi. Tayyorlab, kabinetda «Tayyor» tugmasini bosing — kuryer olib ketadi." },
    ru: { title: 'Новый заказ — AVA Супермаркет', body: '№{no}: заказано товаров: {n}. Подготовьте и нажмите «Готово» в кабинете — курьер заберёт.' },
  });
  const FARMER_ORDER_TEXT = Object.freeze({
    uz_Cyrl: { title: 'Янги буюртма — гуруч', body: 'AVA орқали {qty} кг буюртма тушди. Гуручни {hours} соат ичида курьерга топширинг.' },
    uz_Latn: { title: 'Yangi buyurtma — guruç', body: 'AVA orqali {qty} kg buyurtma tuşdi. Guruçni {hours} soat içida kuryerga topşiring.' },
    ru: { title: 'Новый заказ — рис', body: 'Через AVA поступил заказ на {qty} кг. Передайте рис курьеру в течение {hours} ч.' },
  });
  /** Деҳқонга ички хабар (best-effort; харидор маълумоти ЙЎҚ — мажбурият 8). Сотувчи ID — private/partner_lines. */
  /**
   * Ҳамкорга «янги буюртма» (эга 2026-12-03, 2-босқич): деҳқон бўлмаган ҳар ҳамкорга (деҳқонга — notifyFarmerNewOrder),
   * фақат ўз маҳсулотлари сони; босилса — ҳамкор буюртмалари экрани. Best-effort (хато буюртмани тўхтатмайди).
   */
  async function notifyPartnersNewOrder(orderId) {
    try {
      const [oSnap, plSnap] = await Promise.all([
        db.collection(ORDERS).doc(orderId).get(),
        db.collection(ORDERS).doc(orderId).collection('private').doc('partner_lines').get(),
      ]);
      const od = oSnap.data() || {};
      const farmerKeys = new Set((od.smFarmers || []).map((f) => f.partnerKey));
      const bySeller = new Map();
      for (const l of (((plSnap.data() || {}).lines) || [])) {
        if (!l.sellerId || farmerKeys.has(l.partnerKey)) continue;
        bySeller.set(l.sellerId, (bySeller.get(l.sellerId) || 0) + 1);
      }
      for (const [sellerId, n] of bySeller) {
        const u = await userDocRef(canonicalUid(String(sellerId)));
        if (!u) continue;
        const m = PARTNER_ORDER_TEXT[normalizeLang(u.data.appLang)] || PARTNER_ORDER_TEXT.uz_Cyrl;
        await notifyUserInApp({
          userId: u.ref.id, title: m.title, body: m.body.replace('{n}', String(n)).replace('{no}', orderId.slice(-6).toUpperCase()),
          category: 'order', screen: 'sm_partner_orders', source: 'sm_partner_order', dataType: 'sm_partner_order', extraData: { orderId }, extraNews: { orderId },
        });
      }
      log({ action: 'notifyPartnersNewOrder', result: 'ok', orderId, partners: bySeller.size });
      return bySeller.size;
    } catch (e) {
      log({ action: 'notifyPartnersNewOrder', result: 'notify_error', orderId, errorCode: 'NOTIFY_FAILED' });
      return 0;
    }
  }

  // Эга 2026-12-03 аудит «тузат»: бошқа ҳамкордан алмаштириш — ўша ҳамкорга хабар; харидор етишмовчиликка жавоб берди —
  // етишмаган маҳсулот ҳамкорига хабар. 3 тил, харидор маълумоти ЙЎҚ.
  const PARTNER_ADDED_TEXT = Object.freeze({
    uz_Cyrl: { title: 'Буюртмага маҳсулотингиз қўшилди', body: '№{no}: харидор маҳсулотингизни танлади ({n} та). Тайёрлаб, кабинетда «Тайёр» тугмасини босинг.' },
    uz_Latn: { title: 'Buyurtmaga mahsulotingiz qöşildi', body: "№{no}: xaridor mahsulotingizni tanladi ({n} ta). Tayyorlab, kabinetda «Tayyor» tugmasini bosing." },
    ru: { title: 'В заказ добавлен ваш товар', body: '№{no}: покупатель выбрал ваш товар ({n} шт.). Подготовьте и нажмите «Готово» в кабинете.' },
  });
  const PARTNER_SHORTAGE_ANSWER_TEXT = Object.freeze({
    substitute: {
      uz_Cyrl: { title: 'Харидор жавоб берди', body: '№{no}: «{name}» ўрнига бошқа маҳсулот танланди — уни тайёрламанг.' },
      uz_Latn: { title: 'Xaridor javob berdi', body: '№{no}: «{name}» örniga boşqa mahsulot tanlandi — uni tayyorlamang.' },
      ru: { title: 'Покупатель ответил', body: '№{no}: вместо «{name}» выбран другой товар — не готовьте его.' },
    },
    reduce: {
      uz_Cyrl: { title: 'Харидор жавоб берди', body: '№{no}: «{name}» — харидор {qty} га рози. Шунча тайёрлаб, «Тайёр» тугмасини босинг.' },
      uz_Latn: { title: 'Xaridor javob berdi', body: '№{no}: «{name}» — xaridor {qty} ga rozi. Şunça tayyorlab, «Tayyor» tugmasini bosing.' },
      ru: { title: 'Покупатель ответил', body: '№{no}: «{name}» — покупатель согласен на {qty}. Подготовьте столько и нажмите «Готово».' },
    },
    remove: {
      uz_Cyrl: { title: 'Харидор жавоб берди', body: '№{no}: «{name}» буюртмадан олиб ташланди — уни тайёрламанг.' },
      uz_Latn: { title: 'Xaridor javob berdi', body: '№{no}: «{name}» buyurtmadan olib taşlandi — uni tayyorlamang.' },
      ru: { title: 'Покупатель ответил', body: '№{no}: «{name}» удалён из заказа — не готовьте его.' },
    },
    cancelled: {
      uz_Cyrl: { title: 'Буюртма бекор қилинди', body: '№{no}: етишмаган маҳсулот сабабли буюртма бекор қилинди — тайёрламанг.' },
      uz_Latn: { title: 'Buyurtma bekor qilindi', body: '№{no}: yetişmagan mahsulot sababli buyurtma bekor qilindi — tayyorlamang.' },
      ru: { title: 'Заказ отменён', body: '№{no}: заказ отменён из-за нехватки товара — не готовьте.' },
    },
  });

  /** partner_lines бўйича ҳамкорлар (калит → сотувчи ID), best-effort. */
  async function partnerSellersOf(orderId, keys) {
    const s = await db.collection(ORDERS).doc(orderId).collection('private').doc('partner_lines').get();
    const out = new Map();
    for (const l of (((s.data() || {}).lines) || [])) {
      if (l && l.sellerId && (!keys || keys.includes(l.partnerKey))) {
        const cur = out.get(l.sellerId) || { partnerKey: l.partnerKey, n: 0 };
        if (!l.removed) cur.n += 1;
        out.set(l.sellerId, cur);
      }
    }
    return out;
  }

  async function pushPartner(sellerId, texts, fill, orderId, source) {
    const u = await userDocRef(canonicalUid(String(sellerId)));
    if (!u) return false;
    const m = texts[normalizeLang(u.data.appLang)] || texts.uz_Cyrl;
    const f = (s) => s.replace(/\{(\w+)\}/g, (_, k) => (fill[k] === undefined ? '' : String(fill[k])));
    await notifyUserInApp({
      userId: u.ref.id, title: f(m.title), body: f(m.body), category: 'order', screen: 'sm_partner_orders',
      source, dataType: 'sm_partner_order', extraData: { orderId }, extraNews: { orderId },
    });
    return true;
  }

  async function notifyPartnersAdded(orderId, keys) {
    try {
      const sellers = await partnerSellersOf(orderId, keys);
      for (const [sellerId, x] of sellers) {
        await pushPartner(sellerId, PARTNER_ADDED_TEXT, { no: orderId.slice(-6).toUpperCase(), n: x.n || 1 }, orderId, 'sm_partner_added');
      }
      log({ action: 'notifyPartnersAdded', result: 'ok', orderId, partners: sellers.size });
    } catch (e) {
      log({ action: 'notifyPartnersAdded', result: 'notify_error', orderId, errorCode: 'NOTIFY_FAILED' });
    }
  }

  /** Етишмаган маҳсулот ҳамкорига: харидор жавоби (choice: substitute|reduce|remove|cancelled). */
  async function notifyPartnerShortageAnswer(orderId, productId, choice, extra = {}) {
    try {
      const s = await db.collection(ORDERS).doc(orderId).collection('private').doc('partner_lines').get();
      const line = ((((s.data() || {}).lines) || []).find((l) => l && l.productId === productId));
      if (!line || !line.sellerId) return;
      const texts = PARTNER_SHORTAGE_ANSWER_TEXT[choice];
      if (!texts) return;
      await pushPartner(line.sellerId, texts, { no: orderId.slice(-6).toUpperCase(), name: extra.name || '', qty: extra.qty || '' }, orderId, 'sm_partner_shortage_answer');
    } catch (e) {
      log({ action: 'notifyPartnerShortageAnswer', result: 'notify_error', orderId, errorCode: 'NOTIFY_FAILED' });
    }
  }

  /**
   * Етишмовчилик — охирги маҳсулот (эга 2026-12-03 аудит «тузат»: «охирги қаторни олиб бўлмайди, бекор ҳам қилиб бўлмайди»):
   * буюртма бекор қилинади, ҳамёнга ТЎЛИҚ қайтим (етказиш ҳам) — мавжуд ягона бекор йўли (prepare/commitOrderCancelInTx).
   * Харидор жавоби ёки 30 дақиқа ўтгач тизим. Идемпотент (idem) ва транзакцияда (16, 21-банд).
   */
  async function cancelOrderForShortage({ orderId, productId, actor, actorRole, authorize, idem }) {
    if (!prepareOrderCancelInTx || !commitOrderCancelInTx) throw fail('failed-precondition', 'LAST_LINE');
    const orderRef = db.collection(ORDERS).doc(orderId);
    return db.runTransaction(async (t) => {
      if (idem) {
        const prev = await t.get(idem.ref);
        if (prev.exists) return { ...(prev.data().result || {}), duplicate: true };
      }
      const snap = await t.get(orderRef);
      if (!snap.exists) throw fail('not-found', 'ORDER_NOT_FOUND');
      const od = snap.data() || {};
      if (od.type !== 'platform' || od.subtype !== 'supermarket') throw fail('failed-precondition', 'ORDER_NOT_SUPERMARKET');
      if (authorize) authorize(od);
      const status = String(od.status || '');
      const fs = String(od.fulfillmentStatus || '').toLowerCase();
      if (!ADJUSTABLE_STATUSES.has(status) || COURIER_HOLD_FS.has(fs)) throw fail('failed-precondition', 'ORDER_STATE_LOCKED', { status });
      const lines = Array.isArray(od.items) ? od.items : [];
      const idx = lines.findIndex((l) => l.productId === productId);
      if (idx < 0) throw fail('failed-precondition', 'LINE_NOT_FOUND', { productId });
      if (!linePending(lines[idx])) throw fail('failed-precondition', 'LINE_SHORTAGE_RESOLVED', { productId });
      if (lines.filter((l) => !l.removed).length > 1) throw fail('failed-precondition', 'INVALID_REQUEST');
      const nowMs = now();
      const items = lines.map((l, i) => (i === idx
        ? { ...l, removed: { reason: 'shortage', by: actor, atMs: nowMs }, shortage: { ...l.shortage, state: 'resolved', choice: 'remove', resolvedBy: actor, resolvedAtMs: nowMs } }
        : l));
      const cancelCtx = await prepareOrderCancelInTx(t, orderRef, od);
      const refund = commitOrderCancelInTx(t, cancelCtx, {
        orderPatch: {
          status: 'cancelled', fulfillmentStatus: 'cancelled', statusUpdatedAt: ts(), cancelledAt: ts(),
          cancelledBy: actorRole === 'system' ? 'system' : 'customer', cancelReason: 'sm_shortage_last_line',
          items, smShortagePending: false, updatedAt: ts(),
        },
        actorUid: actor, actorRole, createdBy: actorRole === 'system' ? 'smShortageExpireSweep' : 'respondSupermarketShortage',
        reason: 'Супермаркет: охирги маҳсулот етишмади — буюртма бекор',
      });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'supermarket_shortage_cancel', actor, actorRole, target: `${ORDERS}/${orderId}`, productId, refund, at: ts(),
      });
      const result = { changed: true, cancelled: true, refund, debit: 0, total: 0, userId: String(od.userPhone || ''), info: { name: String(lines[idx].name || '') } };
      if (idem) t.set(idem.ref, { type: idem.type, result, createdAt: ts() });
      return result;
    });
  }

  async function notifyFarmerNewOrder(orderId) {
    try {
      const [oSnap, plSnap] = await Promise.all([
        db.collection(ORDERS).doc(orderId).get(),
        db.collection(ORDERS).doc(orderId).collection('private').doc('partner_lines').get(),
      ]);
      const od = oSnap.data() || {};
      const farmerKeys = new Set((od.smFarmers || []).map((f) => f.partnerKey));
      const hours = od.smPrepDeadline && od.createdAt && od.createdAt.toMillis
        ? Math.round((od.smPrepDeadline.toMillis() - od.createdAt.toMillis()) / 3600000) : '';
      // Ҳар деҳқонга фақат ЎЗ қаторлари миқдори (битта буюртмада бир нечта деҳқон бўлиши мумкин).
      const bySeller = new Map();
      for (const l of (((plSnap.data() || {}).lines) || [])) {
        if (!l.sellerId || !farmerKeys.has(l.partnerKey)) continue;
        bySeller.set(l.sellerId, (bySeller.get(l.sellerId) || 0) + (Number(l.qty) || 0));
      }
      for (const [sellerId, qty] of bySeller) {
        const u = await userDocRef(canonicalUid(String(sellerId)));
        if (!u) continue;
        const m = FARMER_ORDER_TEXT[normalizeLang(u.data.appLang)] || FARMER_ORDER_TEXT.uz_Cyrl;
        await notifyUserInApp({
          userId: u.ref.id, title: m.title, body: m.body.replace('{qty}', String(qty)).replace('{hours}', String(hours)),
          category: 'order', screen: 'home', source: 'sm_farmer_order', dataType: 'sm_farmer_order',
        });
      }
      return bySeller.size > 0;
    } catch (e) {
      log({ action: 'notifyFarmerNewOrder', result: 'notify_error', orderId, errorCode: 'NOTIFY_FAILED' });
      return false;
    }
  }

  /** Совға олувчи AVA фойдаланувчиси бўлса — нархсиз ички хабар (best-effort; харидорнинг ўзи бўлса — йўқ). */
  // Эга 2026-12-03: совға олувчи — AVA фойдаланувчиси; топшириш кодини шу хабардан очиб кўради.
  const GIFT_CODE_TEXT = Object.freeze({
    // Матнда рақам йўқ (нарх кўринмаслиги текширилади — holiday_cf C5).
    uz_Cyrl: { title: 'Сизга совға!', body: 'Сизга AVA орқали совға юборилди. Курьер йўлда. Хабарни очиб, топшириш кодини курьерга айтинг.' },
    uz_Latn: { title: 'Sizga sovğa!', body: "Sizga AVA orqali sovğa yuborildi. Kuryer yölda. Xabarni oçib, topşiriş kodini kuryerga ayting." },
    ru: { title: 'Вам подарок!', body: 'Вам отправили подарок через AVA. Курьер в пути. Откройте сообщение и назовите курьеру код получения.' },
  });
  async function notifyGiftRecipient(gift, buyerUid, codeOrderId = null) {
    if (!gift || !gift.recipientPhone || gift.redacted === true || gift.recipientPhone === canonicalUid(buyerUid)) return false;
    try {
      const u = await userDocRef(gift.recipientPhone);
      if (!u) return false;
      const lang = normalizeLang(u.data.appLang);
      const m = codeOrderId ? (GIFT_CODE_TEXT[lang] || GIFT_CODE_TEXT.uz_Cyrl) : (hol().GIFT_TEXT[lang] || hol().GIFT_TEXT.uz_Cyrl);
      await notifyUserInApp({
        userId: gift.recipientPhone, title: m.title, body: m.body, category: 'order', screen: 'home',
        source: 'sm_gift_received', dataType: 'sm_gift_received',
        ...(codeOrderId ? { extraNews: { orderId: codeOrderId }, extraData: { orderId: codeOrderId } } : {}),
      });
      return true;
    } catch (e) {
      log({ action: 'notifyGiftRecipient', result: 'notify_error', errorCode: 'NOTIFY_FAILED' });
      return false;
    }
  }

  // ── 5. Тортиш / қаторни олиш (admin) ──
  const ADJUSTABLE_STATUSES = new Set(['new', 'accepted', 'ready']);
  const COURIER_HOLD_FS = new Set(['courier_picked', 'arrived', 'completed', 'cancelled']);

  const ADJUST_META = Object.freeze({
    weigh: { audit: 'supermarket_weigh_settle', by: 'adminSettleSupermarketWeights' },
    remove: { audit: 'supermarket_line_remove', by: 'adminRemoveSupermarketLine' },
    shortage_report: { audit: 'supermarket_shortage_report', by: 'adminReportSupermarketShortage' },
    shortage_substitute: { audit: 'supermarket_shortage_substitute', by: 'respondSupermarketShortage' },
    shortage_reduce: { audit: 'supermarket_shortage_reduce', by: 'respondSupermarketShortage' },
    shortage_remove: { audit: 'supermarket_shortage_remove', by: 'respondSupermarketShortage' },
  });

  /**
   * Умумий транзакция: қаторлар ўзгаради → қайта ҳисоб → қайтим/қўшимча ечим + stock.
   * preRead(t, od) — мутациядан олдин транзакцияда ўқиш (масалан алмаштириш таклифи);
   * authorize(od) — мижоз амали учун эгалик текшируви; idem — {ref, type}: натижа шу транзакцияда сақланади.
   */
  async function adjustOrder({ orderId, actor, actorRole, action, mutate, auditExtra, preRead, authorize, idem, by: byOverride }) {
    const orderRef = db.collection(ORDERS).doc(orderId);
    const out = await db.runTransaction(async (t) => {
      if (idem) {
        const prev = await t.get(idem.ref);
        if (prev.exists) return { ...(prev.data().result || {}), duplicate: true };
      }
      const snap = await t.get(orderRef);
      if (!snap.exists) throw fail('not-found', 'ORDER_NOT_FOUND');
      const od = snap.data() || {};
      if (od.type !== 'platform' || od.subtype !== 'supermarket') throw fail('failed-precondition', 'ORDER_NOT_SUPERMARKET');
      if (authorize) authorize(od);
      const status = String(od.status || '');
      const fs = String(od.fulfillmentStatus || '').toLowerCase();
      if (!ADJUSTABLE_STATUSES.has(status) || COURIER_HOLD_FS.has(fs)) throw fail('failed-precondition', 'ORDER_STATE_LOCKED', { status });
      const lines = Array.isArray(od.items) ? od.items : [];
      const extra = preRead ? await preRead(t, od) : undefined;
      const m = mutate(lines, od, extra);
      if (!m.ok) throw fail('failed-precondition', m.code, m.details || {});
      if (!m.changed) return { changed: false, refund: 0, debit: 0, total: od.payOnDelivery === true ? od.cashDue : od.balanceApplied, userId: String(od.userPhone || '') };

      const pids = Object.keys(m.stockDeltas || {}).filter((p) => m.stockDeltas[p] !== 0);
      const pRefs = pids.map((p) => db.collection(PRODUCTS).doc(p));
      const pSnaps = await Promise.all(pRefs.map((r) => t.get(r)));
      const charged = Math.max(0, Math.trunc(Number(od.balanceApplied || 0)));
      const bp = feeSpecOfOrder(od); // деҳқон қаторлари бўлса — { bp, farmerBp } (эга 2026-11-29)
      const c = computeCharge(m.lines, bp);
      // Рағбат (эга 2026-11-26): ҳисоб брутто бўйича (ҳамён + рағбат), рағбат суммаси ўзгармайди; ҳамёндан фақат нетто.
      // Брутто мақсад рағбатдан кам бўлса — ҳамён 0, рағбат ортиғи нақдга АЙЛАНМАЙДИ (ҳамёнга қайтмайди).
      const incApplied = Number.isSafeInteger(od.incentiveApplied) && od.incentiveApplied > 0 ? od.incentiveApplied : 0;
      // «Олиб келганда тўлаш» (эга 2026-12-08): ҳамён ҲАРАКАТИ ЙЎҚ — фақат курьерга тўланадиган cashDue қайта ҳисобланади
      // (якуний маҳсулот + етказиш ҳақи, бутун; ушлаб туриш чегараси йўқ — ҳеч нарса ушланмаган, тортиш чегараси қаторда).
      const payOnDelivery = od.payOnDelivery === true;
      const dueBefore = Math.max(0, Math.trunc(Number(od.cashDue || 0)));
      const dueNext = payOnDelivery ? c.goods + c.fee : 0;
      const adjGross = payOnDelivery ? null : chargeAfter(charged + incApplied, lines, m.lines, bp, m.pricing || 'cap');
      const netNext = payOnDelivery ? 0 : Math.max(0, adjGross.next - incApplied);
      const adj = payOnDelivery
        ? { next: 0, refund: 0, debit: 0, capDiscount: 0, gross: dueNext }
        : {
          next: netNext, refund: Math.max(0, charged - netNext), debit: Math.max(0, netNext - charged),
          capDiscount: adjGross.capDiscount, gross: adjGross.next,
        };
      const seq = (Number.isInteger(od.smAdjustSeq) ? od.smAdjustSeq : 0) + 1;
      const walletDocId = String(od.walletUserDocId || '').trim();
      const moves = adj.refund > 0 || adj.debit > 0;
      let customerRef = null;
      let bal = 0;
      let bonusCtx = null;
      if (moves) {
        if (!walletDocId) throw fail('failed-precondition', 'USER_NOT_FOUND');
        customerRef = db.collection('users').doc(walletDocId);
        const customerSnap = await t.get(customerRef);
        if (!customerSnap.exists) throw fail('failed-precondition', 'USER_NOT_FOUND');
        bal = parseInt(String((customerSnap.data() || {}).bonusBalance ?? 0), 10) || 0;
        if (adj.debit > bal) throw fail('failed-precondition', 'INSUFFICIENT_FUNDS', { required: adj.debit, balance: bal });
        bonusCtx = await settlementLedger.prepareBonusInTx(t, db, walletDocId, { idempotencyKey: `sm_adjust_${orderId}_${seq}` });
      }
      // Ҳамкор тўлови ёзуви (эга 2026-12-03 «тузат»): якуний миқдор/сумма; алмаштирилган ҳамкор маҳсулоти — янги қатор
      // (сотувчи + ставка муҳри). Ўқишлар ёзишдан олдин.
      const plRef = orderRef.collection('private').doc('partner_lines');
      const plSnap = await t.get(plRef);
      const pl = plSnap.exists ? (plSnap.data() || {}) : null;
      const plLines = pl && Array.isArray(pl.lines) ? pl.lines : [];
      const known = new Set(plLines.map((x) => x.productId));
      const added = [];
      const addedParts = []; // эга 2026-12-03 аудит «тузат»: бошқа ҳамкордан алмаштириш — ўша ҳамкор бўлаги ва олиш нуқтаси
      const fresh = m.lines.filter((l) => l && !l.removed && l.substitutedFrom && !known.has(l.productId));
      if (fresh.length) {
        const [rSnap, taxSnap] = await Promise.all([
          t.get(db.collection(smPartners.COMMISSION_DOC[0]).doc(smPartners.COMMISSION_DOC[1])),
          t.get(db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1])),
        ]);
        const rates = smPartners.commissionRatesOf(rSnap.exists ? rSnap.data() : null);
        for (const l of fresh) {
          const pRef = db.collection(PRODUCTS).doc(l.productId);
          const [ps, prv] = await Promise.all([t.get(pRef), t.get(pRef.collection('private').doc('partner'))]);
          const pd = ps.exists ? (ps.data() || {}) : {};
          if (!pd.smPartnerKey) continue;
          const sellerId = prv.exists ? String((prv.data() || {}).sellerId || '') || null : null;
          const categoryId = String(pd.smCategoryId || '');
          const dep = smPartners.directionAllowed(taxSnap.exists ? taxSnap.data() : null, categoryId, []);
          const c = smPartners.resolveCommission(rates, { partnerId: sellerId, groupId: String(pd.smGroupId || ''), categoryId, departmentId: dep.departmentId });
          added.push({
            // Ҳамкор нархи — таклифдан (шу транзакцияда), харидор қаторидаги нарх эмас (устама, эга 2026-12-07).
            productId: l.productId, partnerKey: pd.smPartnerKey, partnerPrice: Number.isInteger(pd.price) ? pd.price : l.price, qty: l.qty,
            total: Number.isInteger(pd.price) && pd.price !== l.price ? lineTotalOf(pd.price, toMilli(l.qty)) : l.total, sellerId,
            commissionBps: c.bps, commissionLevel: c.level, commissionVersion: rates.version, addedBy: action,
          });
          let profile = {};
          if (sellerId) {
            const [pp, ws] = await Promise.all([t.get(db.collection(PARTNERS).doc(sellerId)), t.get(db.collection(SELLERS).doc(sellerId))]);
            profile = pp.exists ? (pp.data() || {}) : (ws.exists ? (ws.data() || {}) : {});
          }
          addedParts.push({ partnerKey: pd.smPartnerKey, productId: l.productId, profile });
        }
      }
      const plNext = pl || added.length ? smPartners.syncPartnerLines([...plLines, ...added], m.lines) : null;
      // Бўлаклар ва тайёрлик (эга 2026-12-03 аудит «тузат»): ҳар ўзгаришдан кейин қайта текширилади — етишмовчилик/олиб
      // ташлашдан кейин буюртма «тўхтаб» қолмасин; алмаштирилган ҳамкорга бўлак ва курьерга олиш нуқтаси қўшилади.
      const weighPending = m.lines.some((l) => !l.removed && l.weighed && l.actualQty == null);
      const shortagePending = m.lines.some(linePending);
      const pkRef = orderRef.collection('private').doc('sm_pickups');
      let partsPlan = null;
      let pkSnap = null;
      if ((Array.isArray(od.smParts) && od.smParts.length) || addedParts.length) {
        const [pks, flowSnap] = await Promise.all([t.get(pkRef), t.get(db.collection(smPartners.FLOW_DOC[0]).doc(smPartners.FLOW_DOC[1]))]);
        pkSnap = pks;
        const flow = smPartners.partnerFlowOf(flowSnap.exists ? flowSnap.data() : null);
        const pickupsNow = pks.exists ? ((pks.data() || {}).pickups || []) : (Array.isArray(od.smPickups) ? od.smPickups : []);
        partsPlan = smPartners.planPartsAfterAdjust(od, { items: m.lines, pickups: pickupsNow, added: addedParts, autoReady: flow.autoReady, weighPending, shortagePending });
      }
      // ── ёзишлар ──
      if (plNext) {
        if (plSnap.exists) t.update(plRef, { lines: plNext, syncedSeq: seq, updatedAt: ts() });
        else t.set(plRef, { lines: plNext, orderId, syncedSeq: seq, createdAt: ts(), updatedAt: ts() });
      }
      // Устама нусхаси (эга 2026-12-07): алмаштирилган қатор қўшилади (мавжуд қаторлар ЎЗГАРМАЙДИ).
      if (Array.isArray(m.markupAdded) && m.markupAdded.length) {
        const mv = extra && Number.isInteger(extra._markupVersion) ? extra._markupVersion : null;
        t.set(orderRef.collection('private').doc(SM_MARKUP_PRIVATE_DOC), {
          orderId, lines: admin.firestore.FieldValue.arrayUnion(...m.markupAdded.map((x) => ({ ...x, markupVersion: mv, addedBy: action, seq }))),
          updatedAt: ts(),
        }, { merge: true });
      }
      if (partsPlan && partsPlan.pickups.length) {
        if (pkSnap && pkSnap.exists) t.update(pkRef, { pickups: partsPlan.pickups, updatedAt: ts() });
        else if (!Array.isArray(od.smPickups)) t.set(pkRef, { pickups: partsPlan.pickups, orderId, createdAt: ts() });
      }
      pSnaps.forEach((s, i) => {
        if (!s.exists) return;
        const delta = m.stockDeltas[pids[i]];
        const curMilli = toMilli(Number((s.data() || {}).stock)) || 0;
        const next = Math.max(0, curMilli + delta);
        const patch = { stock: fromMilli(next) };
        if (next > 0 && autoOut(s.data())) Object.assign(patch, { smStatus: 'active', smAutoOutOfStock: false });
        if (next === 0 && delta < 0 && (s.data() || {}).smStatus === 'active') Object.assign(patch, { smStatus: 'out_of_stock', smAutoOutOfStock: true });
        t.update(pRefs[i], patch);
      });
      // Ким ёзди (wallet_ledger createdBy): ҳамкор йўли (эга 2026-12-03) ўз номини беради, акс ҳолда — амал эгаси.
      const by = byOverride || ADJUST_META[action].by;
      if (moves) {
        const delta = adj.refund > 0 ? adj.refund : -adj.debit;
        const note = adj.refund > 0 ? REFUND_NOTES[action] : DEBIT_NOTES[action];
        // smAdjustSeq шу транзакцияда ошади — журнал бор бўлиши аномалия; аввал bonusBalance журналсиз ўзгарарди, энди рад.
        if (bonusCtx.jExists) throw fail('failed-precondition', 'INVALID_REQUEST', { errorCode: 'JOURNAL_EXISTS' });
        // Ягона ёзиш йўли (W-1).
        settlementLedger.walletPost(t, bonusCtx, {
          delta, kind: adj.refund > 0 ? 'sm_adjust_refund' : 'sm_adjust_debit', refType: 'order', refId: orderId,
          meta: { action, seq, chargedBefore: charged, chargedAfter: adj.next },
          postedBy: actor, postedRole: actorRole || 'admin',
          nextBalance: bal + delta,
          walletLedgerType: adj.refund > 0 ? 'order_partial_refund' : 'purchase_debit',
          walletLedger: {
            module: 'platform', refType: 'order', refId: orderId,
            meta: { subtype: 'supermarket', action, noteKey: note.key, messages: note.messages, note: note.messages.uz_Cyrl },
            createdBy: by,
          },
        });
      }
      const extrasLeft = payOnDelivery ? 0 : c.extras;
      const feeShown = payOnDelivery ? c.fee : Math.max(0, adj.gross - c.goods - extrasLeft);
      const partsPatch = partsPlan ? {
        smPartnerKeys: partsPlan.smPartnerKeys, smParts: partsPlan.smParts, smPartsReady: partsPlan.smPartsReady, smAllPartsReady: partsPlan.allReady,
        // Эски буюртма (олиш нуқталари буюртманинг ўзида) — ўша ерда янгиланади.
        ...(Array.isArray(od.smPickups) && !(pkSnap && pkSnap.exists) ? { smPickups: partsPlan.pickups } : {}),
        ...(partsPlan.nextStatus ? buildOrderStatusPatch(partsPlan.nextStatus) : {}),
        ...(partsPlan.nextStatus === 'ready' ? { smAutoReady: true, smAutoReadyAt: ts() } : {}),
      } : {};
      t.update(orderRef, {
        ...partsPatch,
        ...(incApplied > 0 ? { grossTotal: adj.gross } : {}),
        items: m.lines,
        itemsTotal: c.goods,
        weighHold: extrasLeft,
        deliveryFee: feeShown,
        total: payOnDelivery ? dueNext : adj.next,
        balanceApplied: adj.next,
        paidAmount: adj.next,
        ...(payOnDelivery ? { cashDue: dueNext } : {}),
        smAdjustSeq: seq,
        smWeighPending: weighPending,
        smShortagePending: shortagePending,
        ...(adj.capDiscount > 0 ? { smCapDiscount: adj.capDiscount } : {}),
        smRefundedTotal: FV.increment(adj.refund),
        // 3-босқич: қайтим тури бўйича (аналитика; эски буюртмаларда йўқ → «unattributed»).
        ...(adj.refund > 0 ? { [`smRefundByAction.${action}`]: FV.increment(adj.refund) } : {}),
        ...(adj.debit > 0 ? { smExtraChargedTotal: FV.increment(adj.debit) } : {}),
        updatedAt: ts(),
      });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: ADJUST_META[action].audit, actor, actorRole, target: `${ORDERS}/${orderId}`,
        seq, chargedBefore: charged, chargedAfter: adj.next, refund: adj.refund, debit: adj.debit,
        ...(payOnDelivery ? { paymentMethod: 'on_delivery', cashDueBefore: dueBefore, cashDueAfter: dueNext } : {}), ...auditExtra, at: ts(),
      });
      const result = {
        changed: true, refund: adj.refund, debit: adj.debit, total: payOnDelivery ? dueNext : adj.next, userId: String(od.userPhone || ''), weighPending,
        ...(payOnDelivery ? { cashDue: dueNext, paymentMethod: 'on_delivery' } : {}),
        ...(m.info ? { info: m.info } : {}),
        ...(partsPlan && partsPlan.newKeys.length ? { newPartnerKeys: partsPlan.newKeys } : {}),
        ...(partsPlan && partsPlan.needsDispatcher ? { needsDispatcher: true } : {}),
        ...(partsPlan && partsPlan.nextStatus ? { statusTo: partsPlan.nextStatus } : {}),
      };
      if (idem) t.set(idem.ref, { type: idem.type, result, createdAt: ts() });
      return result;
    });
    // Транзакциядан кейин (best-effort): янги қўшилган ҳамкорга «тайёрланг», ҳамма тайёр — диспетчерга (такрор юбориш — йўқ).
    if (!out.duplicate) {
      if (out.newPartnerKeys) await notifyPartnersAdded(orderId, out.newPartnerKeys);
      if (out.needsDispatcher) await notifyDispatchersPartsReady(orderId);
    }
    return out;
  }

  /** Мижозга хабар (ўз тилида, best-effort). texts: {lang:{title, body}} — body'да {name}/{refund}. */
  async function notifyCustomer(userId, texts, params, extra) {
    try {
      // userPhone 12 хонали, ҳужжат эски 9 хонали бўлиши мумкин (userDocRef) — langOfPhone фақат 9→12 ни синайди.
      const u = await userDocRef(canonicalUid(userId));
      const lang = normalizeLang(u ? u.data.appLang : await langOfPhone(db, userId));
      const m = texts[lang] || texts.uz_Cyrl;
      const fill = (s) => s.replace(/\{(\w+)\}/g, (_, k) => (params[k] === undefined ? '' : String(params[k])));
      await notifyUserInApp({ userId, title: fill(m.title), body: fill(m.body), category: 'order', screen: 'orders', ...extra });
    } catch (e) {
      log({ action: extra.source, result: 'notify_error', errorCode: 'NOTIFY_FAILED' });
    }
  }

  // Тортиш якуни (эга 2026-12-03): харидорга якуний сумма + қайтим. Ҳеч қачон қўшимча ечилмайди (ушлаб туриш чегараси):
  // якуний сумма ушланганидан ошса — фарқни AVA қоплайди (smCapDiscount) → «қўшимча пул олинмади».
  const WEIGH_DONE_TEXT = Object.freeze({
    refund: {
      uz_Cyrl: { title: 'Маҳсулотлар тортилди', body: 'Якуний сумма: {total} сўм. {refund} сўм ҳамёнингизга қайтарилди.' },
      uz_Latn: { title: 'Mahsulotlar tortildi', body: 'Yakuniy summa: {total} söm. {refund} söm hamyoningizga qaytarildi.' },
      ru: { title: 'Товары взвешены', body: 'Итоговая сумма: {total} сум. {refund} сум возвращено в кошелёк.' },
    },
    covered: {
      uz_Cyrl: { title: 'Маҳсулотлар тортилди', body: 'Якуний сумма: {total} сўм. Вазн бироз кўп чиқди — қўшимча пул олинмади.' },
      uz_Latn: { title: 'Mahsulotlar tortildi', body: "Yakuniy summa: {total} söm. Vazn biroz köp çiqdi — qöşimça pul olinmadi." },
      ru: { title: 'Товары взвешены', body: 'Итоговая сумма: {total} сум. Вес вышел немного больше — доплата не взимается.' },
    },
    exact: {
      uz_Cyrl: { title: 'Маҳсулотлар тортилди', body: 'Якуний сумма: {total} сўм. Ушланган сумма тўлиқ ишлатилди — қайтим йўқ.' },
      uz_Latn: { title: 'Mahsulotlar tortildi', body: "Yakuniy summa: {total} söm. Uşlangan summa töliq işlatildi — qaytim yöq." },
      ru: { title: 'Товары взвешены', body: 'Итоговая сумма: {total} сум. Удержанная сумма использована полностью — возврата нет.' },
    },
    // «Олиб келганда тўлаш» (эга 2026-12-08): ҳеч нарса ечилмаган — якуний сумма курьерга тўланади.
    on_delivery: {
      uz_Cyrl: { title: 'Маҳсулотлар тортилди', body: 'Якуний сумма: {total} сўм. Буюртма олиб келинганда курьерга тўлайсиз (нақд ёки карта).' },
      uz_Latn: { title: 'Mahsulotlar tortildi', body: "Yakuniy summa: {total} söm. Buyurtma olib kelinganda kuryerga tölaysiz (naqd yoki karta)." },
      ru: { title: 'Товары взвешены', body: 'Итоговая сумма: {total} сум. Оплата курьеру при получении (наличные или карта).' },
    },
  });
  const fmtSum = (n) => String(Math.max(0, Math.trunc(Number(n) || 0))).replace(/\B(?=(\d{3})+(?!\d))/g, ' ');
  /** Барча тортиладиган қатор тортилгач — БИР МАРТА (smWeighNotified) харидорга хабар. Best-effort. */
  async function notifyWeighResult(orderId) {
    try {
      const ref = db.collection(ORDERS).doc(orderId);
      const od = await db.runTransaction(async (t) => {
        const s = await t.get(ref);
        const x = s.exists ? (s.data() || {}) : null;
        if (!x || x.smWeighPending === true || x.smWeighNotified === true) return null;
        if (!(Array.isArray(x.items) ? x.items : []).some((l) => l && l.weighed && !l.removed && l.actualQty != null)) return null;
        t.update(ref, { smWeighNotified: true });
        return x;
      });
      if (!od) return;
      const refund = Number((od.smRefundByAction || {}).weigh) || 0;
      const kind = od.payOnDelivery === true ? 'on_delivery' : (refund > 0 ? 'refund' : (Number(od.smCapDiscount) > 0 ? 'covered' : 'exact'));
      await notifyCustomer(String(od.userPhone || ''), WEIGH_DONE_TEXT[kind], { total: fmtSum(od.total), refund: fmtSum(refund) }, {
        source: 'supermarket_weighed', dataType: 'supermarket_weighed', extraNews: { orderId }, extraData: { orderId },
      });
    } catch (e) {
      log({ action: 'notifyWeighResult', result: 'error', errorCode: 'NOTIFY_FAILED', orderId });
    }
  }

  exportsObj.adminSettleSupermarketWeights = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const { uid: actor, role: actorRole } = await requireOperator(context);
    const orderId = typeof (data && data.orderId) === 'string' ? data.orderId.trim() : '';
    const raw = data && data.lines;
    if (!orderId || orderId.includes('/') || !Array.isArray(raw) || raw.length < 1 || raw.length > LIMITS.items) {
      throw fail('invalid-argument', 'INVALID_REQUEST');
    }
    const input = raw.map((r) => ({
      productId: isPlainObject(r) && typeof r.productId === 'string' ? r.productId.trim() : '',
      actualQty: isPlainObject(r) ? r.actualQty : null,
    }));
    if (input.some((r) => !r.productId)) throw fail('invalid-argument', 'INVALID_REQUEST');
    let out;
    try {
      out = await adjustOrder({
        orderId, actor, actorRole, action: 'weigh',
        mutate: (lines, od) => applyWeights(lines, input, holdSpecOfOrder(od)),
        auditExtra: { lines: input.map((r) => ({ productId: r.productId, actualQty: r.actualQty })) },
      });
    } catch (e) {
      rethrow(e, 'adminSettleSupermarketWeights', { orderId, userId: actor });
    }
    if (out.changed) await notifyWeighResult(orderId);
    log({ action: 'adminSettleSupermarketWeights', result: 'ok', orderId, userId: actor, changed: out.changed, refund: out.refund, duration: Date.now() - started });
    return { ok: true, orderId, changed: out.changed, refund: out.refund, total: out.total };
  });

  exportsObj.adminRemoveSupermarketLine = functions.https.onCall(async (data, context) => {
    const { uid: actor, role: actorRole } = await requireOperator(context);
    const orderId = typeof (data && data.orderId) === 'string' ? data.orderId.trim() : '';
    const productId = typeof (data && data.productId) === 'string' ? data.productId.trim() : '';
    const reason = typeof (data && data.reason) === 'string' ? data.reason.trim().slice(0, LIMITS.reason) : '';
    if (!orderId || orderId.includes('/') || !productId) throw fail('invalid-argument', 'INVALID_REQUEST');
    if (!reason) throw fail('invalid-argument', 'REASON_REQUIRED');
    let out;
    try {
      out = await adjustOrder({
        orderId, actor, actorRole, action: 'remove',
        mutate: (lines) => {
          const idx = lines.findIndex((l) => l.productId === productId);
          if (idx < 0) return { ok: false, code: 'LINE_NOT_FOUND', details: { productId } };
          if (lines[idx].removed) return { ok: true, changed: false, lines }; // қайта юбориш — идемпотент
          if (lines.filter((l) => !l.removed).length <= 1) return { ok: false, code: 'LAST_LINE' };
          const l = lines[idx];
          const qMilli = toMilli(l.actualQty != null ? l.actualQty : l.qty);
          // Етишмовчилик жавоби келмаган (30 дақиқа) — админ олади; ҳолат тарихда қолади.
          const sh = linePending(l) ? { shortage: { ...l.shortage, state: 'admin_removed', resolvedBy: actor, resolvedAtMs: now() } } : {};
          const next = lines.map((x, i) => (i === idx ? { ...x, ...sh, removed: { reason, by: actor, atMs: now() } } : x));
          // Етишмовчилик белгиланган қатор (эга 2026-12-03, «В»): йўқ маҳсулот омборга «қайтарилмайди» (ортиқча сотув бўлмасин).
          return { ok: true, changed: true, lines: next, stockDeltas: shortageNoReturn(l) ? {} : { [productId]: qMilli } };
        },
        auditExtra: { productId, reason },
      });
    } catch (e) {
      rethrow(e, 'adminRemoveSupermarketLine', { orderId, productId, userId: actor });
    }
    if (out.changed && out.userId) {
      try {
        const lang = normalizeLang(await langOfPhone(db, out.userId));
        const texts = {
          uz_Cyrl: { title: 'Буюртмадан маҳсулот олинди', body: `Битта маҳсулот ҳозир йўқ. ${out.refund} сўм ҳамёнингизга қайтарилди.` },
          uz_Latn: { title: 'Buyurtmadan mahsulot olindi', body: `Bitta mahsulot hozir yöq. ${out.refund} söm hamyoningizga qaytarildi.` },
          ru: { title: 'Товар удалён из заказа', body: `Одного товара сейчас нет. ${out.refund} сум возвращено в кошелёк.` },
        };
        const msg = texts[lang] || texts.uz_Cyrl;
        await notifyUserInApp({
          userId: out.userId, title: msg.title, body: msg.body, category: 'order', source: 'supermarket_line_removed',
          dataType: 'supermarket_line_removed', screen: 'orders', extraNews: { orderId }, extraData: { orderId },
        });
      } catch (e) {
        log({ action: 'adminRemoveSupermarketLine', result: 'notify_error', orderId, errorCode: 'NOTIFY_FAILED' });
      }
    }
    log({ action: 'adminRemoveSupermarketLine', result: 'ok', orderId, productId, userId: actor, changed: out.changed, refund: out.refund });
    return { ok: true, orderId, changed: out.changed, refund: out.refund, total: out.total };
  });

  // ── 6. Етишмовчилик (2-босқич, эга 2026-11-21): админ хабар беради → мижоз танлайди ──
  const idOk = (v, re) => typeof v === 'string' && re.test(v.trim());

  exportsObj.adminReportSupermarketShortage = functions.https.onCall(async (data, context) => {
    const { uid: actor, role: actorRole } = await requireOperator(context);
    const d = data || {};
    const orderId = typeof d.orderId === 'string' ? d.orderId.trim() : '';
    const productId = typeof d.productId === 'string' ? d.productId.trim() : '';
    const subsRaw = d.substitutes == null ? [] : d.substitutes;
    if (!orderId || orderId.includes('/') || !productId || productId.includes('/') || typeof d.availableQty !== 'number'
        || !Array.isArray(subsRaw) || subsRaw.length > SHORTAGE_SUBS_MAX || !subsRaw.every((s) => idOk(s, PRODUCT_ID_RE))) {
      throw fail('invalid-argument', 'INVALID_REQUEST');
    }
    const subs = subsRaw.map((s) => s.trim());
    if (new Set(subs).size !== subs.length) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'substitutes' });
    let out;
    try {
      out = await adjustOrder({
        orderId, actor, actorRole, action: 'shortage_report',
        preRead: async (t) => {
          const snaps = await Promise.all(subs.map((id) => t.get(db.collection(PRODUCTS).doc(id))));
          return snaps.map((s, i) => ({ offerId: subs[i], data: s.exists ? (s.data() || {}) : null }));
        },
        mutate: (lines, od, subsData) => applyShortageReport(lines, { productId, availableQty: d.availableQty, subs: subsData, actor, nowMs: now() }),
        auditExtra: { productId, availableQty: d.availableQty, substitutes: subs },
      });
    } catch (e) {
      rethrow(e, 'adminReportSupermarketShortage', { orderId, productId, userId: actor });
    }
    if (out.changed && out.userId) {
      await notifyCustomer(out.userId, d.availableQty === 0 ? SHORTAGE_NONE_TEXT : SHORTAGE_TEXT, { name: (out.info && out.info.name) || '' }, {
        source: 'supermarket_shortage', dataType: 'supermarket_shortage', extraNews: { orderId, productId }, extraData: { orderId, productId },
      });
    }
    if (out.changed) await zeroOfferStockAfterShortage(productId, null);
    log({ action: 'adminReportSupermarketShortage', result: 'ok', orderId, productId, userId: actor, changed: out.changed });
    return { ok: true, orderId, productId, changed: out.changed, answerWithinMin: SHORTAGE_ANSWER_MS / 60000 };
  });

  /**
   * Эга 2026-12-03 «В»: етишмовчилик белгиланса (қисман ёки умуман) — таклиф қолдиғи 0 ва «тугади»: бошқа харидорлар йўқ
   * маҳсулотни буюртма қилмасин. Ҳамкор ҳақиқий миқдорни киритса — сотувга қайтади (мавжуд «келганда хабар» оқими).
   * [partnerKey] — ҳамкор йўли: фақат ўз таклифи; null — админ. Best-effort (хато буюртмага таъсир қилмайди).
   */
  async function zeroOfferStockAfterShortage(productId, partnerKey) {
    try {
      const pRef = db.collection(PRODUCTS).doc(productId);
      await db.runTransaction(async (t) => {
        const s = await t.get(pRef);
        const x = s.exists ? (s.data() || {}) : null;
        if (!x || (partnerKey && x.smPartnerKey !== partnerKey)) return;
        if (!(Number(x.stock) > 0) && x.smStatus !== 'active') return;
        t.update(pRef, { stock: 0, ...(x.smStatus === 'active' ? { smStatus: 'out_of_stock', smAutoOutOfStock: true } : {}), updatedAt: ts() });
      });
    } catch (e) {
      log({ action: 'zeroOfferStockAfterShortage', result: 'error', errorCode: 'STOCK_ZERO_FAILED', productId });
    }
  }

  exportsObj.respondSupermarketShortage = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = callerUidOrThrow(context);
    const d = data || {};
    const orderId = typeof d.orderId === 'string' ? d.orderId.trim() : '';
    const productId = typeof d.productId === 'string' ? d.productId.trim() : '';
    const choice = String(d.choice || '');
    const clientRequestId = typeof d.clientRequestId === 'string' ? d.clientRequestId.trim() : '';
    const offerId = typeof d.offerId === 'string' ? d.offerId.trim() : '';
    const qty = d.qty == null ? null : d.qty;
    if (!orderId || orderId.includes('/') || !productId || productId.includes('/') || !SHORTAGE_CHOICES.includes(choice)
        || !CLIENT_REQ_RE.test(clientRequestId) || (choice === 'substitute' && !PRODUCT_ID_RE.test(offerId))
        || (qty != null && (typeof qty !== 'number' || choice === 'remove'))) {
      throw fail('invalid-argument', 'INVALID_REQUEST');
    }
    const idemRef = db.collection(IDEM).doc(`sm_short_${uid}_${clientRequestId}`);
    const authorize = (od) => { if (canonicalUid(String(od.userPhone || '')) !== uid) throw fail('permission-denied', 'PERMISSION_DENIED'); };
    let out;
    try {
      out = await adjustOrder({
        orderId, actor: uid, actorRole: 'client', action: `shortage_${choice}`,
        idem: { ref: idemRef, type: 'respondSupermarketShortage' },
        authorize,
        preRead: async (t) => {
          if (choice !== 'substitute') return null;
          // Устама (эга 2026-12-07): алмаштириш ҳам ХАРИДОР нархида (созлама шу транзакцияда).
          const [s, ms] = await Promise.all([
            t.get(db.collection(PRODUCTS).doc(offerId)), t.get(db.collection(smMarkup.MARKUP_DOC[0]).doc(smMarkup.MARKUP_DOC[1])),
          ]);
          const cfg = smMarkup.markupOf(ms.exists ? ms.data() : null);
          return s.exists ? { ...smMarkup.applyMarkupToOffer(cfg, offerId, s.data() || {}), _markupVersion: cfg.version } : null;
        },
        mutate: (lines, od, offerData) => applyShortageChoice(lines, {
          productId, choice, offerId, qty, offerData, feeBp: feeSpecOfOrder(od),
          hold: holdSpecOfOrder(od), actor: uid, nowMs: now(),
        }),
        auditExtra: { productId, choice, ...(offerId ? { offerId } : {}), ...(qty != null ? { qty } : {}) },
      });
    } catch (e) {
      // Охирги маҳсулот (эга 2026-12-03 аудит «тузат»): олиб ташлаш = буюртмани бекор қилиш, тўлиқ қайтим.
      const code = e && e.details && e.details.code;
      if (choice === 'remove' && code === 'LAST_LINE') {
        try {
          out = await cancelOrderForShortage({ orderId, productId, actor: uid, actorRole: 'client', authorize, idem: { ref: idemRef, type: 'respondSupermarketShortage' } });
        } catch (e2) {
          rethrow(e2, 'respondSupermarketShortage', { orderId, productId, userTail: uid.slice(-4), choice, step: 'cancel' });
        }
      } else {
        rethrow(e, 'respondSupermarketShortage', { orderId, productId, userTail: uid.slice(-4), choice });
      }
    }
    if (!out.duplicate) {
      const name = (out.info && out.info.name) || '';
      await notifyPartnerShortageAnswer(orderId, productId, out.cancelled ? 'cancelled' : choice, { name, qty: qty != null ? qty : '' });
      if (out.cancelled && out.userId) {
        await notifyCustomer(out.userId, SHORTAGE_CANCEL_TEXT, { refund: fmtSum(out.refund) }, {
          source: 'supermarket_shortage_cancel', dataType: 'supermarket_shortage', extraNews: { orderId }, extraData: { orderId },
        });
      }
    }
    // Эга 2026-12-03: маҳсулот қолмаган бўлса — харидор рози бўлса «келганда хабар беринг» навбатига (тўловсиз).
    if (d.notifyWhenBack === true && choice === 'remove' && !out.duplicate) await waitlistAdd(uid, productId, 'shortage');
    log({ action: 'respondSupermarketShortage', result: 'ok', orderId, productId, userTail: uid.slice(-4), choice, refund: out.refund, debit: out.debit, duplicate: !!out.duplicate, duration: Date.now() - started });
    return {
      ok: true, orderId, productId, choice, refund: out.refund || 0, debit: out.debit || 0, total: out.total,
      ...(out.cancelled ? { cancelled: true } : {}), ...(out.duplicate ? { duplicate: true } : {}),
    };
  });

  // ── 6б. «Келганда хабар беринг» ва қолдиқ огоҳлантириши (эга 2026-12-03) ──
  // Навбат: sm_stock_waitlist/{productId}_{uid} — фақат CF (rules'да match йўқ). Тўлов ЙЎҚ, бронь ЙЎҚ: маҳсулот келганда
  // хабар — харидор истаса оддий буюртма беради. Таклифда smWaitCount — ҳамкорга «N харидор кутмоқда».
  const WAITLIST = 'sm_stock_waitlist';
  const BACK_TEXT = Object.freeze({
    uz_Cyrl: { title: 'Маҳсулот яна сотувда', body: '«{name}» келди. Истасангиз, AVA Супермаркетда буюртма беришингиз мумкин.' },
    uz_Latn: { title: 'Mahsulot yana sotuvda', body: '«{name}» keldi. Istasangiz, AVA Supermarketda buyurtma berişingiz mumkin.' },
    ru: { title: 'Товар снова в продаже', body: '«{name}» поступил. Если хотите, можете заказать в AVA Супермаркете.' },
  });
  const LOW_STOCK_TEXT = Object.freeze({
    uz_Cyrl: { title: 'Маҳсулот камайди', body: '«{name}»: {left} қолди ({pct} %). Миқдорни янгиланг — тугаса харидорга кўринмайди.' },
    uz_Latn: { title: 'Mahsulot kamaydi', body: "«{name}»: {left} qoldi ({pct} %). Miqdorni yangilang — tugasa xaridorga körinmaydi." },
    ru: { title: 'Товар заканчивается', body: '«{name}»: осталось {left} ({pct} %). Обновите количество — при нуле покупатели его не увидят.' },
  });
  const OUT_STOCK_TEXT = Object.freeze({
    uz_Cyrl: { title: 'Маҳсулот тугади', body: '«{name}» тугади. Миқдорни янгиласангиз, яна сотувга чиқади{wait}.' },
    uz_Latn: { title: 'Mahsulot tugadi', body: "«{name}» tugadi. Miqdorni yangilasangiz, yana sotuvga çiqadi{wait}." },
    ru: { title: 'Товар закончился', body: '«{name}» закончился. Обновите количество — он снова появится в продаже{wait}.' },
  });
  const WAIT_SUFFIX = Object.freeze({ uz_Cyrl: ' ({n} харидор кутмоқда)', uz_Latn: ' ({n} xaridor kutmoqda)', ru: ' (ждут покупателей: {n})' });

  /** Навбатга қўшиш (идемпотент: такрор — ўзгармайди, ҳисоблагич бир марта ошади). → true агар янги. */
  async function waitlistAdd(uid, productId, source) {
    const ref = db.collection(WAITLIST).doc(`${productId}_${uid}`);
    const pRef = db.collection(PRODUCTS).doc(productId);
    return db.runTransaction(async (t) => {
      const [w, p] = await Promise.all([t.get(ref), t.get(pRef)]);
      if (!p.exists || !(p.data() || {}).smGroupId) throw fail('not-found', 'PRODUCT_NOT_FOUND');
      if (w.exists && (w.data() || {}).active === true) return false;
      t.set(ref, { productId, uid, groupId: String((p.data() || {}).smGroupId), source, active: true, createdAt: ts(), notifiedAt: null });
      t.update(pRef, { smWaitCount: FV.increment(1) });
      return true;
    });
  }

  /** Харидор: «Келганда хабар беринг» — фақат ҳозир сотувда бўлмаган (тугаган) таклифга. */
  exportsObj.smWaitlistSubscribe = functions.https.onCall(async (data, context) => {
    const uid = callerUidOrThrow(context);
    const productId = String((data && data.productId) || '').trim();
    if (!PRODUCT_ID_RE.test(productId)) throw fail('invalid-argument', 'INVALID_REQUEST');
    const p = await db.collection(PRODUCTS).doc(productId).get();
    const x = p.exists ? (p.data() || {}) : null;
    if (!x || !x.smGroupId || x.smSample === true) throw fail('not-found', 'PRODUCT_NOT_FOUND');
    const stock = toMilli(Number(x.stock));
    if (x.smStatus === 'active' && stock != null && stock > 0) throw fail('failed-precondition', 'ALREADY_AVAILABLE');
    const added = await waitlistAdd(uid, productId, 'catalog');
    log({ action: 'smWaitlistSubscribe', result: 'ok', productId, userTail: uid.slice(-4), added });
    return { ok: true, added };
  });

  /**
   * Қолдиқ ўзгариши (эга 2026-12-03): яна сотувда → навбатдагиларга хабар (бир марта, навбат ёпилади); ҳамкорга —
   * «{pct} % қолди» (бир марта, янги миқдор киритилгунча) ва «тугади» (кутаётганлар сони билан). Best-effort.
   */
  exportsObj.onSupermarketStockChange = functions.runWith(fnCaps.trigger()).firestore
    .document(`${PRODUCTS}/{productId}`)
    .onUpdate(async (change, context) => {
      const productId = context.params.productId;
      const before = change.before.data() || {};
      const after = change.after.data() || {};
      if (!after.smGroupId) return null;
      const flowSnap = await db.collection(smPartners.FLOW_DOC[0]).doc(smPartners.FLOW_DOC[1]).get();
      const flow = smPartners.partnerFlowOf(flowSnap.exists ? flowSnap.data() : null);
      const tr = smPartners.stockTransition(before, after, flow.lowStockPct);
      if (!tr.backInStock && !tr.lowStock && !tr.outOfStock) return null;
      const name = String(after.name || productId).slice(0, 80);
      const unitTxt = (UNIT_LABELS[after.unit] || {});
      const notifyPartner = async (texts, vars) => {
        const pp = await change.after.ref.collection('private').doc('partner').get();
        const sellerId = pp.exists ? String((pp.data() || {}).sellerId || '') : '';
        if (!sellerId) return;
        const u = await userDocRef(canonicalUid(sellerId));
        if (!u) return;
        const lang = normalizeLang(u.data.appLang);
        const m = texts[lang] || texts.uz_Cyrl;
        const v = typeof vars === 'function' ? vars(lang) : vars;
        const fill = (s) => Object.entries(v).reduce((acc, [k, x]) => acc.split(`{${k}}`).join(String(x)), s);
        await notifyUserInApp({ userId: u.ref.id, title: m.title, body: fill(m.body), category: 'order', source: 'sm_partner_stock', dataType: 'sm_partner_stock', extraData: { productId } });
      };
      try {
        if (tr.lowStock) {
          await change.after.ref.update({ smLowStockAlerted: true });
          const left = fromMilli(toMilli(Number(after.stock)));
          await notifyPartner(LOW_STOCK_TEXT, (lang) => ({ name, left: `${left} ${unitTxt[lang] || ''}`.trim(), pct: flow.lowStockPct }));
        }
        if (tr.outOfStock) {
          const n = Number.isInteger(after.smWaitCount) ? after.smWaitCount : 0;
          await notifyPartner(OUT_STOCK_TEXT, (lang) => ({ name, wait: n > 0 ? WAIT_SUFFIX[lang].replace('{n}', String(n)) : '' }));
        }
        if (tr.backInStock) {
          const snap = await db.collection(WAITLIST).where('productId', '==', productId).where('active', '==', true).limit(500).get();
          for (const d of snap.docs) {
            const w = d.data() || {};
            const u = await userDocRef(canonicalUid(String(w.uid || '')));
            if (u) {
              const m = BACK_TEXT[normalizeLang(u.data.appLang)] || BACK_TEXT.uz_Cyrl;
              await notifyUserInApp({
                userId: u.ref.id, title: m.title, body: m.body.replace('{name}', name), category: 'info', screen: 'supermarket',
                source: 'sm_back_in_stock', dataType: 'sm_back_in_stock', extraNews: { productId }, extraData: { productId, groupId: String(after.smGroupId) },
              });
            }
            await d.ref.update({ active: false, notifiedAt: ts() });
          }
          if (snap.size) await change.after.ref.update({ smWaitCount: 0 });
          log({ action: 'onSupermarketStockChange', result: 'ok', productId, backInStock: snap.size });
        }
      } catch (e) {
        log({ action: 'onSupermarketStockChange', result: 'notify_error', productId, errorCode: 'NOTIFY_FAILED' });
      }
      return null;
    });

  // ── 7. Ҳафталик саватлар (2-босқич): эслатма вақти — фақат сервер ҳисоблайди ──
  const TS = admin.firestore.Timestamp;
  const msOf = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : null);

  exportsObj.onSmListWrite = functions.runWith(fnCaps.trigger()).firestore
    .document('users/{userId}/sm_lists/{listId}')
    .onWrite(async (change, context) => {
      if (!change.after.exists) return null;
      const ref = change.after.ref;
      const res = await db.runTransaction(async (t) => {
        const s = await t.get(ref);
        if (!s.exists) return 'gone';
        const x = s.data() || {};
        const problem = listShapeProblem(x);
        const key = !problem && x.remind.enabled === true ? `${x.remind.weekday}:${x.remind.minute}` : null;
        const cur = msOf(x.remindNextAt);
        const desired = !key ? null : (x.remindKey === key && cur != null ? cur : nextRemindAtMs(x.remind, now()));
        const patch = {};
        if (desired !== cur) patch.remindNextAt = desired == null ? FV.delete() : TS.fromMillis(desired);
        if ((x.remindKey || null) !== key) patch.remindKey = key == null ? FV.delete() : key;
        if ((x.smInvalid || null) !== (problem || null)) patch.smInvalid = problem ? problem : FV.delete();
        if (!Object.keys(patch).length) return 'noop';
        t.update(ref, patch);
        return problem ? `invalid:${problem}` : 'scheduled';
      });
      log({ action: 'onSmListWrite', listId: context.params.listId, result: res });
      return null;
    });

  async function runWeeklyReminders() {
    const nowMs = now();
    const [snap, settingsSnap] = await Promise.all([
      db.collectionGroup('sm_lists').where('remindNextAt', '<=', TS.fromMillis(nowMs)).orderBy('remindNextAt').limit(REMIND_BATCH).get(),
      db.collection(SETTINGS_DOC[0]).doc(SETTINGS_DOC[1]).get(),
    ]);
    void settingsSnap; // эски: stage/testerIds — энди модул созламаси (фойдаланувчи профил тумани)
    let sent = 0;
    let skipped = 0;
    for (const doc of snap.docs) {
      // Даъво (claim) олдин: кейинги вақт ёзилади → бир эслатма бир марта (энг кўпи битта; push йиқилса — ўтказиб юборилади).
      const claimed = await db.runTransaction(async (t) => {
        const s = await t.get(doc.ref);
        if (!s.exists) return null;
        const x = s.data() || {};
        const due = msOf(x.remindNextAt);
        if (due == null || due > nowMs) return null;
        const valid = !listShapeProblem(x) && x.remind.enabled === true;
        t.update(doc.ref, valid
          ? { remindNextAt: TS.fromMillis(advanceRemindMs(due, nowMs)), remindLastSentAt: ts() }
          : { remindNextAt: FV.delete(), remindKey: FV.delete() });
        return valid;
      });
      if (!claimed) { skipped += 1; continue; }
      const userDocId = doc.ref.parent.parent.id;
      const userSnap = await db.collection('users').doc(userDocId).get();
      if (!userSnap.exists) { skipped += 1; continue; }
      const u = userSnap.data() || {};
      const uid = canonicalUid(userDocId);
      if (!(await supermarketGate(db, { uid, districtId: '', requireDistrict: false, nowMs, role: String(u.role || 'user') })).allowed) { skipped += 1; continue; }
      const m = REMIND_TEXT[normalizeLang(u.appLang)] || REMIND_TEXT.uz_Cyrl;
      try {
        await notifyUserInApp({
          userId: uid, title: m.title, body: m.body, category: 'info', source: 'sm_weekly_reminder', dataType: 'sm_weekly_reminder',
          screen: 'supermarket', extraNews: { smListId: doc.id }, extraData: { smListId: doc.id },
        });
        sent += 1;
      } catch (e) {
        skipped += 1;
        log({ action: 'smWeeklyReminder', result: 'notify_error', errorCode: 'NOTIFY_FAILED', listId: doc.id });
      }
    }
    log({ action: 'smWeeklyReminder', result: 'ok', due: snap.size, sent, skipped, full: snap.size === REMIND_BATCH });
    return { due: snap.size, sent, skipped };
  }

  exportsObj.smWeeklyReminder = fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 15 minutes')
    .timeZone('Asia/Tashkent')
    .onRun(() => runWeeklyReminders());

  /**
   * Совға олувчига хабар (эга 2026-11-27): буюртма курьерга ўтганда (courier|in_delivery / courier_picked|arrived),
   * БИР марта — `giftNotifiedAt` транзакцияда даъво қилинади (қайта ишга тушиш/retry — такрор йўқ). Хабар best-effort.
   */
  async function maybeNotifyGiftDispatch(change, orderId) {
    const claimed = await db.runTransaction(async (t) => {
      const s = await t.get(change.after.ref);
      const od = s.exists ? (s.data() || {}) : {};
      if (!od.gift || od.giftNotifiedAt || !hol().giftDispatched(od)) return null;
      t.update(change.after.ref, { giftNotifiedAt: ts() });
      return od;
    });
    if (!claimed) return 'noop';
    const sent = await notifyGiftRecipient(claimed.gift, claimed.userPhone, claimed.smDeliveryCodeRequired === true ? orderId : null);
    log({ action: 'notifyGiftRecipient', orderId, result: sent ? 'sent' : 'skipped' });
    return sent ? 'sent' : 'skipped';
  }

  // ── Бекор/рад → stock қайтади (бир марта); совға курьерга ўтди → олувчига хабар (бир марта) ──
  exportsObj.onSupermarketOrderCancelStock = functions.runWith(fnCaps.trigger()).firestore
    .document(`${ORDERS}/{orderId}`)
    .onUpdate(async (change, context) => {
      const after = change.after.data() || {};
      if (after.subtype !== 'supermarket') return null;
      if (after.gift && !after.giftNotifiedAt && hol().giftDispatched(after)) {
        await maybeNotifyGiftDispatch(change, context.params.orderId);
      }
      // Сотув ҳисоблагичи (эга 2026-12-22, «Кўп олинган»): етказилган буюртма — бир марта. Янги trigger эмас — `orders`
      // ҳар ёзувида иккинчи чақирув бўлмасин (37-банд); етказилди ва бекор бир-бирини истисно қилади.
      if (after.smSoldCounted !== true && smSoldCountable(after)) {
        try {
          await countSmSold(change.after.ref, context.params.orderId);
        } catch (e) {
          log({ action: 'countSmSold', orderId: context.params.orderId, result: 'failed', errorCode: 'SM_SOLD_COUNT_FAILED', error: String(e && e.message || e) });
        }
      }
      if (after.smStockRestored === true) return null;
      if (!isCancelled(after) || isCancelled(change.before.data() || {})) return null;
      const orderId = context.params.orderId;
      const result = await db.runTransaction(async (t) => {
        const snap = await t.get(change.after.ref);
        const od = snap.data() || {};
        if (od.smStockRestored === true || !isCancelled(od)) return 'noop';
        const deltas = {};
        for (const l of (Array.isArray(od.items) ? od.items : [])) {
          // «В» (эга 2026-12-03, аудит «тузат»): етишмовчилик белгиланган қатор бекор қилинганда ҳам омборга ҚАЙТМАЙДИ —
          // таклиф 0 да қолади, «маҳсулот келди» хабари кетмайди; ҳамкор ҳақиқий миқдорни ўзи киритади.
          if (l.removed || shortageNoReturn(l)) continue;
          const q = toMilli(l.actualQty != null ? l.actualQty : l.qty);
          if (q > 0) deltas[l.productId] = (deltas[l.productId] || 0) + q;
        }
        const pids = Object.keys(deltas);
        const refs = pids.map((p) => db.collection(PRODUCTS).doc(p));
        const snaps = await Promise.all(refs.map((r) => t.get(r)));
        // Рағбат гранти тикланади (эга 2026-11-26). Идемпотент: incentive_ledger/refund_{orderId}_{grantId} —
        // мавжуд бекор қилиш йўли (adminSetOrderStatus/customerCancelOrder) аввал тиклаган бўлса — ўтказиб юборилади.
        const incCtx = await incentivesLib.prepareIncentiveRefundInTx(t, db, orderId, od);
        incentivesLib.commitIncentiveRefundInTx(t, db, admin, incCtx, { actor: 'system:onSupermarketOrderCancelStock', nowMs: now() });
        snaps.forEach((s, i) => {
          if (!s.exists) return;
          const cur = toMilli(Number((s.data() || {}).stock)) || 0;
          const patch = { stock: fromMilli(cur + deltas[pids[i]]) };
          if (autoOut(s.data())) Object.assign(patch, { smStatus: 'active', smAutoOutOfStock: false });
          t.update(refs[i], patch);
        });
        t.update(change.after.ref, { smStockRestored: true });
        return 'restored';
      });
      log({ action: 'onSupermarketOrderCancelStock', orderId, result });
      return null;
    });

  /**
   * Сотув ҳисоблагичи (эга 2026-12-22): `platform_products.smSoldMilli` += етказилган миқдор (милли, бутун), таклиф бўйича.
   * ИДЕМПОТЕНТ: транзакцияда буюртма қайта ўқилади — `smSoldCounted` бўлса ёки етказилмаган/бекор бўлса ҳеч нарса;
   * акс ҳолда ҳисоблагичлар ва белги БИТТА commit'да (retry/параллел trigger — фақат биттаси ёзади). Ўчирилган таклиф —
   * ўтказилади (stub ҳужжат ясалмайди). Гуруҳ бўйича сон — иловада таклифлар йиғиндиси (алоҳида ҳужжат/ўқиш йўқ).
   * Client ёзолмайди: rules `platform_products` SM ҳужжатида фақат goodsKind/sortOrder/updatedAt (админ).
   */
  async function countSmSold(orderRef, orderId) {
    const result = await db.runTransaction(async (t) => {
      const snap = await t.get(orderRef);
      const od = snap.exists ? (snap.data() || {}) : {};
      if (od.smSoldCounted === true || !smSoldCountable(od)) return 'noop';
      const deltas = smSoldDeltasOf(od);
      const pids = Object.keys(deltas);
      const refs = pids.map((p) => db.collection(PRODUCTS).doc(p));
      const snaps = await Promise.all(refs.map((r) => t.get(r)));
      let counted = 0;
      snaps.forEach((s, i) => {
        if (!s.exists) return;
        t.update(refs[i], { smSoldMilli: FV.increment(deltas[pids[i]]) });
        counted += 1;
      });
      t.update(orderRef, { smSoldCounted: true, smSoldCountedAt: ts() });
      return `counted_${counted}`;
    });
    log({ action: 'countSmSold', orderId, result });
    return result;
  }

  // Ички API (Excel импорт модули учун — таклиф ёзиш йўли ягона бўлсин, 7-банд).
  // ── Ҳамкорлар (эга 2026-11-28) ──
  const SELLERS = 'wholesale_sellers';
  const PARTNERS = smPartners.PARTNERS;
  /**
   * «AVA ҳамкори» (эга 2026-12-03): sm_partners/{sellerId} фаол + жорий оферта → {id, key, companyName, directions}.
   * Ҳужжат id — сотувчи id (12 ёки эски 9 хонали; мавжуд Улгуржи ҳужжати бўлса ўша — таклиф калити ўзгармасин).
   * Аввал тасдиқланган Улгуржи сотувчиси ҳам қайта рўйхатдан ўтади (эга: мақом янгидан, оферта қабул).
   */
  async function requirePartner(context, { forOrders = false } = {}) {
    const uid = callerUidOrThrow(context);
    // Ҳужжат (12/9 хонали — битта сўровда) ва хизмат ҳудудлари параллел (эга 2026-12-04 «супермаркет экранлари секин»);
    // аввал: 12 хонали → 9 хонали → хизмат ҳудудлари — учта кетма-кет сўров.
    const [p, sr] = await Promise.all([docByPhoneIds(PARTNERS, uid), forOrders ? null : loadServiceRegions()]);
    if (p) {
      const { id, data: x } = p;
      // Бажарилаётган буюртмалар (эга 2026-12-03, оферта 9-банд): тўхтатилган / чиқиб кетган / янги офертани кутаётган
      // ҳамкор ҳам ўз буюртмаларини кўради ва тайёрлаб топширади — янги маҳсулот қўша олмайди.
      if (forOrders) {
        return {
          id, key: partnerKeyOf(id), companyName: String(x.companyName || '').trim().slice(0, 120),
          directions: partnerDirectionsLimit(x), regionId: String(x.regionId || ''),
        };
      }
      if (x.status === 'suspended') throw fail('permission-denied', 'PARTNER_SUSPENDED');
      if (x.status === 'left') throw fail('permission-denied', 'PARTNER_LEFT');
      if (smPartners.partnerActive(x)) {
        // Таклиф вилояти — хизмат вилояти (эга 2026-12-03: туман бошқа вилоят марказига бириктирилган бўлиши мумкин).
        return {
          id, key: partnerKeyOf(id), companyName: String(x.companyName || '').trim().slice(0, 120),
          directions: partnerDirectionsLimit(x),
          regionId: smPartners.serviceRegionOf(String(x.districtId || ''), String(x.regionId || ''), sr),
        };
      }
    }
    throw fail('permission-denied', 'PARTNER_NOT_APPROVED');
  }
  /**
   * Ҳамкор йўналиш чеклови (эга 2026-12-25): админ «Ҳаммаси» берган (directionsAll) → null — чеклов йўқ
   * (upsertOfferTx фақат рўйхат бўлса текширади); акс ҳолда танланган рўйхат. Эски ҳужжатларда directionsAll йўқ → рўйхат.
   */
  function partnerDirectionsLimit(x) {
    return x.directionsAll === true ? null : (Array.isArray(x.directions) ? x.directions : []);
  }
  /**
   * 12 ёки 9 хонали id'даги биринчи мавжуд ҳужжат (12 хоналиси устун): {id, ref, data} | null.
   * Иккала вариант БИТТА сўровда (эга 2026-12-04 «ҳамкор бўлиш секин очилади») — аввал кетма-кет икки сўров эди.
   */
  async function docByPhoneIds(collection, uid) {
    const ids = [...new Set([uid, uid.slice(3)].filter(Boolean))];
    const refs = ids.map((id) => db.collection(collection).doc(id));
    const snaps = await db.getAll(...refs);
    const i = snaps.findIndex((s) => s.exists);
    return i < 0 ? null : { id: ids[i], ref: refs[i], data: snaps[i].data() || {} };
  }
  /** Жорий фойдаланувчининг ҳамкор ҳужжати (йўқ — null): {id, ref, data}. */
  async function partnerDocOf(uid) {
    return docByPhoneIds(PARTNERS, uid);
  }
  /** Мавжуд Улгуржи ҳужжати (12 ёки 9 хонали) — таклиф калити шу id'дан (эски таклифлар йўқолмасин). */
  async function wholesaleDocOf(uid) {
    const d = await docByPhoneIds(SELLERS, uid);
    return d && { id: d.id, data: d.data };
  }
  async function loadCommissionRates() {
    const s = await db.collection(smPartners.COMMISSION_DOC[0]).doc(smPartners.COMMISSION_DOC[1]).get();
    return smPartners.commissionRatesOf(s.exists ? s.data() : null);
  }
  const departmentIdsOf = (tax) => (Array.isArray(tax && tax.departments) ? tax.departments.map((d) => String(d.id)) : []);
  async function partnerAutoApprove() {
    return moderationModes.readModeAuto(db, 'supermarketPartner'); // yagona o'quvchi (moderation_modes.js)
  }

  /** Ҳамкор ўз таклифини яратади/таҳрирлайди: { sku, offer } (харид нархи/таъминотчи йўқ). */
  exportsObj.partnerUpsertSupermarketOffer = functions.https.onCall(async (data, context) => {
    const partner = await requirePartner(context);
    const productId = partnerProductId(partner.id, data && data.sku);
    if (!productId) throw fail('invalid-argument', 'OFFER_INVALID', { errors: ['SKU_INVALID sku'] });
    const offer = trimDeep(data && data.offer);
    const v = validateOffer(offer);
    if (!v.ok) throw fail('invalid-argument', 'OFFER_INVALID', { errors: v.errors });
    const autoApprove = await partnerAutoApprove();
    // Эга 2026-12-03 аудит: «Янги маҳсулот» — мавжуд артикулни устидан ёзмайди; stockSeen — формада кўрилган миқдор.
    const createOnly = data && data.createOnly === true;
    const stockSeen = data && typeof data.stockSeen === 'number' && Number.isFinite(data.stockSeen) && data.stockSeen >= 0 ? data.stockSeen : null;
    let out;
    try {
      out = await db.runTransaction((t) => upsertOfferTx(t, { productId, offer, cost: null, actor: partner.id, partner, autoApprove, createOnly, stockSeen }));
    } catch (e) {
      rethrow(e, 'partnerUpsertSupermarketOffer', { partnerKey: partner.key, productId });
    }
    log({ action: 'partnerUpsertSupermarketOffer', result: 'ok', partnerKey: partner.key, productId, ...out });
    return { ok: true, productId, ...out };
  });

  /** Ҳамкорнинг ўз таклифлари (модерация ҳолати билан). */
  // Эга 2026-12-22: доим уйғоқлик Европа нусхасига (`partnerListSupermarketOffersEu`, home_callables_eu.js) кўчди —
  // Америка нусхаси эски APK'лар учун қолади, энди уйғоқ эмас.
  exportsObj.partnerListSupermarketOffers = functions.https.onCall(async (data, context) => {
    const partner = await requirePartner(context);
    const snap = await db.collection(PRODUCTS).where('smPartnerKey', '==', partner.key).limit(1000).get();
    const prefix = `${PARTNER_PREFIX}${partner.key}_`;
    return {
      ok: true,
      partnerKey: partner.key,
      // Ўчирилганлар (эга 2026-12-03) рўйхатда кўринмайди — ҳужжат эски буюртмалар/чеклар учун сақланади.
      offers: snap.docs.filter((d) => (d.data() || {}).smDeleted !== true).map((d) => {
        const x = d.data() || {};
        return {
          productId: d.id, sku: d.id.startsWith(prefix) ? d.id.slice(prefix.length) : d.id, name: x.name || '', price: x.price || 0,
          stock: x.stock == null ? null : x.stock, unit: x.unit || '', qtyStep: x.qtyStep || null, weighed: x.weighed === true,
          smGroupId: x.smGroupId || '', smVariety: x.smVariety || null, smQuality: x.smQuality || null, packLabel: x.packLabel || '',
          packQty: x.packQty == null ? null : x.packQty, packUnit: x.packUnit || null, packKind: x.packKind || null, imageUrl: x.imageUrl || '',
          smStatus: x.smStatus || 'hidden', smPartnerStatus: x.smPartnerStatus || x.smStatus || 'hidden', smModeration: x.smModeration || 'pending',
          smModerationReason: x.smModerationReason || '',
          // «Гуруч — деҳқондан» (эга 2026-11-29): таҳрирлашда йўқолмасин.
          description: x.description || '', imageUrls: Array.isArray(x.imageUrls) ? x.imageUrls : (x.imageUrl ? [x.imageUrl] : []),
          smHarvestYear: x.smHarvestYear == null ? null : x.smHarvestYear, smPacks: Array.isArray(x.smPacks) ? x.smPacks : null,
          smMinQty: x.smMinQty == null ? null : x.smMinQty,
          // Гуруҳ хусусиятлари (эга 2026-12-01): таҳрирлашда формада кўринсин.
          smAttrs: x.smAttrs && typeof x.smAttrs === 'object' ? x.smAttrs : null,
          smSeller: x.smSeller || null,
          // Эга 2026-12-03: «келганда хабар беринг» навбатидагилар сони.
          smWaitCount: Number.isInteger(x.smWaitCount) ? x.smWaitCount : 0,
          // Маҳсулот видеоси (эга 2026-12-07): сервер ёзган белги — шаклдаги «Видео» плиткаси ҳолати учун.
          video: x.video && typeof x.video === 'object' && typeof x.video.clipId === 'string'
            ? { clipId: x.video.clipId, posterUrl: x.video.posterUrl || '', seconds: Number.isInteger(x.video.seconds) ? x.video.seconds : 0 }
            : null,
        };
      }),
    };
  });

  /**
   * Ҳамкор маҳсулотини ўчиради (эга 2026-12-03 «ўчириш қўш»): { sku }. Юмшоқ ўчириш — каталогдан ва ҳамкор рўйхатидан
   * йўқолади (smDeleted, smStatus hidden), ҳужжат эски буюртмалар, чеклар ва аудит учун сақланади (16-банд). Идемпотент.
   * Жараёндаги буюртмалар қатори ўзгармайди (буюртмада нусха бор).
   */
  exportsObj.partnerDeleteSupermarketOffer = functions.https.onCall(async (data, context) => {
    const partner = await requirePartner(context);
    const productId = partnerProductId(partner.id, data && data.sku);
    if (!productId) throw fail('invalid-argument', 'INVALID_REQUEST');
    const ref = db.collection(PRODUCTS).doc(productId);
    const out = await db.runTransaction(async (t) => {
      const s = await t.get(ref);
      const x = s.exists ? (s.data() || {}) : null;
      if (!x || x.smPartnerKey !== partner.key) throw fail('permission-denied', 'OFFER_NOT_OWNED', { productId });
      if (x.smDeleted === true) return { already: true };
      // `video` (эга 2026-12-07) — маҳсулот видеоси белгиси ҳам олиб ташланади; клипнинг ўзи пастда ўчади.
      t.update(ref, { smDeleted: true, smDeletedAt: ts(), smStatus: 'hidden', smPartnerStatus: 'hidden', video: FV.delete(), updatedAt: ts() });
      t.set(db.collection(ADMIN_AUDIT).doc(), { kind: 'sm_partner_offer_deleted', actor: partner.id, target: `${PRODUCTS}/${productId}`, partnerKey: partner.key, name: String(x.name || ''), at: ts() });
      return { already: false };
    });
    // Таклиф ўчди — унинг маҳсулот видеоси (`sm_offer`) ҳам (идемпотент: қайта чақирилса топадигани қолмайди;
    // медиа/CDN — `onTvClipDeleted`). Хато ўчиришни бекор қилмайди (лог).
    const videoDeleted = await require('./product_video').createProductVideoService({ db, admin })
      .deleteProductClips(PRODUCTS, productId, 'sm_offer_deleted');
    out.videoDeleted = videoDeleted;
    log({ action: 'partnerDeleteSupermarketOffer', result: 'ok', partnerKey: partner.key, productId, ...out });
    return { ok: true, productId, ...out };
  });

  /**
   * Ҳамкорликни тугатиш (эга 2026-12-03, оферта 9-банд): бажарилмаган буюртма бўлса — рад (аввал топширсин). Ҳолат 'left',
   * тарих + аудит; маҳсулотлар каталогдан яширилади (қайта рўйхатдан ўтса — тикланади). Идемпотент.
   */
  exportsObj.partnerLeaveSupermarket = functions.https.onCall(async (data, context) => {
    const uid = callerUidOrThrow(context);
    const p = await partnerDocOf(uid);
    if (!p) throw fail('permission-denied', 'PARTNER_NOT_APPROVED');
    const key = partnerKeyOf(p.id);
    const oSnap = await db.collection(ORDERS).where('smPartnerKeys', 'array-contains', key).orderBy('createdAt', 'desc').limit(200).get();
    const open = oSnap.docs.filter((d) => {
      const od = d.data() || {};
      const part = (Array.isArray(od.smParts) ? od.smParts : []).find((x) => x && x.partnerKey === key);
      return part && part.ready !== true && smPartners.PART_READY_ORDER_STATUSES.includes(String(od.status || ''));
    }).length;
    if (open > 0) throw fail('failed-precondition', 'PARTNER_HAS_ACTIVE_ORDERS', { open });
    const out = await db.runTransaction(async (t) => {
      const cur = await t.get(p.ref);
      const prev = cur.data() || {};
      if (prev.status === 'left') return { changed: false };
      if (prev.status === 'suspended') throw fail('permission-denied', 'PARTNER_SUSPENDED');
      const version = (Number.isInteger(prev.version) ? prev.version : 0) + 1;
      const patch = { status: 'left', statusReason: '', leftAt: ts(), version, updatedAt: ts(), updatedBy: uid };
      t.update(p.ref, patch);
      t.create(p.ref.collection('history').doc(`v${version}`), { ...prev, ...patch, at: ts() });
      t.set(db.collection(ADMIN_AUDIT).doc(), { kind: 'sm_partner_left', actor: uid, target: `${PARTNERS}/${p.id}`, version, at: ts() });
      return { changed: true };
    });
    const offersHidden = await fanOutPartnerOffers(p.id, (x) => (x.smPartnerLeft === true && x.smStatus === 'hidden' ? null : { smPartnerLeft: true, smStatus: 'hidden' }));
    log({ action: 'partnerLeaveSupermarket', result: 'ok', userId: uid, ...out, offersHidden });
    return { ok: true, ...out, offersHidden };
  });

  /** Админ модерацияси: { productId, decision:'approve'|'reject', reason }. */
  exportsObj.adminModerateSupermarketOffer = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const productId = String((data && data.productId) || '');
    const decision = String((data && data.decision) || '');
    const reason = String((data && data.reason) || '').trim().slice(0, LIMITS.reason);
    if (!PRODUCT_ID_RE.test(productId) || !['approve', 'reject'].includes(decision)) throw fail('invalid-argument', 'INVALID_REQUEST');
    if (decision === 'reject' && reason.length < 3) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'reason' });
    const ref = db.collection(PRODUCTS).doc(productId);
    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists || !(snap.data() || {}).smPartnerKey) throw fail('not-found', 'PRODUCT_NOT_FOUND', { productId });
      const x = snap.data();
      const moderation = decision === 'approve' ? 'approved' : 'rejected';
      // Тўхтатилган ҳамкор (эга 2026-12-03): тасдиқ ҳам сотувга чиқармайди — фаоллаштирилганда тикланади.
      const smStatus = x.smPartnerSuspended === true || x.smPartnerLeft === true || x.smDeleted === true
        ? 'hidden' : effectiveSmStatus(moderation, x.smPartnerStatus || 'active');
      const patch = { smModeration: moderation, smModerationReason: decision === 'reject' ? reason : '', smStatus, smModeratedAt: ts(), smModeratedBy: actor, updatedAt: ts() };
      // «Нарх назорати» (эга 2026-12-14): «Таклифни яшириш» таклифни шу навбатга (pending) қайтаради — админ тасдиқласа
      // ёки рад этса, нарх ушлови тугайди (sm_price_admin.js adminReviewSmPriceFlag).
      Object.assign(patch, { smPriceHold: FV.delete(), smPriceHoldAt: FV.delete() });
      // Биринчи марта сотувга чиқди — битта «Намуна» кетади (эга 2026-12-03).
      if (smStatus === 'active' && x.smSampleRetireDone !== true) {
        Object.assign(patch, await retireSampleTx(t, { groupId: x.smGroupId }));
        writeRetiredSample(t, patch, { productId, actor });
      }
      t.update(ref, patch);
      t.set(db.collection(ADMIN_AUDIT).doc(), { kind: 'supermarket_offer_moderation', actor, target: `${PRODUCTS}/${productId}`, decision, reason, at: ts() });
      return { moderation, smStatus };
    });
    log({ action: 'adminModerateSupermarketOffer', result: 'ok', userId: actor, productId, ...out });
    return { ok: true, ...out };
  });

  /** Ҳамкор таклифлари автоматик тасдиқланадими (settings/app.supermarketPartnerAutoApprove; сукут — қўлда). */
  exportsObj.adminSetSupermarketPartnerAutoApprove = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const enabled = data && data.enabled === true;
    // Yagona yozuvchi: settings/app maydoni + admin_audit (kind moderation_mode_set); bir xil qiymat — noop.
    const res = await moderationModes.setModerationModeTx(db, admin, {
      mode: 'supermarketPartner', enabled, actor, source: 'adminSetSupermarketPartnerAutoApprove',
    });
    return { ok: true, enabled, changed: res.changed };
  });

  /**
   * Намуна белгиси (эга 2026-11-28): эски «AVA» таклифлари харидорга «Намуна» бўлиб кўринади, СОТИЛМАЙДИ.
   * { productIds[≤200], sample } — фақат супермаркет таклифи ва ҳамкорники ЭМАС. Аудит.
   */
  exportsObj.adminSetSupermarketSample = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const ids = Array.isArray(data && data.productIds) ? data.productIds.map(String) : [];
    const sample = data && data.sample === true;
    if (!ids.length || ids.length > 200 || !ids.every((x) => PRODUCT_ID_RE.test(x))) throw fail('invalid-argument', 'INVALID_REQUEST');
    const res = { updated: 0, skipped: [] };
    for (const id of [...new Set(ids)]) {
      const ref = db.collection(PRODUCTS).doc(id);
      const r = await db.runTransaction(async (t) => {
        const s = await t.get(ref);
        const x = s.exists ? (s.data() || {}) : null;
        if (!x || !x.smGroupId || x.smPartnerKey) return 'skip';
        if ((x.smSample === true) === sample) return 'same';
        t.update(ref, { smSample: sample, updatedAt: ts() });
        t.set(db.collection(ADMIN_AUDIT).doc(), { kind: 'supermarket_offer_sample', actor, target: `${PRODUCTS}/${id}`, sample, at: ts() });
        return 'ok';
      });
      if (r === 'ok') res.updated += 1; else if (r === 'skip') res.skipped.push(id);
    }
    log({ action: 'adminSetSupermarketSample', result: 'ok', userId: actor, sample, ...res, skipped: res.skipped.length });
    return { ok: true, ...res };
  });

  // ══════════════════════ «AVA ҳамкори» — рўйхатдан ўтиш, админ, ставкалар (эга 2026-12-03) ══════════════════════

  /** Ҳамкор таклифларига оммавий патч (400 тадан batch). fn(data) → patch|null. */
  async function fanOutPartnerOffers(sellerId, fn) {
    const snap = await db.collection(PRODUCTS).where('smPartnerKey', '==', partnerKeyOf(sellerId)).limit(1000).get();
    let n = 0;
    for (let i = 0; i < snap.docs.length; i += 400) {
      const b = db.batch();
      let k = 0;
      for (const d of snap.docs.slice(i, i + 400)) {
        const p = fn(d.data() || {});
        if (p) { b.update(d.ref, { ...p, updatedAt: ts() }); k += 1; }
      }
      if (k) await b.commit();
      n += k;
    }
    return n;
  }

  /** Ҳамкор кўриниши (ўзига ва админга): ички майдонлар ва телефон — фақат шулар. */
  function partnerView(id, x, allDirectionIds = null) {
    const g = smPartners.grantView(x);
    return {
      // Эга 2026-12-25: админ рухсати. «Ҳаммаси»да directions — ЖОРИЙ барча йўналишлар (allDirectionIds берилса).
      // Ким ва қачон бергани / изоҳ бу ерда ЙЎҚ (ҳамкорга кўринмасин) — фақат adminListSmPartners қўшади.
      grantedByAdmin: g.byAdmin, needsSetup: g.needsSetup, directionsAll: x.directionsAll === true, setupDone: x.setupDone === true,
      partnerId: id, legalStatus: x.legalStatus || '', companyName: x.companyName || '', ownerName: x.ownerName || '',
      regionId: x.regionId || '', districtId: x.districtId || '', address: x.address || '',
      lat: typeof x.lat === 'number' ? x.lat : null, lng: typeof x.lng === 'number' ? x.lng : null,
      directions: smPartners.directionsOf(x, allDirectionIds), status: x.status || 'active', statusReason: x.statusReason || '',
      state: smPartners.partnerAccessState(x), offerVersion: (x.acceptance && x.acceptance.offerVersion) || '',
      // Эга 2026-12-08: оферта бир марта — қабул қилинган версия ва янги версия хабари (тўсмайди).
      offerAcceptedVersion: (x.acceptance && x.acceptance.offerVersion) || '', newerOfferAvailable: smPartners.newerOfferAvailable(x),
      acceptedAtMs: (x.acceptance && x.acceptance.acceptedAtMs) || null, registeredAtMs: msOf(x.registeredAt), version: x.version || 0,
      stir: x.stir || '', businessId: x.businessId || '',
    };
  }

  /**
   * Рўйхатдан ўтиш саҳифаси учун: оферта матни (ягона манба), жорий ҳолат, олдиндан тўлдириш (Улгуржи профилидан, мақомсиз),
   * супермаркет шу туманда очиқми, ҳамкорга тегишли ставкалар.
   */
  /**
   * Олдиндан тўлдириш учун эганинг бизнес объекти (эга 2026-12-03 «барча узилишлар тузатилсин»): [businessId] берилса —
   * фақат ўзиники; бўлмаса — ўз объектларидан ишлаб чиқариш > савдо > қишлоқ хўжалиги.
   */
  const PREFILL_CATEGORIES = Object.freeze(['manufacturing', 'retail', 'agriculture']);
  async function businessPrefillOf(uid, businessId) {
    let doc = null;
    if (businessId && /^[A-Za-z0-9_-]{1,128}$/.test(businessId)) {
      const s = await db.collection('businesses').doc(businessId).get();
      if (s.exists && (s.data() || {}).ownerId === uid) doc = s;
    } else {
      const q = await db.collection('businesses').where('ownerId', '==', uid).limit(20).get();
      const rank = (d) => { const i = PREFILL_CATEGORIES.indexOf(String((d.data() || {}).category || '')); return i < 0 ? 99 : i; };
      doc = q.docs.filter((d) => (d.data() || {}).status !== 'blocked').sort((a, b) => rank(a) - rank(b))[0] || null;
    }
    if (!doc) return null;
    return { id: doc.id, prefill: smPartners.prefillFromBusiness(doc.data()) };
  }

  // Эга 2026-12-22: доим уйғоқлик Европа нусхасига (`partnerGetSmRegistrationEu`, home_callables_eu.js) кўчди —
  // Америка нусхаси эски APK'лар учун қолади, энди уйғоқ эмас.
  exportsObj.partnerGetSmRegistration = functions.https.onCall(async (data, context) => {
    const uid = callerUidOrThrow(context);
    const askedBusiness = typeof (data && data.businessId) === 'string' ? data.businessId.trim() : '';
    // Эга 2026-12-22 (тезлик; лог: 0.3–1.6 с, бўшдан кейин 4.7–5.9 с): дарвоза учун `users` (12/9 хонали битта getAll) ва
    // config/module_defaults — ҳамкор/Улгуржи/ставкалар билан ПАРАЛЛЕЛ (аввал дарвоза ичида кетма-кет эди).
    // users ўқиш хатоси → geo йўқ → дарвоза аввалгидек `users`ни ўзи ўқийди (FAIL-OPEN ўзгармайди).
    const [p, w, rates, gateGeo] = await Promise.all([
      partnerDocOf(uid), wholesaleDocOf(uid), loadCommissionRates(),
      userDocRef(uid).then(gateGeoOfUser, () => null),
      moduleGate.prefetchDefaults(db, now()),
    ]);
    const view = p ? partnerView(p.id, p.data) : null;
    // Эга 2026-12-03 «жиддий хато»: янги фойдаланувчида туман йўқ эди → ҳамма учун «очилмаган» чиқарди. Энди: формада танланган
    // туман (districtId) ёки профиль тумани; туман номаълум — null (клиент ёзув кўрсатмайди).
    const asked = typeof (data && data.districtId) === 'string' && DISTRICT_RE.test(data.districtId) ? data.districtId : '';
    const districtId = asked || (view && view.districtId) || (w && String(w.data.districtId || '')) || '';
    // Бизнес профили ва туман текшируви бир-бирига боғлиқ эмас — параллел (эга 2026-12-04 «секин очилади»).
    const [biz, supermarketOpen, allDirectionIds] = await Promise.all([
      p ? null : businessPrefillOf(uid, askedBusiness),
      districtId
        ? supermarketGate(db, { uid, districtId, requireDistrict: true, nowMs: now(), role: 'user', geo: gateGeo }).then((g) => g.allowed === true)
        : null,
      // Эга 2026-12-25: «Ҳаммаси» берилган ҳамкор — жорий барча йўналишлар (қўшимча ўқиш фақат шу ҳолда).
      p && p.data.directionsAll === true ? loadDepartmentIds() : null,
    ]);
    if (view && allDirectionIds) view.directions = allDirectionIds;
    return {
      ok: true,
      offerVersion: smPartners.PARTNER_OFFER_VERSION,
      text: smPartners.PARTNER_OFFER_TEXT,
      legalStatuses: smPartners.LEGAL_STATUSES,
      state: smPartners.partnerAccessState(p && p.data),
      offerAcceptedVersion: view ? view.offerAcceptedVersion : '',
      newerOfferAvailable: smPartners.newerOfferAvailable(p && p.data),
      // Эга 2026-12-25: админ рухсати — needsSetup бўлса илова тўлиқ шакл ўрнига қисқа созлашни очади (state ўзгармайди).
      grant: smPartners.grantView(p && p.data),
      partner: view,
      // Бизнес объекти (завод/дўкон) маълумоти устун; бўш майдонлар — Улгуржи профилидан.
      prefill: view ? null : (() => {
        const ws = smPartners.prefillFromWholesale(w && w.data);
        if (!biz) return ws;
        const out = { ...ws };
        for (const [k, v] of Object.entries(biz.prefill)) if (v !== '' && v != null) out[k] = v;
        return { ...out, businessId: biz.id };
      })(),
      supermarketOpen,
      rates: p ? smPartners.partnerRatesView(rates, p.id) : null,
    };
  });

  /**
   * Профил сақлангач (рўйхатдан ўтиш ёки қисқа созлаш; эга 2026-12-25 — умумий): таклифлар вилояти янгиланади, ҳамкорликни
   * тугатиб қайтганнинг яширилган маҳсулотлари тикланади. Идемпотент — ўзгариш йўқ таклифга ёзилмайди.
   */
  async function syncPartnerOffersAfterProfile(sellerId, districtId, regionId) {
    const offerRegion = smPartners.serviceRegionOf(districtId, regionId, await loadServiceRegions());
    return fanOutPartnerOffers(sellerId, (x) => {
      const p = {};
      if (x.smRegionId !== offerRegion) p.smRegionId = offerRegion;
      if (x.smPartnerLeft === true) {
        p.smPartnerLeft = false;
        if (x.smDeleted !== true && x.smPartnerSuspended !== true) p.smStatus = effectiveSmStatus(x.smModeration || 'pending', x.smPartnerStatus || 'active');
      }
      return Object.keys(p).length ? p : null;
    });
  }

  /**
   * «Ҳамкор бўлиш»: { registration, offerVersion, accept:true } → ДАРҲОЛ фаол (эга 2026-12-03). Қайта юбориш — маълумот
   * янгиланади (версия +1, тарих). Тўхтатилган ҳамкор ўзини қайта фаоллаштиролмайди. Вилоят — туман ҳужжатидан.
   */
  exportsObj.partnerRegisterSupermarket = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = callerUidOrThrow(context);
    // Оферта бир марта (эга 2026-12-08): янги сотувчи — жорий версияни қабул қилади (аввалгидек); аввал исталган версияни
    // қабул қилган сотувчи маълумотини янгилаганда қайта қабул ШАРТ ЭМАС (қабул қилинган версия сақланади).
    const acceptsCurrent = !!data && data.accept === true && data.offerVersion === smPartners.PARTNER_OFFER_VERSION;
    if (!acceptsCurrent) {
      const known = data ? await partnerDocOf(uid) : null;
      if (!smPartners.offerAccepted(known && known.data)) {
        throw fail('failed-precondition', 'OFFER_VERSION_CHANGED', { offerVersion: smPartners.PARTNER_OFFER_VERSION });
      }
    }
    // Ega 2026-12-06: darvoza yoqilsa hamkor ro'yxati — faqat Telegram orqali tasdiqlangan raqam bilan
    // (`PHONE_NOT_VERIFIED`, phone_verification.js). Darvoza o'chiq — o'zgarishsiz.
    if (deps.phoneGate) await deps.phoneGate.assertVerifiedFor(uid, 'partnerRegisterSupermarket');
    const reg = trimDeep(data.registration);
    const taxSnap = await db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]).get();
    const v = smPartners.validateRegistration(reg, { departmentIds: departmentIdsOf(taxSnap.exists ? taxSnap.data() : null) });
    if (!v.ok) throw fail('invalid-argument', 'REGISTRATION_INVALID', { errors: v.errors });
    const value = v.value;
    const distSnap = await db.collection('geo_districts').doc(value.districtId).get();
    const regionId = distSnap.exists ? String((distSnap.data() || {}).regionId || '') : '';
    if (!regionId || regionId !== value.regionId) throw fail('invalid-argument', 'REGISTRATION_INVALID', { errors: ['DISTRICT_REGION_MISMATCH districtId'] });
    // Бизнес объекти боғланиши (эга 2026-12-03): фақат ўзиники; бегонаси — рад.
    if (value.businessId) {
      const b = await db.collection('businesses').doc(value.businessId).get();
      if (!b.exists || (b.data() || {}).ownerId !== uid) throw fail('invalid-argument', 'REGISTRATION_INVALID', { errors: ['BUSINESS_NOT_OWNER businessId'] });
    }
    const [p, w] = await Promise.all([partnerDocOf(uid), wholesaleDocOf(uid)]);
    const sellerId = p ? p.id : (w ? w.id : uid); // таклиф калити мавжуд id'дан (эски таклифлар йўқолмасин)
    const ref = db.collection(PARTNERS).doc(sellerId);
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const cur = await t.get(ref);
        const prev = cur.exists ? (cur.data() || {}) : null;
        if (prev && prev.status === 'suspended') throw fail('permission-denied', 'PARTNER_SUSPENDED');
        const version = (prev && Number.isInteger(prev.version) ? prev.version : 0) + 1;
        const keepAcceptance = !acceptsCurrent && smPartners.offerAccepted(prev);
        if (!acceptsCurrent && !keepAcceptance) throw fail('failed-precondition', 'OFFER_VERSION_CHANGED', { offerVersion: smPartners.PARTNER_OFFER_VERSION });
        // Эга 2026-12-25: админ рухсат берган ҳамкор (эски APK) тўлиқ шакл юборса — рухсат, «Ҳаммаси» ва АДМИН танлаган
        // йўналишлар сақланади (шаклдаги йўналишлар эътиборсиз); шаклда манзил ва оферта бор → созлаш тугаган.
        const granted = smPartners.grantView(prev).byAdmin;
        const doc = {
          ...value,
          ...(granted ? {
            grant: prev.grant, directionsAll: prev.directionsAll === true,
            directions: Array.isArray(prev.directions) ? prev.directions : [], setupDone: true,
          } : {}),
          sellerId,
          partnerKey: partnerKeyOf(sellerId),
          phone: uid,
          status: 'active',
          statusReason: '',
          acceptance: keepAcceptance ? prev.acceptance
            : { method: 'in_app_offer', offerVersion: smPartners.PARTNER_OFFER_VERSION, acceptedBy: uid, acceptedAtMs: now() },
          version,
          updatedAt: ts(),
          updatedBy: uid,
          registeredAt: prev && prev.registeredAt ? prev.registeredAt : ts(),
        };
        t.set(ref, doc);
        t.create(ref.collection('history').doc(`v${version}`), { ...doc, at: ts() });
        t.set(db.collection(ADMIN_AUDIT).doc(), {
          kind: prev ? 'sm_partner_updated' : 'sm_partner_registered', actor: uid, target: `${PARTNERS}/${sellerId}`, version,
          legalStatus: value.legalStatus, regionId, directions: doc.directions, offerVersion: doc.acceptance.offerVersion, at: ts(),
        });
        return { version, prevRegion: prev ? String(prev.regionId || '') : '', acceptance: doc.acceptance };
      });
    } catch (e) {
      rethrow(e, 'partnerRegisterSupermarket', { userId: uid });
    }
    // Вилоят ўзгарса — таклифлар ҳам (эски таклифларда вилоят йўқ бўлса ҳам ёзилади). Хизмат вилояти (эга 2026-12-03).
    // Ҳамкорликни тугатиб қайтган (эга 2026-12-03): яширилган маҳсулотлари тикланади (ўчирилгани/тўхтатилгани — йўқ).
    const offersUpdated = await syncPartnerOffersAfterProfile(sellerId, value.districtId, regionId);
    log({ action: 'partnerRegisterSupermarket', result: 'ok', userId: uid, version: out.version, regionId, offersUpdated, duration: Date.now() - started });
    return {
      ok: true, partnerId: sellerId, state: 'active', version: out.version, offersUpdated,
      offerAcceptedVersion: out.acceptance.offerVersion, newerOfferAvailable: smPartners.newerOfferAvailable({ acceptance: out.acceptance }),
    };
  });

  /** Админ: ҳамкорлар рўйхати + сонлар (жами / фаол / тўхтатилган / янги оферта кутилмоқда). */
  exportsObj.adminListSmPartners = functions.https.onCall(async (data, context) => {
    await requireAdmin(context);
    const [snap, taxSnap] = await Promise.all([db.collection(PARTNERS).limit(1000).get(), db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]).get()]);
    // Админга ички id эмас, номлар (эга 2026-12-03): йўналиш — таксономиядан, туман/вилоят — гео ҳужжатлардан (бир марта ҳар id).
    const deps = Array.isArray((taxSnap.data() || {}).departments) ? taxSnap.data().departments : [];
    const depName = (id) => { const d = deps.find((x) => x.id === id); return (d && d.names && d.names.uz_Cyrl) || id; };
    const geoName = async (col, ids) => {
      const uniq = [...new Set(ids.filter((x) => DISTRICT_RE.test(x)))];
      const snaps = await Promise.all(uniq.map((id) => db.collection(col).doc(id).get()));
      return Object.fromEntries(snaps.map((s, i) => [uniq[i], s.exists ? String((s.data() || {}).nameUz || (s.data() || {}).name || uniq[i]) : uniq[i]]));
    };
    const raw = snap.docs.map((d) => d.data() || {});
    const [dNames, rNames] = await Promise.all([geoName('geo_districts', raw.map((x) => String(x.districtId || ''))), geoName('geo_regions', raw.map((x) => String(x.regionId || '')))]);
    const partners = snap.docs.map((d, i) => {
      const v = partnerView(d.id, raw[i], deps.map((x) => String(x.id)));
      // Эга 2026-12-25: админ рухсати — ким, қачон, изоҳ (фақат админ рўйхатида).
      const g = raw[i].grant || {};
      const grant = v.grantedByAdmin ? { by: String(g.by || ''), atMs: typeof g.atMs === 'number' ? g.atMs : null, note: String(g.note || '') } : null;
      return { ...v, grant, districtName: dNames[v.districtId] || v.districtId, regionName: rNames[v.regionId] || v.regionId, directionNames: v.directions.map(depName) };
    }).sort((a, b) => (b.registeredAtMs || 0) - (a.registeredAtMs || 0));
    const counts = { total: partners.length, active: 0, suspended: 0, offer_update: 0, left: 0 };
    for (const x of partners) if (has(counts, x.state)) counts[x.state] += 1;
    // Авто/мануал (эга 2026-12-03) — шу табда кўрсатилади.
    const flowSnap = await db.collection(smPartners.FLOW_DOC[0]).doc(smPartners.FLOW_DOC[1]).get();
    return { ok: true, partners, counts, flow: smPartners.partnerFlowOf(flowSnap.exists ? flowSnap.data() : null) };
  });

  /**
   * Админ: { partnerId, status:'active'|'suspended', reason } — тўхтатиш таклифларни яширади, фаоллаштириш тиклайди.
   * Тарих + admin_audit (41-банд). Бир хил ҳолат — noop.
   */
  exportsObj.adminSetSmPartnerStatus = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const partnerId = String((data && data.partnerId) || '').trim();
    const status = String((data && data.status) || '');
    const reason = String((data && data.reason) || '').trim().slice(0, LIMITS.reason);
    if (!/^\d{9,12}$/.test(partnerId) || !smPartners.PARTNER_STATUSES.includes(status)) throw fail('invalid-argument', 'INVALID_REQUEST');
    if (status === 'suspended' && reason.length < 3) throw fail('invalid-argument', 'REASON_REQUIRED');
    const ref = db.collection(PARTNERS).doc(partnerId);
    const out = await db.runTransaction(async (t) => {
      const cur = await t.get(ref);
      if (!cur.exists) throw fail('not-found', 'PARTNER_NOT_FOUND');
      const prev = cur.data() || {};
      if ((prev.status || 'active') === status) return { changed: false };
      const version = (Number.isInteger(prev.version) ? prev.version : 0) + 1;
      const patch = { status, statusReason: status === 'suspended' ? reason : '', version, updatedAt: ts(), updatedBy: actor };
      t.update(ref, patch);
      t.create(ref.collection('history').doc(`v${version}`), { ...prev, ...patch, at: ts() });
      t.set(db.collection(ADMIN_AUDIT).doc(), { kind: 'sm_partner_status_set', actor, target: `${PARTNERS}/${partnerId}`, status, prevStatus: prev.status || 'active', reason, version, at: ts() });
      return { changed: true };
    });
    // Ҳар чақирувда (қайта уриниш ҳам) — идемпотент: аввал ярим қолган яшириш шу билан тугайди (эга 2026-12-03 аудит).
    // Буюртмада ҳамкор ҳолати транзакция ичида ҳам текширилади (placeSupermarketOrder) — бу фақат каталогдан яшириш.
    const offersUpdated = await fanOutPartnerOffers(partnerId, (x) => {
      if (status === 'suspended') return x.smPartnerSuspended === true && x.smStatus === 'hidden' ? null : { smPartnerSuspended: true, smStatus: 'hidden' };
      if (x.smPartnerSuspended !== true || x.smDeleted === true) return null;
      return { smPartnerSuspended: false, smStatus: effectiveSmStatus(x.smModeration || 'pending', x.smPartnerStatus || 'active') };
    });
    log({ action: 'adminSetSmPartnerStatus', result: 'ok', userId: actor, partnerId, status, changed: out.changed, offersUpdated });
    return { ok: true, ...out, offersUpdated };
  });

  // ══════════════ Админ ҳамкорга сотиш ҳуқуқини беради (эга 2026-12-25) ══════════════
  // Оқим: админ телефон бўйича фойдаланувчини топади → йўналишлар («Ҳаммаси» ёки танланганлари) → рухсат. Ҳамкор шакл
  // тўлдирмайди — қисқа созлаш (ном, туман, манзил, харита нуқтаси + оферта) → сотади. СТИР / мақом / эга исми сўралмайди.
  // Ўзи рўйхатдан ўтиш йўли (partnerRegisterSupermarket) ЎЗГАРМАЙДИ. Ҳар амал — тарих (history/v{n}) + admin_audit.

  /** Админ киритган телефон → канон uid (12 хона; 9 хона → 998 қўшилади). Нотўғри — INVALID_REQUEST. */
  function grantPhoneUid(v) {
    const uid = canonicalUid(typeof v === 'string' || typeof v === 'number' ? String(v) : '');
    if (!/^\d{12}$/.test(uid)) throw fail('invalid-argument', 'INVALID_REQUEST');
    return uid;
  }
  /** Таксономиядаги жорий йўналишлар id'лари. */
  async function loadDepartmentIds() {
    const s = await db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]).get();
    return departmentIdsOf(s.exists ? s.data() : null);
  }
  /** { directionsAll, directions[] } → { directionsAll, directions } (таксономиядан); хато — DIRECTIONS_REQUIRED / DIRECTION_UNKNOWN. */
  async function directionChoiceOrThrow(data) {
    const c = smPartners.validateDirectionChoice(data, { departmentIds: await loadDepartmentIds() });
    if (!c.ok) throw fail('invalid-argument', c.code, c.direction ? { direction: c.direction } : {});
    return { directionsAll: c.directionsAll, directions: c.directions };
  }
  /** Қисқа созлаш фақат админ рухсат берган ФАОЛ ҳамкорга (ҳолат ҳам транзакция ичида қайта текширилади). */
  function assertGrantSetupAllowed(x) {
    if (!x) throw fail('permission-denied', 'GRANT_REQUIRED');
    if (x.status === 'suspended') throw fail('permission-denied', 'PARTNER_SUSPENDED');
    if (x.status === 'left') throw fail('permission-denied', 'PARTNER_LEFT');
    if (x.status !== 'active' || !smPartners.grantView(x).byAdmin) throw fail('permission-denied', 'GRANT_REQUIRED');
  }

  /**
   * Админ: { phone } → фойдаланувчи (uid, исм, туман) ва мавжуд ҳамкор ҳолати. Ортиқча шахсий маълумот ЙЎҚ (манзил, ҳамён,
   * ҳужжат қайтарилмайди). Қидирув admin_audit'га ёзилади (топилмаса — рақам сақланмайди).
   */
  exportsObj.adminFindUserForSmGrant = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const uid = grantPhoneUid(data && data.phone);
    const [user, p] = await Promise.all([userDocRef(uid), partnerDocOf(uid)]);
    await db.collection(ADMIN_AUDIT).add({ kind: 'sm_partner_grant_lookup', actor, target: user ? `users/${uid}` : '', found: !!user, at: ts() });
    log({ action: 'adminFindUserForSmGrant', result: 'ok', userId: actor, found: !!user });
    if (!user) return { ok: true, found: false, user: null, partner: null };
    const districtId = String(user.data.districtId || '').trim();
    const [dSnap, allDirectionIds] = await Promise.all([
      DISTRICT_RE.test(districtId) ? db.collection('geo_districts').doc(districtId).get() : null,
      p && p.data.directionsAll === true ? loadDepartmentIds() : null,
    ]);
    const dd = dSnap && dSnap.exists ? (dSnap.data() || {}) : null;
    return {
      ok: true,
      found: true,
      user: {
        uid, name: String(user.data.name || user.data.fullName || '').trim().slice(0, 80),
        districtId, districtName: dd ? String(dd.nameUz || dd.name || districtId) : districtId,
      },
      partner: p ? {
        state: smPartners.partnerAccessState(p.data), grantedByAdmin: smPartners.grantView(p.data).byAdmin,
        directionsAll: p.data.directionsAll === true, directions: smPartners.directionsOf(p.data, allDirectionIds),
      } : null,
    };
  });

  /**
   * Админ: { phone, directionsAll, directions[], note } → сотиш ҳуқуқи. Ҳужжат йўқ / 'left' / 'deleted' → фаол, созлаш
   * кутилади (setupDone:false, оферта қабули ЙЎҚ — ҳамкор қисқа созлашда қабул қилади). Тўхтатилган → PARTNER_SUSPENDED
   * (админ аввал мавжуд «Фаоллаштириш»дан фойдаланади). Аллақачон фаол ҳамкор → маълумоти ўчмайди: йўналишлар ва grant.
   * Идемпотент: бир хил мазмун (йўналишлар + изоҳ) — ёзилмайди. Ҳужжат id: ҳамкор id → Улгуржи id → uid (мавжуд қоида).
   */
  exportsObj.adminGrantSmPartner = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const actor = await requireAdmin(context);
    const uid = grantPhoneUid(data && data.phone);
    const note = typeof (data && data.note) === 'string' ? data.note.trim().slice(0, LIMITS.reason) : '';
    const [choice, user, p, w] = await Promise.all([directionChoiceOrThrow(data), userDocRef(uid), partnerDocOf(uid), wholesaleDocOf(uid)]);
    if (!user) throw fail('not-found', 'USER_NOT_FOUND');
    const sellerId = p ? p.id : (w ? w.id : uid); // таклиф калити мавжуд id'дан (эски таклифлар йўқолмасин)
    const ref = db.collection(PARTNERS).doc(sellerId);
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const cur = await t.get(ref);
        const prev = cur.exists ? (cur.data() || {}) : null;
        if (prev && prev.status === 'suspended') throw fail('failed-precondition', 'PARTNER_SUSPENDED');
        const fresh = !prev || prev.status === 'left' || prev.status === 'deleted';
        if (!fresh && smPartners.grantView(prev).byAdmin && smPartners.sameDirectionChoice(prev, choice) && String(prev.grant.note || '') === note) {
          return { changed: false, created: false, version: prev.version || 0, doc: prev };
        }
        const version = (prev && Number.isInteger(prev.version) ? prev.version : 0) + 1;
        const grant = { byAdmin: true, by: actor, atMs: now(), note };
        let doc;
        if (fresh) {
          // Аввалги маълумот (чиқиб кетган ҳамкор) ўчмайди — қисқа созлашда янгиланади; оферта қабули қайтадан.
          doc = {
            ...(prev || {}), sellerId, partnerKey: partnerKeyOf(sellerId), phone: uid, status: 'active', statusReason: '',
            grant, ...choice, setupDone: false, version, updatedAt: ts(), updatedBy: actor,
            registeredAt: prev && prev.registeredAt ? prev.registeredAt : ts(),
          };
          delete doc.acceptance;
          t.set(ref, doc);
        } else {
          // Фаол ҳамкор: офертани қабул қилган ва маълумоти тўлиқ бўлса созлаш талаб қилинмайди.
          const patch = {
            grant, ...choice, setupDone: prev.setupDone === true || smPartners.partnerActive(prev), version, updatedAt: ts(), updatedBy: actor,
          };
          doc = { ...prev, ...patch };
          t.update(ref, patch);
        }
        t.create(ref.collection('history').doc(`v${version}`), { ...doc, at: ts() });
        t.set(db.collection(ADMIN_AUDIT).doc(), {
          kind: 'sm_partner_granted', actor, target: `${PARTNERS}/${sellerId}`, version, created: fresh,
          prevStatus: prev ? (prev.status || 'active') : '', directionsAll: choice.directionsAll, directions: choice.directions, note, at: ts(),
        });
        return { changed: true, created: fresh, version, doc };
      });
    } catch (e) {
      rethrow(e, 'adminGrantSmPartner', { userId: actor });
    }
    log({ action: 'adminGrantSmPartner', result: 'ok', userId: actor, partnerId: sellerId, changed: out.changed, created: out.created, version: out.version, directionsAll: choice.directionsAll, duration: Date.now() - started });
    return {
      ok: true, changed: out.changed, created: out.created, partnerId: sellerId, version: out.version,
      state: smPartners.partnerAccessState(out.doc), grantedByAdmin: true, ...choice,
      setupDone: out.doc.setupDone === true, needsSetup: smPartners.grantView(out.doc).needsSetup,
    };
  });

  /**
   * Админ: { partnerId, directionsAll, directions[] } — исталган ҳамкорнинг йўналишлари (ўзи рўйхатдан ўтган ҳам).
   * Бир хил танлов — noop. Тарих + admin_audit (аввалги ва янги танлов).
   */
  exportsObj.adminSetSmPartnerDirections = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const partnerId = String((data && data.partnerId) || '').trim();
    if (!/^\d{9,12}$/.test(partnerId)) throw fail('invalid-argument', 'INVALID_REQUEST');
    const choice = await directionChoiceOrThrow(data);
    const ref = db.collection(PARTNERS).doc(partnerId);
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const cur = await t.get(ref);
        if (!cur.exists) throw fail('not-found', 'PARTNER_NOT_FOUND');
        const prev = cur.data() || {};
        if (smPartners.sameDirectionChoice(prev, choice)) return { changed: false, version: prev.version || 0 };
        const version = (Number.isInteger(prev.version) ? prev.version : 0) + 1;
        const patch = { ...choice, version, updatedAt: ts(), updatedBy: actor };
        t.update(ref, patch);
        t.create(ref.collection('history').doc(`v${version}`), { ...prev, ...patch, at: ts() });
        t.set(db.collection(ADMIN_AUDIT).doc(), {
          kind: 'sm_partner_directions_set', actor, target: `${PARTNERS}/${partnerId}`, version,
          before: { directionsAll: prev.directionsAll === true, directions: Array.isArray(prev.directions) ? prev.directions : [] },
          after: choice, at: ts(),
        });
        return { changed: true, version };
      });
    } catch (e) {
      rethrow(e, 'adminSetSmPartnerDirections', { userId: actor, partnerId });
    }
    log({ action: 'adminSetSmPartnerDirections', result: 'ok', userId: actor, partnerId, changed: out.changed, version: out.version, directionsAll: choice.directionsAll });
    return { ok: true, partnerId, ...out, ...choice };
  });

  /**
   * Ҳамкор (фақат админ рухсат берган ва фаол): { companyName, regionId, districtId, address, lat, lng, accept, offerVersion }
   * — қисқа созлаш ва кейинги таҳрир. Майдон қоидалари рўйхатдан ўтишдагидек (sm_partners.validateGrantSetup); вилоят —
   * туман ҳужжатидан. Оферта: аввал қабул қилинмаган бўлса accept:true + жорий версия ШАРТ; қабул қилинган — сақланади.
   * Телефон дарвозаси — рўйхатдан ўтишдагидек. Бир хил маълумот — noop. Тарих + admin_audit `sm_partner_setup`.
   */
  exportsObj.partnerCompleteGrantSetup = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = callerUidOrThrow(context);
    const p = await partnerDocOf(uid);
    assertGrantSetupAllowed(p && p.data);
    const acceptsCurrent = !!data && data.accept === true && data.offerVersion === smPartners.PARTNER_OFFER_VERSION;
    if (!acceptsCurrent && !smPartners.offerAccepted(p.data)) {
      throw fail('failed-precondition', 'OFFER_VERSION_CHANGED', { offerVersion: smPartners.PARTNER_OFFER_VERSION });
    }
    if (deps.phoneGate) await deps.phoneGate.assertVerifiedFor(uid, 'partnerCompleteGrantSetup');
    const d = trimDeep(data) || {};
    const v = smPartners.validateGrantSetup(Object.fromEntries(smPartners.GRANT_SETUP_KEYS.map((k) => [k, d[k]])));
    if (!v.ok) throw fail('invalid-argument', 'REGISTRATION_INVALID', { errors: v.errors });
    const value = v.value;
    const distSnap = await db.collection('geo_districts').doc(value.districtId).get();
    const regionId = distSnap.exists ? String((distSnap.data() || {}).regionId || '') : '';
    if (!regionId || regionId !== value.regionId) throw fail('invalid-argument', 'REGISTRATION_INVALID', { errors: ['DISTRICT_REGION_MISMATCH districtId'] });
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const cur = await t.get(p.ref);
        const prev = cur.exists ? (cur.data() || {}) : null;
        assertGrantSetupAllowed(prev);
        const keepAcceptance = smPartners.offerAccepted(prev);
        if (!keepAcceptance && !acceptsCurrent) throw fail('failed-precondition', 'OFFER_VERSION_CHANGED', { offerVersion: smPartners.PARTNER_OFFER_VERSION });
        const acceptance = keepAcceptance ? prev.acceptance
          : { method: 'in_app_offer', offerVersion: smPartners.PARTNER_OFFER_VERSION, acceptedBy: uid, acceptedAtMs: now() };
        if (keepAcceptance && prev.setupDone === true && smPartners.GRANT_SETUP_KEYS.every((k) => prev[k] === value[k])) {
          return { changed: false, version: prev.version || 0, acceptance };
        }
        const version = (Number.isInteger(prev.version) ? prev.version : 0) + 1;
        const patch = { ...value, acceptance, setupDone: true, version, updatedAt: ts(), updatedBy: uid };
        t.update(p.ref, patch);
        t.create(p.ref.collection('history').doc(`v${version}`), { ...prev, ...patch, at: ts() });
        t.set(db.collection(ADMIN_AUDIT).doc(), {
          kind: 'sm_partner_setup', actor: uid, target: `${PARTNERS}/${p.id}`, version, first: prev.setupDone !== true,
          regionId, districtId: value.districtId, offerVersion: acceptance.offerVersion, at: ts(),
        });
        return { changed: true, version, acceptance };
      });
    } catch (e) {
      rethrow(e, 'partnerCompleteGrantSetup', { userId: uid });
    }
    // Ҳар чақирувда (қайта уриниш ҳам) — идемпотент: таклифлар вилояти; чиқиб кетиб қайтганнинг маҳсулотлари тикланади.
    const offersUpdated = await syncPartnerOffersAfterProfile(p.id, value.districtId, regionId);
    log({ action: 'partnerCompleteGrantSetup', result: 'ok', userId: uid, changed: out.changed, version: out.version, regionId, offersUpdated, duration: Date.now() - started });
    return {
      ok: true, changed: out.changed, partnerId: p.id, state: 'active', version: out.version, offersUpdated,
      offerAcceptedVersion: out.acceptance.offerVersion, newerOfferAvailable: smPartners.newerOfferAvailable({ acceptance: out.acceptance }),
      grant: { byAdmin: true, needsSetup: false },
    };
  });

  /** Админ: ставкалар + танлов учун рўйхатлар (йўналиш/категория/гуруҳ номлари, ҳамкорлар). */
  exportsObj.adminGetSmCommission = functions.https.onCall(async (data, context) => {
    await requireAdmin(context);
    const [rates, taxSnap, pSnap] = await Promise.all([
      loadCommissionRates(), db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]).get(), db.collection(PARTNERS).limit(1000).get(),
    ]);
    const tax = taxSnap.exists ? (taxSnap.data() || {}) : {};
    const cats = Array.isArray(tax.categories) ? tax.categories : [];
    return {
      ok: true,
      rates,
      maxBps: smPartners.RATE_MAX_BPS,
      departments: (Array.isArray(tax.departments) ? tax.departments : []).map((d) => ({ id: d.id, names: d.names || {}, categoryIds: d.categoryIds || [] })),
      categories: cats.map((c) => ({ id: c.id, names: c.names || {}, groups: (Array.isArray(c.groups) ? c.groups : []).map((g) => ({ id: g.id, names: g.names || {} })) })),
      partners: pSnap.docs.map((d) => ({ partnerId: d.id, companyName: String((d.data() || {}).companyName || '') })),
    };
  });

  /** Админ: { expectedVersion, rates } — версия қулфи, ўзгармас тарих (sm_commission_history/v{n}) + аудит (олдинги/янги). */
  exportsObj.adminSetSmCommissionRates = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const expectedVersion = data ? data.expectedVersion : undefined;
    if (!Number.isInteger(expectedVersion) || expectedVersion < 0) throw fail('invalid-argument', 'EXPECTED_VERSION_INVALID');
    const rates = data && data.rates;
    const [taxSnap, pSnap] = await Promise.all([db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]).get(), db.collection(PARTNERS).limit(1000).get()]);
    const tax = taxSnap.exists ? (taxSnap.data() || {}) : {};
    const cats = Array.isArray(tax.categories) ? tax.categories : [];
    const known = {
      departments: departmentIdsOf(tax),
      categories: cats.map((c) => String(c.id)),
      groups: cats.flatMap((c) => (Array.isArray(c.groups) ? c.groups : []).map((g) => String(g.id))),
      partners: pSnap.docs.map((d) => d.id),
    };
    const v = smPartners.validateCommissionRates(rates, known);
    if (!v.ok) throw fail('invalid-argument', 'RATES_INVALID', { errors: v.errors });
    const ref = db.collection(smPartners.COMMISSION_DOC[0]).doc(smPartners.COMMISSION_DOC[1]);
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const snap = await t.get(ref);
        const cur = smPartners.commissionRatesOf(snap.exists ? snap.data() : null);
        if (expectedVersion !== cur.version) throw fail('failed-precondition', 'SETTINGS_VERSION_CONFLICT', { currentVersion: cur.version });
        const version = cur.version + 1;
        const doc = { defaultBps: rates.defaultBps, departments: rates.departments, categories: rates.categories, groups: rates.groups, partners: rates.partners };
        t.set(ref, { ...doc, version, updatedAt: ts(), updatedBy: actor });
        t.create(db.collection(smPartners.COMMISSION_HISTORY).doc(`v${version}`), { ...doc, version, at: ts(), by: actor });
        const { version: _v, ...before } = cur;
        t.set(db.collection(ADMIN_AUDIT).doc(), { kind: 'sm_commission_set', actor, target: smPartners.COMMISSION_DOC.join('/'), version, before, after: doc, at: ts() });
        return { version };
      });
    } catch (e) {
      rethrow(e, 'adminSetSmCommissionRates', { userId: actor });
    }
    log({ action: 'adminSetSmCommissionRates', result: 'ok', userId: actor, ...out });
    return { ok: true, ...out };
  });

  // ── «AVA устамаси» (эга 2026-12-07): admin/superadmin (воситачилик ҳақи экрани каби); диспетчер/молия — йўқ ──

  const markupRefOf = () => db.collection(smMarkup.MARKUP_DOC[0]).doc(smMarkup.MARKUP_DOC[1]);
  const SM_MARKUP_LIST_MAX = 5000; // PROPOSED: экран рўйхати чегараси (truncated белгиси билан)
  const MARKUP_ROW_FIELDS = ['name', 'price', 'smBuyerPrice', 'unit', 'weighed', 'smGroupId', 'smCategoryId', 'smStatus', 'smSample', 'smDeleted', 'smPartnerKey',
    'smVariety', 'packLabel'];

  /**
   * Таклифлар харидор нархини қайта ҳисоблаш (идемпотент; фақат фарқ қилганини ёзади). scope: {all} | {productIds, groupIds,
   * categoryIds}. Ҳар ёзиш — ўқилган нусха устига (lastUpdateTime шарти): орада ҳамкор нархни ўзгартирса, upsertOfferTx
   * ўзи (янги созлама билан) ҳисоблаган — бу ёзиш ташланади (conflicts). Каталог белгиси smBuyerPrice'да ошади.
   */
  async function recomputeBuyerPrices(scope) {
    const cfgSnap = await markupRefOf().get();
    const cfg = smMarkup.markupOf(cfgSnap.exists ? cfgSnap.data() : null);
    const snaps = new Map();
    const add = (list) => { for (const s of list) if (s.exists) snaps.set(s.id, s); };
    if (scope.all) {
      add((await db.collection(PRODUCTS).where('smGroupId', '>', '').get()).docs);
    } else {
      const ids = [...new Set(scope.productIds || [])];
      for (let i = 0; i < ids.length; i += 100) add(await db.getAll(...ids.slice(i, i + 100).map((id) => db.collection(PRODUCTS).doc(id))));
      for (const [field, list] of [['smGroupId', scope.groupIds || []], ['smCategoryId', scope.categoryIds || []], ['smPartnerKey', scope.sellerKeys || []]]) {
        const u = [...new Set(list)];
        for (let i = 0; i < u.length; i += 30) add((await db.collection(PRODUCTS).where(field, 'in', u.slice(i, i + 30)).get()).docs);
      }
    }
    const jobs = [];
    for (const s of snaps.values()) {
      const d = s.data() || {};
      if (!d.smGroupId || !Number.isInteger(d.price) || d.price <= 0) continue;
      const final = smMarkup.buyerPriceFor(cfg, s.id, d).finalPrice;
      if (d.smBuyerPrice !== final) jobs.push({ ref: s.ref, final, updateTime: s.updateTime });
    }
    let updated = 0;
    let conflicts = 0;
    for (let i = 0; i < jobs.length; i += 100) {
      const res = await Promise.allSettled(jobs.slice(i, i + 100).map((j) => j.ref.update({ smBuyerPrice: j.final }, { lastUpdateTime: j.updateTime })));
      for (const r of res) { if (r.status === 'fulfilled') updated += 1; else conflicts += 1; }
    }
    return { scanned: snaps.size, updated, conflicts, version: cfg.version };
  }

  /** Админ: созлама + барча СМ маҳсулотлари (ҳамкор нархи, устама, якуний нарх) + таксономия номлари. */
  exportsObj.adminGetSmMarkup = functions.https.onCall(async (data, context) => {
    await requireAdmin(context);
    const [mSnap, taxSnap, pSnap] = await Promise.all([
      markupRefOf().get(), db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]).get(),
      db.collection(PRODUCTS).where('smGroupId', '>', '').select(...MARKUP_ROW_FIELDS).limit(SM_MARKUP_LIST_MAX + 1).get(),
    ]);
    const cfg = smMarkup.markupOf(mSnap.exists ? mSnap.data() : null);
    const tax = taxSnap.exists ? (taxSnap.data() || {}) : {};
    const cats = Array.isArray(tax.categories) ? tax.categories : [];
    const rows = [];
    for (const d of pSnap.docs.slice(0, SM_MARKUP_LIST_MAX)) {
      const x = d.data() || {};
      if (x.smSample === true || x.smDeleted === true || !Number.isInteger(x.price)) continue;
      const m = smMarkup.buyerPriceFor(cfg, d.id, x);
      rows.push({
        // Эга 2026-12-07: экранда ҳар қатор номли — ном бўш бўлса илова гуруҳ + нав/қадоқдан тузади (id эмас).
        productId: d.id, name: String(x.name || '').trim(), varietyNames: x.smVariety && typeof x.smVariety.names === 'object' ? x.smVariety.names : {},
        packLabel: String(x.packLabel || '').trim(), groupId: String(x.smGroupId || ''), categoryId: String(x.smCategoryId || ''),
        unit: UNITS.includes(x.unit) ? x.unit : 'piece', weighed: x.weighed === true, smStatus: String(x.smStatus || ''), partner: !!x.smPartnerKey,
        // Эга 2026-12-08: «Сотувчилар» таби билан боғлаш — ҳамкор калити (телефон эмас; adminListSmSellers.sellerKey).
        sellerKey: String(x.smPartnerKey || ''),
        partnerPrice: x.price, markupBps: m.bps, markupLevel: m.level, markupAmount: m.finalPrice - x.price, finalPrice: m.finalPrice,
        // Сақланган кўрсатиш нархи ҳисобланганидан фарқ қилса — «қайта ҳисоблаш» керак (фан-аут ярим қолган).
        stale: (Number.isInteger(x.smBuyerPrice) ? x.smBuyerPrice : x.price) !== m.finalPrice,
      });
    }
    return {
      ok: true, markup: cfg, maxBps: smMarkup.MARKUP_MAX_BPS, roundTo: smMarkup.ROUND_TO, truncated: pSnap.size > SM_MARKUP_LIST_MAX,
      categories: cats.map((c) => ({ id: c.id, names: c.names || {}, groups: (Array.isArray(c.groups) ? c.groups : []).map((g) => ({ id: g.id, names: g.names || {} })) })),
      products: rows,
    };
  });

  /**
   * Админ: { expectedVersion, changes:[{level:'products'|'groups'|'categories', id, bps|null}] } — версия қулфи; тарих
   * коллекцияси ЙЎҚ (эга 2026-12-07); ҳар ўзгарган ёзув — admin_audit'да битта қатор (эски → янги). Кейин — харидор нархлари.
   */
  exportsObj.adminSetSmMarkup = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const actor = await requireAdmin(context);
    const expectedVersion = data ? data.expectedVersion : undefined;
    if (!Number.isInteger(expectedVersion) || expectedVersion < 0) throw fail('invalid-argument', 'EXPECTED_VERSION_INVALID');
    let changes = data && data.changes;
    // Сотувчи устамаси (эга 2026-12-08): { level:'seller', sellerUid, pct|null, expectedVersion } — битта ўзгаришга
    // айлантирилади (калит — ҳамкор калити, сервер ҳисоблайди). Ҳамкор мавжуд бўлиши шарт.
    let sellerUid = null;
    const knownSellers = new Set();
    if (data && data.level === 'seller') {
      sellerUid = String(data.sellerUid || '').trim();
      const bps = smMarkup.pctToBps(data.pct);
      if (!/^\d{9,12}$/.test(sellerUid) || bps === undefined) throw fail('invalid-argument', 'MARKUP_INVALID', { errors: [!/^\d{9,12}$/.test(sellerUid) ? 'SELLER_INVALID' : 'MARKUP_INVALID seller'] });
      if (!(await db.collection(PARTNERS).doc(sellerUid).get()).exists) throw fail('not-found', 'PARTNER_NOT_FOUND');
      knownSellers.add(partnerKeyOf(sellerUid));
      changes = [{ level: 'sellers', id: partnerKeyOf(sellerUid), bps }];
    }
    const taxSnap = await db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]).get();
    const tax = taxSnap.exists ? (taxSnap.data() || {}) : {};
    const cats = Array.isArray(tax.categories) ? tax.categories : [];
    const productIds = Array.isArray(changes) ? changes.filter((c) => c && c.level === 'products' && typeof c.id === 'string' && PRODUCT_ID_RE.test(c.id)).map((c) => c.id) : [];
    const knownProducts = new Set();
    for (let i = 0; i < productIds.length; i += 100) {
      for (const s of await db.getAll(...productIds.slice(i, i + 100).map((id) => db.collection(PRODUCTS).doc(id)))) {
        if (s.exists && (s.data() || {}).smGroupId) knownProducts.add(s.id);
      }
    }
    const v = smMarkup.validateChanges(changes, {
      products: knownProducts,
      sellers: knownSellers,
      categories: cats.map((c) => String(c.id)),
      groups: cats.flatMap((c) => (Array.isArray(c.groups) ? c.groups : []).map((g) => String(g.id))),
    });
    if (!v.ok) throw fail('invalid-argument', 'MARKUP_INVALID', { errors: v.errors });
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const ref = markupRefOf();
        const snap = await t.get(ref);
        const cur = smMarkup.markupOf(snap.exists ? snap.data() : null);
        if (expectedVersion !== cur.version) throw fail('failed-precondition', 'SETTINGS_VERSION_CONFLICT', { currentVersion: cur.version });
        const { next, diffs, tooMany } = smMarkup.applyChanges(cur, changes);
        if (tooMany) throw fail('invalid-argument', 'MARKUP_INVALID', { errors: [`LEVEL_TOO_MANY ${tooMany}`] });
        // Ҳеч нарса ўзгармади (қайта юбориш) — версия ошмайди, аудит йўқ (идемпотент).
        if (!diffs.length) return { version: cur.version, changed: 0, diffs };
        const version = cur.version + 1;
        t.set(ref, { ...next, version, updatedAt: ts(), updatedBy: actor });
        for (const df of diffs) {
          t.set(db.collection(ADMIN_AUDIT).doc(), {
            kind: 'sm_markup_set', actor, target: smMarkup.MARKUP_DOC.join('/'), level: smMarkup.LEVEL_NAME[df.level], id: df.id,
            beforeBps: df.before, afterBps: df.after, version, at: ts(), ...(df.level === 'sellers' && sellerUid ? { sellerUid } : {}),
          });
        }
        return { version, changed: diffs.length, diffs };
      });
    } catch (e) {
      rethrow(e, 'adminSetSmMarkup', { userId: actor });
    }
    // Харидор нархлари (фақат таъсирланганлари). Хато бўлса — созлама сақланган; экрандаги «Қайта ҳисоблаш» тузатади.
    let recompute = null;
    if (out.changed) {
      const pick = (lvl) => out.diffs.filter((d) => d.level === lvl).map((d) => d.id);
      try {
        recompute = await recomputeBuyerPrices({ productIds: pick('products'), groupIds: pick('groups'), categoryIds: pick('categories'), sellerKeys: pick('sellers') });
      } catch (e) {
        log({ action: 'adminSetSmMarkup', result: 'partial', errorCode: 'BUYER_PRICE_RECOMPUTE_FAILED', userId: actor, version: out.version });
      }
    }
    log({ action: 'adminSetSmMarkup', result: 'ok', userId: actor, version: out.version, changed: out.changed, recompute, duration: Date.now() - started });
    return { ok: true, version: out.version, changed: out.changed, recompute, recomputeFailed: !!out.changed && !recompute };
  });

  /** Админ: барча СМ таклифлари харидор нархини жорий созламадан қайта ҳисоблаш (идемпотент). */
  exportsObj.adminRecomputeSmBuyerPrices = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const actor = await requireAdmin(context);
    let r;
    try {
      r = await recomputeBuyerPrices({ all: true });
    } catch (e) {
      rethrow(e, 'adminRecomputeSmBuyerPrices', { userId: actor });
    }
    log({ action: 'adminRecomputeSmBuyerPrices', result: 'ok', userId: actor, ...r, duration: Date.now() - started });
    return { ok: true, ...r };
  });

  // ── «Сотувчилар» таби (эга 2026-12-08): сотувчи устамаси учун рўйхат; телефон — фақат охирги 4 рақам ──
  // Нархи: саҳифа 50 ҳамкор (+ қидирувда ≤ 500 ҳужжат кўрилади) + ҳар ҳамкорга 3 та count() агрегация (маҳсулот, ўчирилган
  // маҳсулот, буюртма; ҳар бири ≥ 1 ўқиш, 1000 индекс ёзувига 1) — ҳужжатлар ўқилмайди, янги индекс керак эмас.
  const SM_SELLERS_PAGE = 50;
  const SM_SELLERS_SCAN_MAX = 500;
  const SELLER_UID_RE = /^\d{9,12}$/;
  const phoneLast4Of = (id, x) => String((x && x.phone) || id || '').replace(/\D/g, '').slice(-4);
  /** Маҳсулотлар (ўчирилганлари чиқарилган) ва буюртмалар сони — фақат агрегация (тенглик филтрлари бир майдонли индексларда). */
  async function smSellerCounts(id) {
    const key = partnerKeyOf(id);
    const [all, deleted, orders] = await Promise.all([
      db.collection(PRODUCTS).where('smPartnerKey', '==', key).count().get(),
      db.collection(PRODUCTS).where('smPartnerKey', '==', key).where('smDeleted', '==', true).count().get(),
      db.collection(ORDERS).where('smPartnerKeys', 'array-contains', key).count().get(),
    ]);
    return { productsCount: Math.max(0, all.data().count - deleted.data().count), ordersCount: orders.data().count };
  }
  function smSellerRow(id, x, cfg, counts) {
    const bps = cfg.sellers[partnerKeyOf(id)];
    return {
      uid: id, sellerKey: partnerKeyOf(id), name: String(x.companyName || x.ownerName || '').trim(), legalForm: String(x.legalStatus || ''), districtId: String(x.districtId || ''),
      phoneLast4: phoneLast4Of(id, x), productsCount: counts.productsCount, ordersCount: counts.ordersCount,
      status: String(x.status || 'active'), markupPct: Number.isInteger(bps) ? bps / 100 : null,
    };
  }

  /** Админ: { cursor?, query? } → { sellers:[…], nextCursor } — ҳамкор id тартибида, саҳифа 50. */
  exportsObj.adminListSmSellers = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const actor = await requireAdmin(context);
    const cursor = typeof (data && data.cursor) === 'string' && SELLER_UID_RE.test(data.cursor) ? data.cursor : null;
    const query = typeof (data && data.query) === 'string' ? data.query.trim().toLowerCase().slice(0, 60) : '';
    const matches = (id, x) => !query || [x.companyName, x.ownerName, x.districtId, phoneLast4Of(id, x)]
      .some((v) => String(v || '').toLowerCase().includes(query));
    const picked = [];
    let last = cursor;
    let scanned = 0;
    let more = true;
    while (picked.length < SM_SELLERS_PAGE && more && scanned < SM_SELLERS_SCAN_MAX) {
      let q = db.collection(PARTNERS).orderBy(admin.firestore.FieldPath.documentId()).limit(query ? 100 : SM_SELLERS_PAGE - picked.length);
      if (last) q = q.startAfter(last);
      const snap = await q.get();
      more = snap.size === (query ? 100 : SM_SELLERS_PAGE - picked.length);
      for (const d of snap.docs) {
        scanned += 1;
        last = d.id;
        if (matches(d.id, d.data() || {})) picked.push(d);
        if (picked.length >= SM_SELLERS_PAGE) { more = true; break; }
      }
    }
    const mSnap = await markupRefOf().get();
    const cfg = smMarkup.markupOf(mSnap.exists ? mSnap.data() : null);
    const counts = await Promise.all(picked.map((d) => smSellerCounts(d.id)));
    const sellers = picked.map((d, i) => smSellerRow(d.id, d.data() || {}, cfg, counts[i]));
    log({ action: 'adminListSmSellers', result: 'ok', userId: actor, count: sellers.length, scanned, duration: Date.now() - started });
    return { ok: true, sellers, nextCursor: more && last ? last : null, markupVersion: cfg.version };
  });

  /** Админ: { uid } → битта сотувчи + тўлиқ телефон ва СТИР (40-банд: фақат шу ерда; ҳар кўриш — admin_audit). */
  exportsObj.adminGetSmSeller = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const uid = String((data && data.uid) || '').trim();
    if (!SELLER_UID_RE.test(uid)) throw fail('invalid-argument', 'INVALID_REQUEST');
    const [pSnap, mSnap] = await Promise.all([db.collection(PARTNERS).doc(uid).get(), markupRefOf().get()]);
    if (!pSnap.exists) throw fail('not-found', 'PARTNER_NOT_FOUND');
    const x = pSnap.data() || {};
    const cfg = smMarkup.markupOf(mSnap.exists ? mSnap.data() : null);
    const row = smSellerRow(uid, x, cfg, await smSellerCounts(uid));
    await db.collection(ADMIN_AUDIT).add({ kind: 'sm_seller_pii_viewed', actor, target: `${PARTNERS}/${uid}`, at: ts() });
    log({ action: 'adminGetSmSeller', result: 'ok', userId: actor });
    return {
      ok: true, ...row, phone: String(x.phone || uid), stir: String(x.stir || ''), ownerName: String(x.ownerName || ''),
      regionId: String(x.regionId || ''), address: String(x.address || ''), statusReason: String(x.statusReason || ''),
      newerOfferAvailable: smPartners.newerOfferAvailable(x), offerAcceptedVersion: (x.acceptance && x.acceptance.offerVersion) || '',
      markupVersion: cfg.version,
    };
  });

  // ── Хизмат ҳудудлари (эга 2026-12-03): ҳудуд — бутун вилоят; қўшни вилоят тумани яқинроқ вилоят марказига бириктирилади ──

  /** Админ: бириктиришлар + танлов учун вилоят/туман рўйхати (номлар билан). */
  exportsObj.adminGetSmServiceRegions = functions.https.onCall(async (data, context) => {
    await requireAdmin(context);
    const [sr, rSnap, dSnap] = await Promise.all([loadServiceRegions(), db.collection('geo_regions').get(), db.collection('geo_districts').get()]);
    const nameOf = (x, id) => String(x.nameUz || x.name || id);
    return {
      ok: true,
      overrides: sr.overrides,
      version: sr.version,
      regions: rSnap.docs.map((d) => ({ id: d.id, name: nameOf(d.data() || {}, d.id) })),
      districts: dSnap.docs.map((d) => ({ id: d.id, name: nameOf(d.data() || {}, d.id), regionId: String((d.data() || {}).regionId || '') })),
    };
  });

  /**
   * Админ: { expectedVersion, overrides: {districtId: regionId} } — версия қулфи, аудит (олдинги/янги). Ўзгарган туманлардаги
   * ҳамкорлар таклифлари вилояти қайта ёзилади (каталог фильтри ва буюртма текшируви — smRegionId бўйича).
   */
  exportsObj.adminSetSmServiceRegions = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const expectedVersion = data ? data.expectedVersion : undefined;
    if (!Number.isInteger(expectedVersion) || expectedVersion < 0) throw fail('invalid-argument', 'EXPECTED_VERSION_INVALID');
    const overrides = data && data.overrides;
    const [rSnap, dSnap] = await Promise.all([db.collection('geo_regions').get(), db.collection('geo_districts').get()]);
    const districts = Object.fromEntries(dSnap.docs.map((d) => [d.id, String((d.data() || {}).regionId || '')]));
    const v = smPartners.validateServiceRegions(overrides, { districts, regions: rSnap.docs.map((d) => d.id) });
    if (!v.ok) throw fail('invalid-argument', 'SERVICE_REGIONS_INVALID', { errors: v.errors });
    const ref = db.collection(smPartners.SERVICE_REGIONS_DOC[0]).doc(smPartners.SERVICE_REGIONS_DOC[1]);
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const snap = await t.get(ref);
        const cur = smPartners.serviceRegionsOf(snap.exists ? snap.data() : null);
        if (expectedVersion !== cur.version) throw fail('failed-precondition', 'SETTINGS_VERSION_CONFLICT', { currentVersion: cur.version });
        const version = cur.version + 1;
        t.set(ref, { overrides: { ...overrides }, version, updatedAt: ts(), updatedBy: actor });
        t.set(db.collection(ADMIN_AUDIT).doc(), { kind: 'sm_service_regions_set', actor, target: smPartners.SERVICE_REGIONS_DOC.join('/'), version, before: cur.overrides, after: overrides, at: ts() });
        const changed = [...new Set([...Object.keys(cur.overrides), ...Object.keys(overrides)])].filter((k) => cur.overrides[k] !== overrides[k]);
        return { version, changed };
      });
    } catch (e) {
      rethrow(e, 'adminSetSmServiceRegions', { userId: actor });
    }
    // Ўзгарган туманлардаги ҳамкорлар (best-effort, идемпотент — қайта сақлаш ҳам тугатади).
    const sr = { overrides: { ...overrides } };
    let offersUpdated = 0;
    for (const districtId of out.changed) {
      const ps = await db.collection(PARTNERS).where('districtId', '==', districtId).limit(500).get();
      for (const p of ps.docs) {
        const region = smPartners.serviceRegionOf(districtId, String((p.data() || {}).regionId || ''), sr);
        if (!region) continue;
        offersUpdated += await fanOutPartnerOffers(p.id, (x) => (x.smRegionId === region ? null : { smRegionId: region }));
      }
    }
    log({ action: 'adminSetSmServiceRegions', result: 'ok', userId: actor, version: out.version, changed: out.changed.length, offersUpdated });
    return { ok: true, version: out.version, changed: out.changed.length, offersUpdated };
  });

  // ── Ҳамкор буюртмалари (эга 2026-12-03, 2-босқич, вариант «а»): ҳамкор ўз бўлагини «Тайёр» қилади → ҳаммаси тайёр бўлса АВТО «Тайёр» ──

  // Мануал режим (эга 2026-12-03): ҳамма ҳамкор тайёр — диспетчер чиқаради. Матн 3 тилда, харидор маълумоти йўқ.
  const DISPATCH_READY_TEXT = Object.freeze({
    uz_Cyrl: { title: 'Ҳамкорлар тайёр — курьерга чиқаринг', body: 'AVA Супермаркет №{no}: барча сотувчилар маҳсулотни тайёрлади. Админ доскасида «Тайёр» қилинг.' },
    uz_Latn: { title: 'Hamkorlar tayyor — kuryerga çiqaring', body: "AVA Supermarket №{no}: barça sotuvçilar mahsulotni tayyorladi. Admin doskasida «Tayyor» qiling." },
    ru: { title: 'Партнёры готовы — отправьте курьеру', body: 'AVA Супермаркет №{no}: все продавцы подготовили товар. Отметьте «Готов» на доске заказов.' },
  });
  async function notifyDispatchersPartsReady(orderId) {
    try {
      const snap = await db.collection('users').where('role', 'in', [...OPERATOR_ROLES]).limit(50).get();
      for (const d of snap.docs) {
        const m = DISPATCH_READY_TEXT[normalizeLang((d.data() || {}).appLang)] || DISPATCH_READY_TEXT.uz_Cyrl;
        await notifyUserInApp({
          userId: d.id, title: m.title, body: m.body.replace('{no}', orderId.slice(-6).toUpperCase()),
          category: 'order', source: 'sm_parts_ready', dataType: 'sm_parts_ready', extraNews: { orderId }, extraData: { orderId },
        });
      }
      log({ action: 'notifyDispatchersPartsReady', result: 'ok', orderId, recipients: snap.size });
    } catch (e) {
      log({ action: 'notifyDispatchersPartsReady', result: 'notify_error', orderId, errorCode: 'NOTIFY_FAILED' });
    }
  }

  /** Админ: авто/мануал — { autoReady:boolean }. Версия + аудит (41-банд); бир хил қиймат — noop. */
  exportsObj.adminSetSmPartnerFlow = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    // { autoReady?:boolean, lowStockPct?:1..90 } — камида биттаси (эга 2026-12-03: қолдиқ огоҳлантириш фоизи ҳам шу ерда).
    const hasAuto = !!data && typeof data.autoReady === 'boolean';
    const hasPct = !!data && data.lowStockPct !== undefined;
    if (!hasAuto && !hasPct) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'autoReady' });
    if (hasPct && !(Number.isInteger(data.lowStockPct) && data.lowStockPct >= 1 && data.lowStockPct <= 90)) {
      throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'lowStockPct' });
    }
    const ref = db.collection(smPartners.FLOW_DOC[0]).doc(smPartners.FLOW_DOC[1]);
    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      const cur = smPartners.partnerFlowOf(snap.exists ? snap.data() : null);
      const next = { autoReady: hasAuto ? data.autoReady : cur.autoReady, lowStockPct: hasPct ? data.lowStockPct : cur.lowStockPct };
      if (snap.exists && cur.autoReady === next.autoReady && cur.lowStockPct === next.lowStockPct) return { changed: false, version: cur.version, ...next };
      const version = cur.version + 1;
      t.set(ref, { ...next, version, updatedAt: ts(), updatedBy: actor });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'sm_partner_flow_set', actor, target: smPartners.FLOW_DOC.join('/'),
        before: { autoReady: cur.autoReady, lowStockPct: cur.lowStockPct }, after: next, version, at: ts(),
      });
      return { changed: true, version, ...next };
    });
    log({ action: 'adminSetSmPartnerFlow', result: 'ok', userId: actor, ...out });
    return { ok: true, ...out };
  });

  /** Ҳамкорнинг буюртмалари (фақат ўз қаторлари; харидор маълумоти йўқ). Янгилари биринчи. */
  exportsObj.partnerListSupermarketOrders = warmHttps.onCall(async (data, context) => {
    const partner = await requirePartner(context, { forOrders: true });
    // Энг янгилари (эга 2026-12-03 аудит): аввал тартибсиз 200 та олинарди — кўп буюртмали ҳамкор янгиларини кўрмай қоларди.
    // Композит индекс: orders (smPartnerKeys CONTAINS, createdAt DESC) — firestore.indexes.json.
    const snap = await db.collection(ORDERS).where('smPartnerKeys', 'array-contains', partner.key).orderBy('createdAt', 'desc').limit(200).get();
    const orders = snap.docs
      .map((d) => smPartners.partnerOrderView(d.id, d.data() || {}, partner.key, msOf))
      .filter(Boolean)
      .sort((a, b) => (b.createdAtMs || 0) - (a.createdAtMs || 0))
      .slice(0, 100);
    const pending = orders.filter((o) => !o.ready && smPartners.PART_READY_ORDER_STATUSES.includes(o.status)).length;
    return { ok: true, orders, pending };
  });

  /**
   * Ҳамкор бўлагини «Тайёр» қилиш: { orderId }. Идемпотент (такрор — ўзгармайди). Биринчи бўлак → буюртма «accepted»
   * (харидорга «тайёрланмоқда»); ҳаммаси тайёр (ва тортиш кутилмаса) → «ready» — мавжуд onOrderUpdate курьерларга push юборади.
   * Ҳолат ўтиши — мавжуд buildOrderStatusPatch (админ доскаси билан бир хил майдонлар). Аудит — admin_audit (16-банд).
   */
  exportsObj.partnerMarkSupermarketPartReady = functions.https.onCall(async (data, context) => {
    const partner = await requirePartner(context, { forOrders: true });
    const orderId = String((data && data.orderId) || '').trim();
    if (!PRODUCT_ID_RE.test(orderId)) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'orderId' });
    const ref = db.collection(ORDERS).doc(orderId);
    // Тортиладиган маҳсулот (эга 2026-12-03 «булар ҳам автоматик чиқсин»): ҳамкор ҳақиқий вазнни киритади → мавжуд
    // ҳисоб (applyWeights + adjustOrder: қайтим, stock, аудит) — фақат ЎЗ қаторлари, ҳали тортилмаганлари (такрор — идемпотент).
    const rawW = data && data.weights;
    if (rawW != null && (!Array.isArray(rawW) || rawW.length > LIMITS.items)) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'weights' });
    const weights = (rawW || []).map((r) => ({
      productId: isPlainObject(r) && typeof r.productId === 'string' ? r.productId.trim() : '',
      actualQty: isPlainObject(r) ? r.actualQty : null,
    }));
    if (weights.some((r) => !r.productId)) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'weights' });
    let weighed = null;
    if (weights.length) {
      try {
        weighed = await adjustOrder({
          orderId, actor: partner.id, actorRole: 'partner', action: 'weigh', by: 'partnerMarkSupermarketPartReady',
          authorize: (od) => {
            const part = (Array.isArray(od.smParts) ? od.smParts : []).find((x) => x && x.partnerKey === partner.key);
            if (!part) throw fail('not-found', 'ORDER_NOT_FOUND');
            if (!weights.every((w) => (part.productIds || []).includes(w.productId))) throw fail('permission-denied', 'OFFER_NOT_OWNED');
            if (!smPartners.PART_READY_ORDER_STATUSES.includes(String(od.status || ''))) throw fail('failed-precondition', 'ORDER_STATE_LOCKED');
          },
          mutate: (lines, od) => {
            const todo = weights.filter((w) => { const l = lines.find((x) => x.productId === w.productId); return l && !l.removed && l.weighed && l.actualQty == null; });
            if (!todo.length) return { ok: true, changed: false, lines };
            return applyWeights(lines, todo, holdSpecOfOrder(od));
          },
          auditExtra: { partnerKey: partner.key, lines: weights },
        });
      } catch (e) {
        rethrow(e, 'partnerMarkSupermarketPartReady', { partnerKey: partner.key, orderId, step: 'weigh' });
      }
    }
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const [snap, flowSnap] = await Promise.all([t.get(ref), t.get(db.collection(smPartners.FLOW_DOC[0]).doc(smPartners.FLOW_DOC[1]))]);
        const flow = smPartners.partnerFlowOf(flowSnap.exists ? flowSnap.data() : null);
        const od = snap.exists ? (snap.data() || {}) : null;
        if (!od || String(od.subtype || '') !== 'supermarket' || !(Array.isArray(od.smPartnerKeys) && od.smPartnerKeys.includes(partner.key))) {
          throw fail('not-found', 'ORDER_NOT_FOUND');
        }
        const plan = smPartners.planPartReady(od, partner.key, now(), { autoReady: flow.autoReady });
        if (!plan.ok) throw fail('failed-precondition', plan.code);
        if (plan.already) return { already: true, status: String(od.status), readyCount: plan.readyCount };
        const patch = { smParts: plan.parts, smPartsReady: plan.readyCount, updatedAt: ts() };
        if (plan.nextStatus) Object.assign(patch, buildOrderStatusPatch(plan.nextStatus));
        if (plan.nextStatus === 'ready') Object.assign(patch, { smAutoReady: true, smAutoReadyAt: ts() });
        if (plan.allReady) patch.smAllPartsReady = true;
        t.update(ref, patch);
        t.set(db.collection(ADMIN_AUDIT).doc(), {
          kind: 'sm_partner_part_ready', actor: partner.id, target: `${ORDERS}/${orderId}`, partnerKey: partner.key,
          readyCount: plan.readyCount, partsTotal: plan.parts.length, statusFrom: String(od.status), statusTo: plan.nextStatus || String(od.status), at: ts(),
        });
        return {
          already: false, status: plan.nextStatus || String(od.status), readyCount: plan.readyCount, partsTotal: plan.parts.length,
          autoReady: plan.nextStatus === 'ready', allReady: plan.allReady === true, needsDispatcher: plan.needsDispatcher === true,
        };
      });
    } catch (e) {
      rethrow(e, 'partnerMarkSupermarketPartReady', { partnerKey: partner.key, orderId });
    }
    // Мануал режим / тортиш (эга 2026-12-03): ҳамма тайёр — диспетчерларга «курьерга чиқаринг» (best-effort, бир марта: шу ўтишда).
    if (out.needsDispatcher) await notifyDispatchersPartsReady(orderId);
    if (weighed) Object.assign(out, { weighRefund: weighed.refund || 0, total: weighed.total });
    if (weighed && weighed.changed) await notifyWeighResult(orderId);
    log({ action: 'partnerMarkSupermarketPartReady', result: 'ok', partnerKey: partner.key, orderId, ...out });
    return { ok: true, ...out };
  });

  /**
   * Ҳамкор етишмовчилиги (эга 2026-12-03 «белгиласин»): { orderId, productId, availableQty } — фақат ЎЗ қатори. Мавжуд
   * оқим (applyShortageReport + adjustOrder): мижозга хабар, 30 дақиқа ичида «камайтириш / олиб ташлаш» танлови;
   * жавоб келмаса — диспетчер олади (мавжуд). Ҳамкор алмаштириш таклиф қилмайди (бошқа сотувчи маҳсулоти — диспетчер).
   */
  exportsObj.partnerReportSupermarketShortage = functions.https.onCall(async (data, context) => {
    const partner = await requirePartner(context, { forOrders: true });
    const d = data || {};
    const orderId = typeof d.orderId === 'string' ? d.orderId.trim() : '';
    const productId = typeof d.productId === 'string' ? d.productId.trim() : '';
    if (!PRODUCT_ID_RE.test(orderId) || !PRODUCT_ID_RE.test(productId) || typeof d.availableQty !== 'number') throw fail('invalid-argument', 'INVALID_REQUEST');
    let out;
    try {
      out = await adjustOrder({
        orderId, actor: partner.id, actorRole: 'partner', action: 'shortage_report', by: 'partnerReportSupermarketShortage',
        authorize: (od) => {
          const part = (Array.isArray(od.smParts) ? od.smParts : []).find((x) => x && x.partnerKey === partner.key);
          if (!part || !(part.productIds || []).includes(productId)) throw fail('permission-denied', 'OFFER_NOT_OWNED');
          if (part.ready === true) throw fail('failed-precondition', 'ORDER_STATE_LOCKED'); // «Тайёр» деган — энди диспетчер
          if (!smPartners.PART_READY_ORDER_STATUSES.includes(String(od.status || ''))) throw fail('failed-precondition', 'ORDER_STATE_LOCKED');
        },
        mutate: (lines) => applyShortageReport(lines, { productId, availableQty: d.availableQty, subs: [], actor: partner.id, nowMs: now() }),
        auditExtra: { partnerKey: partner.key, productId, availableQty: d.availableQty },
      });
    } catch (e) {
      rethrow(e, 'partnerReportSupermarketShortage', { partnerKey: partner.key, orderId, productId });
    }
    if (out.changed && out.userId) {
      await notifyCustomer(out.userId, d.availableQty === 0 ? SHORTAGE_NONE_TEXT : SHORTAGE_TEXT, { name: (out.info && out.info.name) || '' }, {
        source: 'supermarket_shortage', dataType: 'supermarket_shortage', extraNews: { orderId, productId }, extraData: { orderId, productId },
      });
    }
    if (out.changed) await zeroOfferStockAfterShortage(productId, partner.key);
    log({ action: 'partnerReportSupermarketShortage', result: 'ok', partnerKey: partner.key, orderId, productId, changed: out.changed });
    return { ok: true, orderId, productId, changed: out.changed, answerWithinMin: SHORTAGE_ANSWER_MS / 60000 };
  });

  // ══════════════════════ «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29) ══════════════════════

  /** Ҳамкор таклифларига оммавий сотувчи нусхасини ёзиш (шартнома ўзгарганда). 400 тадан batch. */
  async function fanOutSellerSnapshot(sellerId, contract) {
    const snap = await db.collection(PRODUCTS).where('smPartnerKey', '==', partnerKeyOf(sellerId)).limit(1000).get();
    const seller = farmerDirect.sellerSnapshot(contract, tashkentParts(now()).dateKey);
    for (let i = 0; i < snap.docs.length; i += 400) {
      const b = db.batch();
      snap.docs.slice(i, i + 400).forEach((d) => b.update(d.ref, { smSeller: seller, updatedAt: ts() }));
      await b.commit();
    }
    return snap.size;
  }

  /**
   * Шартнома (фақат admin): { sellerId, contract }. Сотувчи — тасдиқланган Улгуржи сотувчиси (ҳамкор).
   * Тарих: sm_farmer_contracts/{id}/history/v{n} (ўзгармас) + admin_audit (41-банд). Олдинги ёзув устидан ёзилмайди — тарихда қолади.
   */
  exportsObj.adminUpsertSmFarmerContract = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const actor = await requireAdmin(context);
    const sellerId = typeof (data && data.sellerId) === 'string' ? data.sellerId.trim() : '';
    if (!/^\d{9,12}$/.test(sellerId)) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'sellerId' });
    const contract = trimDeep(data && data.contract);
    const v = farmerDirect.validateContract(contract);
    if (!v.ok) throw fail('invalid-argument', 'CONTRACT_INVALID', { errors: v.errors });
    const [sellerSnap, distSnap, partnerSnap] = await Promise.all([
      db.collection(SELLERS).doc(sellerId).get(),
      db.collection('geo_districts').doc(contract.pickup.districtId).get(),
      db.collection(PARTNERS).doc(sellerId).get(),
    ]);
    // Ҳамкор (эга 2026-12-03) ёки эски тасдиқланган Улгуржи сотувчиси.
    const sellerOk = partnerSnap.exists || (sellerSnap.exists && (sellerSnap.data() || {}).approvalStatus === 'approved');
    if (!sellerOk) throw fail('failed-precondition', 'SELLER_NOT_FOUND');
    const regionId = distSnap.exists ? String((distSnap.data() || {}).regionId || '') : '';
    if (!regionId) throw fail('invalid-argument', 'CONTRACT_INVALID', { errors: ['PICKUP_DISTRICT_UNKNOWN pickup.districtId'] });
    const ref = db.collection(farmerDirect.CONTRACTS).doc(sellerId);
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const cur = await t.get(ref);
        const prev = cur.exists ? (cur.data() || {}) : null;
        const version = (prev && Number.isInteger(prev.version) ? prev.version : 0) + 1;
        const doc = {
          ...contract,
          scanUrl: contract.scanUrl || '',
          grownArea: contract.grownArea || '',
          note: contract.note || '',
          pickup: { ...contract.pickup, regionId },
          sellerId,
          partnerKey: partnerKeyOf(sellerId),
          companyName: String((partnerSnap.data() || {}).companyName || (sellerSnap.data() || {}).companyName || '').slice(0, 120),
          obligationsVersion: farmerDirect.OBLIGATIONS_VERSION,
          version,
          updatedAt: ts(),
          updatedBy: actor,
          ...(prev ? {} : { createdAt: ts() }),
        };
        t.set(ref, doc);
        t.create(ref.collection('history').doc(`v${version}`), { ...doc, at: ts() });
        t.set(db.collection(ADMIN_AUDIT).doc(), {
          kind: 'sm_farmer_contract_set', actor, target: `${farmerDirect.CONTRACTS}/${sellerId}`, version,
          status: contract.status, prevStatus: prev ? prev.status || null : null, validUntil: contract.validUntil, at: ts(),
        });
        return { version, doc };
      });
    } catch (e) {
      rethrow(e, 'adminUpsertSmFarmerContract', { userId: actor });
    }
    const offersUpdated = await fanOutSellerSnapshot(sellerId, out.doc);
    log({ action: 'adminUpsertSmFarmerContract', result: 'ok', userId: actor, version: out.version, status: contract.status, offersUpdated, duration: Date.now() - started });
    return { ok: true, version: out.version, offersUpdated };
  });

  /** Шартномалар рўйхати (admin) + тасдиқланган ҳамкорлар (шартнома тузиш учун танлов). */
  exportsObj.adminListSmFarmerContracts = functions.https.onCall(async (data, context) => {
    await requireAdmin(context);
    const [cs, ws, ps] = await Promise.all([
      db.collection(farmerDirect.CONTRACTS).limit(500).get(),
      db.collection(SELLERS).where('approvalStatus', '==', 'approved').limit(500).get(),
      db.collection(PARTNERS).limit(1000).get(),
    ]);
    // Танлов: ҳамкорлар (эга 2026-12-03) + эски тасдиқланган Улгуржи сотувчилари (бир id — бир марта).
    const ss = { docs: [...ps.docs, ...ws.docs.filter((d) => !ps.docs.some((p) => p.id === d.id))] };
    const todayKey = tashkentParts(now()).dateKey;
    const plain = (x) => JSON.parse(JSON.stringify(x, (k, v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : v)));
    return {
      ok: true,
      todayKey,
      contracts: cs.docs.map((d) => ({ ...plain(d.data() || {}), sellerId: d.id, active: farmerDirect.contractActive(d.data() || {}, todayKey) })),
      sellers: ss.docs.map((d) => ({ sellerId: d.id, companyName: String((d.data() || {}).companyName || '') })),
    };
  });

  /** Созламалар (admin): { expectedVersion, settings } — версия қулфи + аудит (олдинги/янги). */
  exportsObj.adminSetSmFarmerDirectSettings = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const expectedVersion = data ? data.expectedVersion : undefined;
    if (!Number.isInteger(expectedVersion) || expectedVersion < 0) throw fail('invalid-argument', 'EXPECTED_VERSION_INVALID');
    const settings = trimDeep(data && data.settings);
    const v = farmerDirect.validateFarmerSettings(settings);
    if (!v.ok) throw fail('invalid-argument', 'SETTINGS_INVALID', { errors: v.errors });
    const ref = db.collection(farmerDirect.SETTINGS_DOC[0]).doc(farmerDirect.SETTINGS_DOC[1]);
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const snap = await t.get(ref);
        const cur = snap.exists ? (snap.data() || {}) : {};
        const currentVersion = Number.isInteger(cur.version) ? cur.version : 0;
        if (expectedVersion !== currentVersion) throw fail('failed-precondition', 'SETTINGS_VERSION_CONFLICT', { currentVersion });
        const version = currentVersion + 1;
        const before = {};
        for (const k of ['stage', 'groupIds', 'feeBps', 'priceGraceMin', 'prepHours']) before[k] = cur[k] === undefined ? null : cur[k];
        t.set(ref, { ...settings, version, updatedAt: ts(), updatedBy: actor });
        t.set(db.collection(ADMIN_AUDIT).doc(), {
          kind: 'sm_farmer_settings_set', actor, target: farmerDirect.SETTINGS_DOC.join('/'), version, before,
          after: { stage: settings.stage, groupIds: settings.groupIds, feeBps: settings.feeBps, priceGraceMin: settings.priceGraceMin, prepHours: settings.prepHours },
          testers: settings.testerIds.length, at: ts(),
        });
        return { version };
      });
    } catch (e) {
      rethrow(e, 'adminSetSmFarmerDirectSettings', { userId: actor });
    }
    log({ action: 'adminSetSmFarmerDirectSettings', result: 'ok', userId: actor, ...out, stage: settings.stage, feeBps: settings.feeBps });
    return { ok: true, ...out };
  });

  /**
   * «АВА махсус таклифи» (admin): { productId, untilMs|null, volume?, note? } — фақат ҳамкор таклифи. Нарх — деҳқон
   * нархи (келишилган арзон нархни деҳқон ўзи қўяди); белги сотувчи, нарх, ҳажм ва муддатни очиқ кўрсатади. null — олиб ташлаш.
   */
  exportsObj.adminSetSmSpecialOffer = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const productId = String((data && data.productId) || '');
    if (!PRODUCT_ID_RE.test(productId)) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'productId' });
    const untilMs = data && data.untilMs != null ? Number(data.untilMs) : null;
    if (untilMs != null && (!Number.isInteger(untilMs) || untilMs <= now() || untilMs > now() + 366 * DAY_MS)) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'untilMs' });
    const volMilli = data && data.volume != null ? toMilli(data.volume) : null;
    if (data && data.volume != null && (volMilli == null || volMilli <= 0)) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'volume' });
    const note = String((data && data.note) || '').trim().slice(0, 120);
    const ref = db.collection(PRODUCTS).doc(productId);
    await db.runTransaction(async (t) => {
      const s = await t.get(ref);
      const x = s.exists ? (s.data() || {}) : null;
      if (!x || !x.smPartnerKey) throw fail('not-found', 'PRODUCT_NOT_FOUND', { productId });
      const special = untilMs == null ? null : { untilMs, volume: volMilli == null ? null : fromMilli(volMilli), note, price: x.price, setBy: actor, setAtMs: now() };
      t.update(ref, { smSpecial: special, updatedAt: ts() });
      t.set(db.collection(ADMIN_AUDIT).doc(), { kind: 'sm_special_offer_set', actor, target: `${PRODUCTS}/${productId}`, untilMs, volume: special ? special.volume : null, price: x.price, at: ts() });
    });
    log({ action: 'adminSetSmSpecialOffer', result: 'ok', userId: actor, productId, on: untilMs != null });
    return { ok: true };
  });

  // ── Оммавий оферта (эга 2026-11-29): деҳқон иловада тасдиқлаш билан шартнома тузади ──

  /** Профил (wholesale_sellers + geo_districts/geo_regions) → оферта маълумоти (эга 2026-11-29: тизим ўзи олади). */
  async function profileOfferDetails(sellerId) {
    // Эга 2026-12-03: ҳамкор маълумоти — sm_partners (харитадаги жой мажбурий); эски — wholesale_sellers.
    const [pSnap, sSnap] = await Promise.all([db.collection(PARTNERS).doc(sellerId).get(), db.collection(SELLERS).doc(sellerId).get()]);
    const s = pSnap.exists ? smPartners.farmerProfileView(pSnap.data() || {}) : (sSnap.exists ? (sSnap.data() || {}) : {});
    const dId = String(s.districtId || '').trim();
    const dSnap = /^[a-z0-9_-]{2,40}$/.test(dId) ? await db.collection('geo_districts').doc(dId).get() : null;
    const d = dSnap && dSnap.exists ? (dSnap.data() || {}) : null;
    const rId = String((d && d.regionId) || s.regionId || '').trim();
    const rSnap = rId ? await db.collection('geo_regions').doc(rId).get() : null;
    const r = rSnap && rSnap.exists ? (rSnap.data() || {}) : null;
    const out = farmerDirect.offerDetailsFromProfile(s, d, r);
    return { ...out, regionId: rId };
  }

  /** Оферта матни (ягона манба — сервер) + профилдан олинадиган маълумот (имзоланадиган) + жорий шартнома. */
  exportsObj.partnerGetSmFarmerOffer = warmHttps.onCall(async (data, context) => {
    const partner = await requirePartner(context);
    const [snap, prof] = await Promise.all([db.collection(farmerDirect.CONTRACTS).doc(partner.id).get(), profileOfferDetails(partner.id)]);
    const c = snap.exists ? (snap.data() || {}) : null;
    const todayKey = tashkentParts(now()).dateKey;
    return {
      ok: true,
      offerVersion: farmerDirect.OFFER_VERSION,
      text: farmerDirect.OFFER_TEXT,
      profile: { ...prof.details, missing: prof.missing },
      contract: c ? {
        sellerType: c.sellerType, farmName: c.farmName || '', grownArea: c.grownArea || '', committedKg: c.committedKg || 0,
        pickup: c.pickup ? { districtId: c.pickup.districtId, address: c.pickup.address, lat: c.pickup.lat, lng: c.pickup.lng } : null,
        status: c.status, contractNo: c.contractNo || '', signedAt: c.signedAt || '', validUntil: c.validUntil || '',
        offerVersion: (c.acceptance && c.acceptance.offerVersion) || '', active: farmerDirect.contractActive(c, todayKey),
      } : null,
    };
  });

  /**
   * Офертани қабул қилиш: { offerVersion, accept:true }. Маълумот — ПРОФИЛДАН (эга 2026-11-29: «тизимнинг ўзи олади ва
   * имзолайди»); клиент юборган маълумот ишлатилмайди (18-банд). Имзоланган маълумот нусхаси acceptance.signed да.
   * Админ тўхтатган/тугатган шартномани ҳамкор ўзи қайта фаоллаштиролмайди (CONTRACT_SUSPENDED). Тарих + admin_audit.
   */
  exportsObj.partnerAcceptSmFarmerOffer = functions.https.onCall(async (data, context) => {
    const partner = await requirePartner(context);
    if (!data || data.accept !== true || data.offerVersion !== farmerDirect.OFFER_VERSION) {
      throw fail('failed-precondition', 'OFFER_VERSION_CHANGED', { offerVersion: farmerDirect.OFFER_VERSION });
    }
    const prof = await profileOfferDetails(partner.id);
    if (prof.missing.length) throw fail('failed-precondition', 'PROFILE_INCOMPLETE', { missing: prof.missing });
    const details = prof.details;
    const v = farmerDirect.validateOfferDetails(details);
    if (!v.ok) throw fail('failed-precondition', 'PROFILE_INCOMPLETE', { errors: v.errors });
    const regionId = prof.regionId;
    if (!regionId) throw fail('failed-precondition', 'PROFILE_INCOMPLETE', { missing: ['district'] });
    const ref = db.collection(farmerDirect.CONTRACTS).doc(partner.id);
    const todayKey = tashkentParts(now()).dateKey;
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const cur = await t.get(ref);
        const prev = cur.exists ? (cur.data() || {}) : null;
        if (prev && (prev.status === 'suspended' || prev.status === 'ended')) throw fail('failed-precondition', 'CONTRACT_SUSPENDED');
        const version = (prev && Number.isInteger(prev.version) ? prev.version : 0) + 1;
        const doc = {
          sellerType: details.sellerType,
          farmName: details.farmName,
          grownArea: details.grownArea,
          committedKg: (prev && prev.committedKg) || null, // профилда йўқ; админ киритиши мумкин
          pickup: { ...details.pickup, regionId },
          contractNo: (prev && prev.contractNo) || farmerDirect.offerContractNo(partner.key),
          signedAt: (prev && prev.signedAt && prev.acceptance && prev.acceptance.offerVersion === farmerDirect.OFFER_VERSION) ? prev.signedAt : todayKey,
          validUntil: (prev && prev.validUntil) || '',
          scanUrl: (prev && prev.scanUrl) || '',
          note: (prev && prev.note) || '',
          status: 'active',
          acceptance: { method: 'in_app_offer', source: 'profile', offerVersion: farmerDirect.OFFER_VERSION, acceptedBy: partner.id, acceptedAtMs: now(), signed: { ...details, pickup: { ...details.pickup, regionId } } },
          sellerId: partner.id,
          partnerKey: partner.key,
          companyName: partner.companyName || '',
          obligationsVersion: farmerDirect.OBLIGATIONS_VERSION,
          version,
          updatedAt: ts(),
          updatedBy: partner.id,
          ...(prev ? {} : { createdAt: ts() }),
        };
        t.set(ref, doc);
        t.create(ref.collection('history').doc(`v${version}`), { ...doc, at: ts() });
        t.set(db.collection(ADMIN_AUDIT).doc(), {
          kind: 'sm_farmer_offer_accepted', actor: partner.id, target: `${farmerDirect.CONTRACTS}/${partner.id}`, version,
          offerVersion: farmerDirect.OFFER_VERSION, sellerType: details.sellerType, at: ts(),
        });
        return { version, doc };
      });
    } catch (e) {
      rethrow(e, 'partnerAcceptSmFarmerOffer', { partnerKey: partner.key });
    }
    const offersUpdated = await fanOutSellerSnapshot(partner.id, out.doc);
    log({ action: 'partnerAcceptSmFarmerOffer', result: 'ok', partnerKey: partner.key, version: out.version, offersUpdated });
    return { ok: true, version: out.version, contractNo: out.doc.contractNo, offersUpdated };
  });

  // ── Топшириш муддати (мажбурият 7, эга 2026-11-29 «тузат») ──
  const PREP_TEXT = Object.freeze({
    remind: {
      uz_Cyrl: { title: 'Гуручни топшириш вақти яқин', body: 'AVA буюртмаси: гуручни 2 соат ичида курьерга топширинг.' },
      uz_Latn: { title: 'Guruçni topşiriş vaqti yaqin', body: 'AVA buyurtmasi: guruçni 2 soat içida kuryerga topşiring.' },
      ru: { title: 'Скоро срок передачи риса', body: 'Заказ AVA: передайте рис курьеру в течение 2 часов.' },
    },
    overdue: {
      uz_Cyrl: { title: 'Топшириш муддати ўтди', body: 'AVA буюртмаси бўйича гуруч курьерга ҳали топширилмаган. Илтимос, тезроқ топширинг.' },
      uz_Latn: { title: 'Topşiriş muddati ötdi', body: "AVA buyurtmasi böyiça guruç kuryerga hali topşirilmagan. Iltimos, tezroq topşiring." },
      ru: { title: 'Срок передачи истёк', body: 'Рис по заказу AVA ещё не передан курьеру. Пожалуйста, передайте как можно скорее.' },
    },
    staff: {
      uz_Cyrl: { title: 'Деҳқон буюртмаси кечикди', body: 'Гуруч курьерга белгиланган вақтда топширилмади: {farm}. Буюртма: {orderId}.' },
      uz_Latn: { title: 'Dehqon buyurtmasi keçikdi', body: 'Guruç kuryerga belgilangan vaqtda topşirilmadi: {farm}. Buyurtma: {orderId}.' },
      ru: { title: 'Заказ фермера просрочен', body: 'Рис не передан курьеру в срок: {farm}. Заказ: {orderId}.' },
    },
  });

  async function notifyPrep(userId, kind, vars = {}) {
    try {
      const u = await userDocRef(canonicalUid(String(userId)));
      if (!u) return false;
      const m = PREP_TEXT[kind][normalizeLang(u.data.appLang)] || PREP_TEXT[kind].uz_Cyrl;
      const fill = (s) => Object.entries(vars).reduce((acc, [k, val]) => acc.replace(`{${k}}`, String(val)), s);
      await notifyUserInApp({
        userId: u.ref.id, title: m.title, body: fill(m.body), category: 'order', screen: 'home',
        source: `sm_farmer_prep_${kind}`, dataType: `sm_farmer_prep_${kind}`,
      });
      return true;
    } catch (e) {
      log({ action: 'notifyPrep', result: 'notify_error', kind, errorCode: 'NOTIFY_FAILED' });
      return false;
    }
  }

  /**
   * Ҳар 15 дақиқа: smPrepState waiting|overdue буюртмалар (битта майдон — автоматик индекс). Ҳолат транзакцияда
   * даъво қилинади (қайта ишга тушиш — такрор хабар йўқ, 21-банд); хабарлар — кейин, best-effort.
   */
  async function runFarmerPrepWatch() {
    const started = Date.now();
    const snap = await db.collection(ORDERS).where('smPrepState', 'in', ['waiting', 'overdue']).limit(500).get();
    const counts = { handed: 0, cancelled: 0, overdue: 0, remind: 0 };
    let staff = null;
    for (const d of snap.docs) {
      const claimed = await db.runTransaction(async (t) => {
        const s = await t.get(d.ref);
        const od = s.data() || {};
        const act = farmerDirect.prepAction(od, now());
        if (!act) return null;
        const patch = act === 'remind' ? { smPrepReminded: true }
          : { smPrepState: act, ...(act === 'handed' ? { smPrepHandedAt: ts() } : {}), ...(act === 'overdue' ? { smPrepOverdueAt: ts() } : {}) };
        t.update(d.ref, patch); // smPrepOverdueAt / smPrepHandedAt — вақт белгиси буюртманинг ўзида
        return { act, od };
      });
      if (!claimed) continue;
      counts[claimed.act] += 1;
      if (claimed.act !== 'remind' && claimed.act !== 'overdue') continue;
      const pl = await d.ref.collection('private').doc('partner_lines').get();
      const farmerKeys = new Set((claimed.od.smFarmers || []).map((f) => f.partnerKey));
      const sellers = new Set(((((pl.data() || {}).lines) || []).filter((l) => l.sellerId && farmerKeys.has(l.partnerKey))).map((l) => l.sellerId));
      for (const sellerId of sellers) await notifyPrep(sellerId, claimed.act);
      if (claimed.act === 'overdue') {
        if (!staff) staff = (await db.collection('users').where('role', 'in', [...OPERATOR_ROLES]).limit(50).get()).docs.map((x) => x.id);
        const farm = (claimed.od.smFarmers || []).map((f) => f.farmName).filter(Boolean).join(', ');
        for (const uid of staff) await notifyPrep(uid, 'staff', { farm, orderId: d.id });
      }
    }
    log({ action: 'smFarmerPrepWatch', result: 'ok', scanned: snap.size, ...counts, duration: Date.now() - started });
    return counts;
  }

  exportsObj.smFarmerPrepWatch = fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 15 minutes')
    .timeZone('Asia/Tashkent')
    .onRun(() => runFarmerPrepWatch());

  /**
   * Етишмовчиликка 30 дақиқада жавоб келмади — эга қарори 2026-12-03 («Автомат олиб ташлаш»): тизим маҳсулотни олиб
   * ташлайди, ҳамёнга қайтим (мавжуд adjustOrder, 'cap'); охирги маҳсулот бўлса — буюртма бекор, тўлиқ қайтим (эга:
   * «Бекор + тўлиқ қайтим»). Идемпотент: ҳар қатор учун idem ҳужжати (қайта ишга тушиш — такрор ечим/хабар йўқ, 21-банд).
   */
  async function runShortageExpireSweep() {
    const started = Date.now();
    const snap = await db.collection(ORDERS).where('smShortagePending', '==', true).limit(300).get();
    const nowMs = now();
    const counts = { removed: 0, cancelled: 0, skipped: 0, errors: 0 };
    for (const d of snap.docs) {
      const od = d.data() || {};
      if (od.subtype !== 'supermarket') continue;
      const due = (Array.isArray(od.items) ? od.items : []).filter((l) => linePending(l) && Number(l.shortage.answerByMs) > 0 && Number(l.shortage.answerByMs) <= nowMs);
      for (const l of due) {
        const idem = { ref: db.collection(IDEM).doc(`sm_short_expire_${d.id}_${l.productId}_${l.shortage.reportedAtMs || 0}`), type: 'smShortageExpireSweep' };
        let out = null;
        try {
          out = await adjustOrder({
            orderId: d.id, actor: 'system', actorRole: 'system', action: 'shortage_remove', by: 'smShortageExpireSweep', idem,
            mutate: (lines, o) => applyShortageChoice(lines, { productId: l.productId, choice: 'remove', feeBp: feeSpecOfOrder(o), hold: holdSpecOfOrder(o), actor: 'system', nowMs: now() }),
            auditExtra: { productId: l.productId, choice: 'remove', reason: 'shortage_timeout' },
          });
        } catch (e) {
          const code = e && e.details && e.details.code;
          if (code === 'LAST_LINE') {
            try {
              out = await cancelOrderForShortage({ orderId: d.id, productId: l.productId, actor: 'system', actorRole: 'system', idem });
            } catch (e2) {
              counts.errors += 1;
              log({ action: 'smShortageExpireSweep', result: 'error', orderId: d.id, errorCode: (e2 && e2.details && e2.details.code) || 'INTERNAL' });
            }
          } else if (['LINE_SHORTAGE_RESOLVED', 'ORDER_STATE_LOCKED', 'LINE_NOT_FOUND'].includes(code)) {
            counts.skipped += 1;
          } else {
            counts.errors += 1;
            log({ action: 'smShortageExpireSweep', result: 'error', orderId: d.id, errorCode: code || 'INTERNAL' });
          }
        }
        if (!out || out.duplicate || !out.changed) continue;
        const name = String(l.name || '');
        await notifyPartnerShortageAnswer(d.id, l.productId, out.cancelled ? 'cancelled' : 'remove', { name });
        if (out.userId) {
          await notifyCustomer(out.userId, out.cancelled ? SHORTAGE_CANCEL_TEXT : SHORTAGE_TIMEOUT_TEXT, { name, refund: fmtSum(out.refund) }, {
            source: 'supermarket_shortage_timeout', dataType: 'supermarket_shortage', extraNews: { orderId: d.id }, extraData: { orderId: d.id },
          });
        }
        counts[out.cancelled ? 'cancelled' : 'removed'] += 1;
      }
    }
    log({ action: 'smShortageExpireSweep', result: 'ok', scanned: snap.size, ...counts, duration: Date.now() - started });
    return counts;
  }

  exportsObj.smShortageExpireSweep = fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 5 minutes')
    .timeZone('Asia/Tashkent')
    .onRun(() => runShortageExpireSweep());


  return {
    upsertOfferTx, requireAdmin, requirePartner, partnerAutoApprove, fail, runWeeklyReminders, runFarmerPrepWatch, verifySmDeliveryCode,
    runShortageExpireSweep,
    // Ҳамкорга хабар (sm_price_admin.js, эга 2026-12-14): 12/9 хонали users ҳужжати — ягона қидирув.
    userDocRef,
  };
}

/** Тизим ўзи «тугади» қилган (stock 0) — admin қўлда қўйган эмас. */
function autoOut(d) {
  const x = d || {};
  return x.smStatus === 'out_of_stock' && x.smAutoOutOfStock === true;
}

function isCancelled(od) {
  const s = String(od.status || '');
  const fs = String(od.fulfillmentStatus || '').toLowerCase();
  return s === 'rejected' || s === 'cancelled' || fs === 'cancelled';
}

// supermarket_reports.js бу модулни талаб қилади — кеч юкланади (айланма require йўқ); isDelivered/lineQtyMilli — ягона манба.
const smReports = () => require('./supermarket_reports');

/** Сотув ҳисоблагичига кирадими (эга 2026-12-22): СМ буюртмаси, якуний «етказилди», бекор/рад ЭМАС. */
function smSoldCountable(od) {
  return !!od && od.subtype === 'supermarket' && smReports().isDelivered(od) && !isCancelled(od);
}

/** Таклиф бўйича етказилган миқдор (милли, бутун): тортилган бўлса actualQty, олинган қатор — 0 ([lineQtyMilli]). */
function smSoldDeltasOf(od) {
  const out = {};
  for (const l of (Array.isArray(od && od.items) ? od.items : [])) {
    const pid = l && typeof l.productId === 'string' ? l.productId : '';
    const q = smReports().lineQtyMilli(l);
    if (pid && q > 0) out[pid] = (out[pid] || 0) + q;
  }
  return out;
}

/** Таксономия версияси учун 3 ҳужжат (callable ва seed бир хил шакл). */
function buildTaxonomyVersionDocs({ categories, version, previousVersion, actor, ts }) {
  const doc = { categories, version, updatedAt: ts, updatedBy: actor };
  return {
    doc,
    history: { ...doc, taxonomy: 'supermarket', previousVersion: previousVersion == null ? null : previousVersion },
    audit: { kind: 'supermarket_taxonomy_set', actor, target: `taxonomy/supermarket v${version}`, version, at: ts },
  };
}

module.exports = {
  attachSupermarket,
  // тоза (тестлар)
  toMilli, fromMilli, lineTotalOf, holdExtraOf, holdBpsOf, holdSpecOfSettings, holdSpecOfOrder, HOLD_ROUNDING, HOLD_LEGACY_ROUNDING, feeBpOf, feeOf, feeConfigFromApp, computeCharge,
  tashkentParts, availableSlots, gateFromModuleStatus, supermarketGate, gateGeoOfUser, removedGroupIds,
  partnerKeyOf, partnerProductId, effectiveSmStatus, nextModeration, ownStorageUrl, OFFER_CONTENT_KEYS, PARTNER_PREFIX, MODERATION, validateSupermarketTaxonomy, validateSupermarketSettings,
  feeSpecOfOrder, validateOffer, validateCost, offerHasPhoto, checkOfferAttrs, validateGroupAttrs, ATTR_TYPES, validateSupermarketDepartments, keepDepartments, DEPARTMENT_FIELDS, findGroup, offerSearchTokens, priceSupermarketOrder, applyWeights, adjustment,
  buildTaxonomyVersionDocs, isCancelled, trimDeep, messagesOf, smSoldCountable, smSoldDeltasOf,
  // 2-босқич
  offerSellable, buyerPriceOf, applyShortageReport, applyShortageChoice, chargeAfter, remindOk, listShapeProblem, nextRemindAtMs, advanceRemindMs,
  stableStringify, isPlainObject, stepOk, stepMilliOf,
  DEBIT_NOTES, REMIND_TEXT, SHORTAGE_TEXT, SHORTAGE_ANSWER_MS, PAIRS_MAX, LIST_ID_RE, ID_RE, PRODUCT_ID_RE, LIMITS,
  MSG, UNITS, PACK_UNITS, PACK_KINDS, OPERATOR_ROLES, REFUND_NOTES, STAGES, SM_STATUSES, LANGS, TAXONOMY_DOC, SETTINGS_DOC, HISTORY_COLLECTION, HISTORY_PREFIX,
  TARIFF_VERSION, UNIT_LABELS, UNIT_DEFS, unitFromInput, ORDER_ORIGINS, SM_PAYMENT_METHODS,
  // 3-босқич: курьер тўлови
  courierPayoutProblems, courierPayoutSnapshot, normalizeCourierPayout, COURIER_PAYOUT_MODES,
};
