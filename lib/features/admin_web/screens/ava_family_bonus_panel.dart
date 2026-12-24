import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/utils/formatters.dart' show formatPrice;
import '../services/admin_family_bonus_service.dart';
import '../services/admin_incentives_service.dart' show tashkentDateOf, tashkentDayStartMs;
import '../utils/family_bonus_config.dart';

/// «AVA бонус» → «Оилавий бонус» (эга 2026-12-24, SPEC §9): барча параметрлар, «Тўхтатиш / Ёқиш», бюджет ҳисоблагичлари,
/// ўзгаришлар тарихи ва жонли калькулятор. Ҳисоб ва текширув — СЕРВЕРда; бу ерда фақат кўрсатиш ва превью (§44).

const _langs = ['uz_Cyrl', 'uz_Latn', 'ru'];
const _t = <String, List<String>>{
  // uz_Cyrl, uz_Latn, ru
  'title': ['Оилавий бонус', 'Oilaviy bonus', 'Семейный бонус'],
  'intro': [
    'Рўйхатдан ўтиш, қариндош ва машина бонуслари — битта созлама. Ўзгариш илова янгиланмасдан дарҳол ишлайди; аввал берилган бонуслар ўзгармайди.',
    "Ro'yxatdan o'tish, qarindosh va mashina bonuslari — bitta sozlama. O'zgarish ilova yangilanmasdan darhol ishlaydi; avval berilgan bonuslar o'zgarmaydi.",
    'Бонусы за регистрацию, родственников и машину — одна настройка. Изменения работают сразу, без обновления приложения; уже выданные бонусы не меняются.',
  ],
  'version': ['версия', 'versiya', 'версия'],
  'updated': ['Охирги ўзгариш: {at} · {by}', "Oxirgi o'zgarish: {at} · {by}", 'Последнее изменение: {at} · {by}'],
  'notSaved': [
    'Созлама ҳали сақланмаган — сукут қийматлар кўрсатилмоқда.',
    "Sozlama hali saqlanmagan — sukut qiymatlar ko'rsatilmoqda.",
    'Настройка ещё не сохранена — показаны значения по умолчанию.',
  ],
  'readOnly': [
    'Фақат кўриш: созламани фақат бош админ (superadmin) ўзгартира олади.',
    "Faqat ko'rish: sozlamani faqat bosh admin (superadmin) o'zgartira oladi.",
    'Только просмотр: менять настройку может только главный админ (superadmin).',
  ],
  'reload': ['Янгилаш', 'Yangilash', 'Обновить'],
  'loadFail': ['Юклаб бўлмади. Қайта уриниб кўринг.', "Yuklab bo'lmadi. Qayta urinib ko'ring.", 'Не удалось загрузить. Попробуйте ещё раз.'],
  // Тўхтатиш / Ёқиш (D6)
  'pauseTitle': ['Бонус бериш', 'Bonus berish', 'Выдача бонусов'],
  'statusOn': ['Ёқилган — янги бонуслар берилмоқда', 'Yoqilgan — yangi bonuslar berilmoqda', 'Включена — новые бонусы выдаются'],
  'statusPaused': ['Тўхтатилган — янги бонус берилмайди', 'To\'xtatilgan — yangi bonus berilmaydi', 'Остановлена — новые бонусы не выдаются'],
  'pauseNote': [
    'Тўхтатилганда фақат ЯНГИ бонус бериш тўхтайди. Аввал берилган бонуслар сарфланаверади. Тўхтатиш даврида юз берган ҳолатларга кейин ҳам бонус берилмайди.',
    "To'xtatilganda faqat YANGI bonus berish to'xtaydi. Avval berilgan bonuslar sarflanaveradi. To'xtatish davrida yuz bergan holatlarga keyin ham bonus berilmaydi.",
    'При остановке прекращается только выдача НОВЫХ бонусов. Уже выданные бонусы можно тратить. За события в период остановки бонус позже не начисляется.',
  ],
  'pauseBtn': ['Тўхтатиш', "To'xtatish", 'Остановить'],
  'resumeBtn': ['Ёқиш', 'Yoqish', 'Включить'],
  'pauseConfirmTitle': ['Бонус беришни тўхтатасизми?', "Bonus berishni to'xtatasizmi?", 'Остановить выдачу бонусов?'],
  'resumeConfirmTitle': ['Бонус беришни қайта ёқасизми?', 'Bonus berishni qayta yoqasizmi?', 'Снова включить выдачу бонусов?'],
  'pauseConfirmMsg': [
    'Янги бонуслар берилмайди, аввалгилари сарфланаверади.',
    'Yangi bonuslar berilmaydi, avvalgilari sarflanaveradi.',
    'Новые бонусы выдаваться не будут, выданные можно тратить.',
  ],
  'resumeConfirmMsg': ['Янги бонуслар яна берила бошлайди.', 'Yangi bonuslar yana berila boshlaydi.', 'Новые бонусы снова начнут выдаваться.'],
  'cancel': ['Бекор', 'Bekor', 'Отмена'],
  'confirm': ['Тасдиқлаш', 'Tasdiqlash', 'Подтвердить'],
  'pausedDone': ['Бонус бериш тўхтатилди.', "Bonus berish to'xtatildi.", 'Выдача бонусов остановлена.'],
  'resumedDone': ['Бонус бериш ёқилди.', 'Bonus berish yoqildi.', 'Выдача бонусов включена.'],
  // Бюджет (D6)
  'budgetTitle': ['Бюджет ва ҳисоблагичлар', 'Byudjet va hisoblagichlar', 'Бюджет и счётчики'],
  'budgetNote': [
    'Бюджет тугаса бонус бериш ЎЗ-ЎЗИДАН ТЎХТАМАЙДИ — керак бўлса «Тўхтатиш»ни ўзингиз босинг.',
    "Byudjet tugasa bonus berish O'Z-O'ZIDAN TO'XTAMAYDI — kerak bo'lsa «To'xtatish»ni o'zingiz bosing.",
    'Когда бюджет исчерпан, выдача НЕ ОСТАНАВЛИВАЕТСЯ сама — при необходимости нажмите «Остановить».',
  ],
  'budgetRef': ['Бюджет кўрсатмаси: {sum} · ишлатилди {pct}%', "Byudjet ko'rsatmasi: {sum} · ishlatildi {pct}%", 'Ориентир бюджета: {sum} · использовано {pct}%'],
  'budgetOver': [
    'Берилган сумма бюджет кўрсатмасидан ошди!',
    "Berilgan summa byudjet ko'rsatmasidan oshdi!",
    'Выданная сумма превысила ориентир бюджета!',
  ],
  'cGranted': ['Берилди', 'Berildi', 'Выдано'],
  'cSpent': ['Сарфланди', 'Sarflandi', 'Потрачено'],
  'cExpired': ['Муддати ўтди', "Muddati o'tdi", 'Истёк срок'],
  'cRevoked': ['Бекор қилинди', 'Bekor qilindi', 'Отозвано'],
  'cForfeited': ['Куйди (ҳисоб ўчирилди)', "Kuydi (hisob o'chirildi)", 'Сгорело (аккаунт удалён)'],
  'cActive': ['Фаол қолдиқ', 'Faol qoldiq', 'Активный остаток'],
  'kind_registration': ['Рўйхатдан ўтиш', "Ro'yxatdan o'tish", 'Регистрация'],
  'kind_relative': ['Қариндошлар', 'Qarindoshlar', 'Родственники'],
  'kind_car': ['Машина', 'Mashina', 'Машина'],
  'count': ['{n} та', '{n} ta', '{n} шт.'],
  'claimed': ['даъво: {n}', "da'vo: {n}", 'заявок: {n}'],
  // Калькулятор
  'calcTitle': ['Калькулятор (сақлашдан олдин текшириш)', 'Kalkulyator (saqlashdan oldin tekshirish)', 'Калькулятор (проверка до сохранения)'],
  'calcHint': [
    'Формадаги жорий қийматлар бўйича битта одам оладиган жами бонус.',
    'Formadagi joriy qiymatlar bo\'yicha bitta odam oladigan jami bonus.',
    'Сумма бонусов одного человека по текущим значениям формы.',
  ],
  'calcRelatives': ['Қариндошлар сони', 'Qarindoshlar soni', 'Число родственников'],
  'calcCar': ['Машина', 'Mashina', 'Машина'],
  'calcReg': ['Рўйхатдан ўтиш бонуси', "Ro'yxatdan o'tish bonusi", 'Бонус за регистрацию'],
  'calcTotal': ['Жами: {sum}', 'Jami: {sum}', 'Итого: {sum}'],
  'calcBreak': [
    'рўйхат {a} + қариндошлар {b} + машина {c}',
    "ro'yxat {a} + qarindoshlar {b} + mashina {c}",
    'регистрация {a} + родственники {b} + машина {c}',
  ],
  // Форма
  'formTitle': ['Созламалар', 'Sozlamalar', 'Настройки'],
  'stage': ['Босқич', 'Bosqich', 'Этап'],
  'stage_off': ['Ўчиқ', "O'chiq", 'Выключен'],
  'stage_internal': ['Ички синов', 'Ichki sinov', 'Внутренний тест'],
  'stage_pilot': ['Пилот (туманлар)', 'Pilot (tumanlar)', 'Пилот (районы)'],
  'stage_public': ['Ҳамма учун', 'Hamma uchun', 'Для всех'],
  'internalPhones': ['Ички синов рақамлари (998XXXXXXXXX, вергул билан)', 'Ichki sinov raqamlari (998XXXXXXXXX, vergul bilan)',
    'Номера внутреннего теста (998XXXXXXXXX, через запятую)'],
  'pilotDistricts': ['Пилот туман ID лари (вергул билан)', 'Pilot tuman ID lari (vergul bilan)', 'ID районов пилота (через запятую)'],
  'age': ['Ёш (иккала томонга)', 'Yosh (ikkala tomonga)', 'Возраст (для обеих сторон)'],
  'ageMin': ['Ёш, дан', 'Yosh, dan', 'Возраст, от'],
  'ageMax': ['Ёш, гача', 'Yosh, gacha', 'Возраст, до'],
  'regTitle': ['Рўйхатдан ўтиш бонуси', "Ro'yxatdan o'tish bonusi", 'Бонус за регистрацию'],
  'enabled': ['Ёқилган', 'Yoqilgan', 'Включено'],
  'amount': ['Сумма, сўм', "Summa, so'm", 'Сумма, сум'],
  'regSince': ['Шу санадан рўйхатдан ўтганларга: {d}', "Shu sanadan ro'yxatdan o'tganlarga: {d}", 'Зарегистрированным с даты: {d}'],
  'pickDate': ['Санани танлаш', 'Sanani tanlash', 'Выбрать дату'],
  'relTitle': ['Қариндош бонуси', 'Qarindosh bonusi', 'Бонус за родственника'],
  'tierCount': ['N-гача (тартиб рақами)', 'N-gacha (tartib raqami)', 'До N-го (порядковый номер)'],
  'tierAmount': ['Ҳар бирига, сўм', "Har biriga, so'm", 'За каждого, сум'],
  'tierHint': [
    'Масалан «5 гача — 10 000»: 1–5-қариндошга 10 000 дан. Сонлар ўсиб борсин, 1–10 қатор.',
    "Masalan «5 gacha — 10 000»: 1–5-qarindoshga 10 000 dan. Sonlar o'sib borsin, 1–10 qator.",
    'Например «до 5 — 10 000»: 1–5-му родственнику по 10 000. Числа по возрастанию, 1–10 строк.',
  ],
  'addTier': ['Қатор қўшиш', "Qator qo'shish", 'Добавить строку'],
  'removeTier': ['Қаторни олиб ташлаш', 'Qatorni olib tashlash', 'Удалить строку'],
  'restAmount': ['Кейингилар учун, сўм', "Keyingilar uchun, so'm", 'За следующих, сум'],
  'unlimited': ['Сони чексиз', 'Soni cheksiz', 'Без ограничения числа'],
  'maxCount': ['Энг кўпи (нечта қариндош)', "Eng ko'pi (nechta qarindosh)", 'Максимум (родственников)'],
  'relations': ['Қариндошлик турлари', 'Qarindoshlik turlari', 'Виды родства'],
  'rel_spouse': ['Турмуш ўртоғи', "Turmush o'rtog'i", 'Супруг(а)'],
  'rel_father': ['Ота', 'Ota', 'Отец'],
  'rel_mother': ['Она', 'Ona', 'Мать'],
  'rel_brother': ['Ака-ука', 'Aka-uka', 'Брат'],
  'rel_sister': ['Опа-сингил', 'Opa-singil', 'Сестра'],
  'rel_son': ['Ўғил', "O'g'il", 'Сын'],
  'rel_daughter': ['Қиз', 'Qiz', 'Дочь'],
  'rel_grandfather': ['Бобо', 'Bobo', 'Дедушка'],
  'rel_grandmother': ['Буви', 'Buvi', 'Бабушка'],
  'rel_grandson': ['Набира (ўғил)', "Nabira (o'g'il)", 'Внук'],
  'rel_granddaughter': ['Набира (қиз)', 'Nabira (qiz)', 'Внучка'],
  'retryDays': ['Тасдиқни кутиш, кун', 'Tasdiqni kutish, kun', 'Ожидание подтверждения, дней'],
  'carTitle': ['Машина бонуси', 'Mashina bonusi', 'Бонус за машину'],
  'carCats': ['AVA сервисда ишлатилади:', 'AVA servisda ishlatiladi:', 'Тратится в AVA сервисе:'],
  'cat_battery': ['Аккумулятор', 'Akkumulyator', 'Аккумулятор'],
  'cat_oil': ['Мой', 'Moy', 'Масло'],
  'cat_tire': ['Шина', 'Shina', 'Шины'],
  'spendTitle': ['Сарфлаш', 'Sarflash', 'Списание'],
  'validityDays': ['Бонус муддати, кун', 'Bonus muddati, kun', 'Срок бонуса, дней'],
  'minOrder': ['Энг кам буюртма, сўм (0 — чекловсиз)', "Eng kam buyurtma, so'm (0 — cheklovsiz)", 'Мин. заказ, сум (0 — без ограничения)'],
  'maxShare': ['Буюртма товарларининг энг кўпи, %', "Buyurtma tovarlarining eng ko'pi, %", 'Не больше доли товаров заказа, %'],
  'spendHint': [
    'Етказиш ҳақи бонусдан тўланмайди. Муддат янги берилган бонусларга қўлланади.',
    "Yetkazish haqi bonusdan to'lanmaydi. Muddat yangi berilgan bonuslarga qo'llanadi.",
    'Доставка бонусом не оплачивается. Срок применяется к новым бонусам.',
  ],
  'budgetRefField': ['Бюджет кўрсатмаси, сўм (фақат кўрсатиш)', "Byudjet ko'rsatmasi, so'm (faqat ko'rsatish)", 'Ориентир бюджета, сум (только отображение)'],
  'reason': ['Ўзгариш сабаби (мажбурий, 3–300 белги)', "O'zgarish sababi (majburiy, 3–300 belgi)", 'Причина изменения (обязательно, 3–300 символов)'],
  'save': ['Сақлаш', 'Saqlash', 'Сохранить'],
  'saved': ['Сақланди: версия {v}.', 'Saqlandi: versiya {v}.', 'Сохранено: версия {v}.'],
  'noChange': ['Ўзгариш йўқ.', "O'zgarish yo'q.", 'Изменений нет.'],
  'conflict': [
    'Бошқа админ шу пайтда ўзгартирди — созлама қайта юкланди. Ўзгаришларни қайта киритинг.',
    "Boshqa admin shu paytda o'zgartirdi — sozlama qayta yuklandi. O'zgarishlarni qayta kiriting.",
    'Другой админ изменил настройку — она перезагружена. Внесите изменения заново.',
  ],
  'saveFail': ['Сақлаб бўлмади. Қайта уриниб кўринг.', "Saqlab bo'lmadi. Qayta urinib ko'ring.", 'Не удалось сохранить. Попробуйте ещё раз.'],
  'denied': ['Рухсат йўқ: фақат бош админ.', "Ruxsat yo'q: faqat bosh admin.", 'Нет доступа: только главный админ.'],
  'fixErrors': ['Хатоларни тузатинг:', "Xatolarni tuzating:", 'Исправьте ошибки:'],
  // Тарих
  'historyTitle': ['Ўзгаришлар тарихи', "O'zgarishlar tarixi", 'История изменений'],
  'historyEmpty': ['Ҳали ўзгариш йўқ.', "Hali o'zgarish yo'q.", 'Изменений пока нет.'],
  'historyFail': ['Тарихни юклаб бўлмади.', "Tarixni yuklab bo'lmadi.", 'Не удалось загрузить историю.'],
  'kind_config': ['созлама', 'sozlama', 'настройка'],
  'kind_pause': ['тўхтатиш/ёқиш', "to'xtatish/yoqish", 'остановка/включение'],
  'changedKeys': ['Ўзгарган: {keys}', "O'zgargan: {keys}", 'Изменено: {keys}'],
  'pausedTag': ['тўхтатилган', "to'xtatilgan", 'остановлено'],
  'sum': ['сўм', "so'm", 'сум'],
  // «AVA бонус» экрани варақлари: эски дастурлар — аввал берилганларни кўриш/бекор қилиш учун.
  'oldPrefix': ['Эски', 'Eski', 'Старое'],
  'oldTabPrograms': ['аёллар ва дастурлар', 'ayollar va dasturlar', 'женщины и программы'],
  'oldTabRelatives': ['қариндошлар', 'qarindoshlar', 'родственники'],
  'oldTabCar': ['машина эгалари', 'mashina egalari', 'владельцы машин'],
  'oldTabRegions': ['вилоят бюджети', 'viloyat byudjeti', 'бюджет областей'],
  // Хато матнлари (сервер `VALIDATION_<path>` билан бир хил калит)
  'err_stage': ['Босқич нотўғри.', "Bosqich noto'g'ri.", 'Неверный этап.'],
  'err_internalPhones': ['Ички рақамлар: 998XXXXXXXXX шаклида, 50 тагача.', 'Ichki raqamlar: 998XXXXXXXXX shaklida, 50 tagacha.',
    'Внутренние номера: в формате 998XXXXXXXXX, до 50.'],
  'err_pilotDistrictIds': ['Пилот туманлари: 50 тагача.', 'Pilot tumanlari: 50 tagacha.', 'Районы пилота: до 50.'],
  'err_ageMin': ['Ёш «дан»: 0–120.', 'Yosh «dan»: 0–120.', 'Возраст «от»: 0–120.'],
  'err_ageMax': ['Ёш «гача»: «дан»дан 120 гача.', 'Yosh «gacha»: «dan»dan 120 gacha.', 'Возраст «до»: от значения «от» до 120.'],
  'err_registration.amount': ['Рўйхат бонуси: бутун сўм, 1 – 10 000 000.', "Ro'yxat bonusi: butun so'm, 1 – 10 000 000.",
    'Бонус за регистрацию: целые сумы, 1 – 10 000 000.'],
  'err_registration.registeredSinceMs': ['Рўйхат санаси нотўғри.', "Ro'yxat sanasi noto'g'ri.", 'Неверная дата регистрации.'],
  'err_relative.tiers': [
    'Поғоналар: 1–10 қатор, сони 1–1000 ва ўсиб борсин, сумма 1 – 10 000 000.',
    "Pog'onalar: 1–10 qator, soni 1–1000 va o'sib borsin, summa 1 – 10 000 000.",
    'Ступени: 1–10 строк, число 1–1000 по возрастанию, сумма 1 – 10 000 000.',
  ],
  'err_relative.restAmount': ['Кейингилар суммаси: 0 – 10 000 000.', 'Keyingilar summasi: 0 – 10 000 000.', 'Сумма за следующих: 0 – 10 000 000.'],
  'err_relative.maxCount': [
    'Энг кўпи: 1–10 000 ва охирги поғона сонидан кам эмас.',
    "Eng ko'pi: 1–10 000 va oxirgi pog'ona sonidan kam emas.",
    'Максимум: 1–10 000 и не меньше числа последней ступени.',
  ],
  'err_relative.relations': ['Камида битта қариндошлик тури танланг.', 'Kamida bitta qarindoshlik turi tanlang.', 'Выберите хотя бы один вид родства.'],
  'err_relative.retryDays': ['Кутиш: 1–365 кун.', 'Kutish: 1–365 kun.', 'Ожидание: 1–365 дней.'],
  'err_car.amount': ['Машина бонуси: бутун сўм, 1 – 10 000 000.', "Mashina bonusi: butun so'm, 1 – 10 000 000.",
    'Бонус за машину: целые сумы, 1 – 10 000 000.'],
  'err_car.categories': ['Камида битта туркум танланг.', 'Kamida bitta turkum tanlang.', 'Выберите хотя бы одну категорию.'],
  'err_spend.validityDays': ['Муддат: 1–3650 кун.', 'Muddat: 1–3650 kun.', 'Срок: 1–3650 дней.'],
  'err_spend.minOrderAmount': ['Энг кам буюртма: 0 – 100 000 000.', 'Eng kam buyurtma: 0 – 100 000 000.', 'Мин. заказ: 0 – 100 000 000.'],
  'err_spend.maxOrderSharePct': ['Улуш: 1–100%.', 'Ulush: 1–100%.', 'Доля: 1–100%.'],
  'err_budgetReference': ['Бюджет кўрсатмаси: 0 – 10 000 000 000 000.', "Byudjet ko'rsatmasi: 0 – 10 000 000 000 000.",
    'Ориентир бюджета: 0 – 10 000 000 000 000.'],
  'err_reason': ['Сабабни ёзинг (3–300 белги).', 'Sababni yozing (3–300 belgi).', 'Укажите причину (3–300 символов).'],
  'err_generic': ['Нотўғри қиймат: {path}.', "Noto'g'ri qiymat: {path}.", 'Неверное значение: {path}.'],
};

/// Панел матни (тест ва ташқи ёрлиқлар учун ҳам — ягона луғат).
String familyBonusText(String lang, String key, [Map<String, String> args = const {}]) {
  var s = (_t[key] ?? [key, key, key])[_langs.contains(lang) ? _langs.indexOf(lang) : 0];
  args.forEach((a, v) => s = s.replaceAll('{$a}', v));
  return s;
}

/// Сервер/клиент хато коди → матн калити: `VALIDATION_relative.tiers.2.amount` → `err_relative.tiers` (энг узун мос).
String familyBonusErrorKey(String code) {
  if (code == 'CONFIG_VERSION_CONFLICT') return 'conflict';
  if (code == 'PERMISSION_DENIED') return 'denied';
  if (!code.startsWith('VALIDATION_')) return 'saveFail';
  var path = code.substring('VALIDATION_'.length);
  while (path.isNotEmpty) {
    if (_t.containsKey('err_$path')) return 'err_$path';
    final cut = path.lastIndexOf('.');
    if (cut <= 0) break;
    path = path.substring(0, cut);
  }
  return 'err_generic';
}

class AvaFamilyBonusPanel extends StatefulWidget {
  const AvaFamilyBonusPanel({super.key, this.service, this.initialLang = 'uz_Cyrl'});

  final AdminFamilyBonusService? service;
  final String initialLang;

  @override
  State<AvaFamilyBonusPanel> createState() => _AvaFamilyBonusPanelState();
}

class _TierRow {
  _TierRow(FamilyBonusTier t, VoidCallback onChange)
      : count = TextEditingController(text: '${t.count}')..addListener(onChange),
        amount = TextEditingController(text: '${t.amount}')..addListener(onChange);

  final TextEditingController count;
  final TextEditingController amount;

  void dispose() {
    count.dispose();
    amount.dispose();
  }
}

class _AvaFamilyBonusPanelState extends State<AvaFamilyBonusPanel> {
  late final AdminFamilyBonusService _svc = widget.service ?? AdminFamilyBonusService();
  late String _lang = _langs.contains(widget.initialLang) ? widget.initialLang : 'uz_Cyrl';

  FamilyBonusState? _state;
  List<FamilyBonusVersion>? _versions;
  bool _versionsFailed = false;
  String? _loadError;
  bool _busy = false;
  String? _msg;
  bool _msgError = false;
  int _version = 0;
  bool _paused = false;

  // Форма
  String _stage = 'off';
  bool _regEnabled = true;
  bool _relEnabled = true;
  bool _unlimited = true;
  bool _carEnabled = true;
  int _regSinceMs = 0;
  final Set<String> _relations = {};
  final Set<String> _cats = {};
  final List<_TierRow> _tiers = [];
  late final _phones = _ctl();
  late final _districts = _ctl();
  late final _ageMin = _ctl();
  late final _ageMax = _ctl();
  late final _regAmount = _ctl();
  late final _rest = _ctl();
  late final _maxCount = _ctl();
  late final _retry = _ctl();
  late final _carAmount = _ctl();
  late final _validity = _ctl();
  late final _minOrder = _ctl();
  late final _share = _ctl();
  late final _budgetRef = _ctl();
  late final _reason = _ctl();

  // Калькулятор (эга мисоли: N=10, машина 1, рўйхат ҳа → 145 000)
  late final _calcN = _ctl('10');
  bool _calcCar = true;
  bool _calcReg = true;

  final List<TextEditingController> _all = [];

  TextEditingController _ctl([String text = '']) {
    final c = TextEditingController(text: text)..addListener(_changed);
    _all.add(c);
    return c;
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  String tr(String k, [Map<String, String> args = const {}]) => familyBonusText(_lang, k, args);

  String _money(int v) => '${formatPrice(v)} ${tr('sum')}';

  bool get _canEdit => _state?.canEdit == true && !_busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    for (final r in _tiers) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _load({bool resetForm = true}) async {
    setState(() => _loadError = null);
    try {
      final s = await _svc.getConfig();
      if (!mounted) return;
      setState(() {
        _state = s;
        _version = s.version;
        _paused = s.grantsPaused;
        if (resetForm) _apply(s.config);
      });
    } catch (_) {
      if (mounted) setState(() => _loadError = tr('loadFail'));
      return;
    }
    await _loadVersions();
  }

  Future<void> _loadVersions() async {
    try {
      final v = await _svc.listVersions();
      if (mounted) setState(() { _versions = v; _versionsFailed = false; });
    } catch (_) {
      if (mounted) setState(() => _versionsFailed = true);
    }
  }

  void _apply(FamilyBonusConfig c) {
    _stage = c.stage;
    _phones.text = c.internalPhones.join(', ');
    _districts.text = c.pilotDistrictIds.join(', ');
    _ageMin.text = '${c.ageMin}';
    _ageMax.text = '${c.ageMax}';
    _regEnabled = c.registrationEnabled;
    _regAmount.text = '${c.registrationAmount}';
    _regSinceMs = c.registeredSinceMs;
    _relEnabled = c.relativeEnabled;
    _disposeLater(List.of(_tiers));
    _tiers
      ..clear()
      ..addAll([for (final t in c.tiers) _TierRow(t, _changed)]);
    _rest.text = '${c.restAmount}';
    _unlimited = c.unlimited;
    _maxCount.text = c.maxCount == null ? '' : '${c.maxCount}';
    _relations
      ..clear()
      ..addAll(c.relations);
    _retry.text = '${c.retryDays}';
    _carEnabled = c.carEnabled;
    _carAmount.text = '${c.carAmount}';
    _cats
      ..clear()
      ..addAll(c.carCategories);
    _validity.text = '${c.validityDays}';
    _minOrder.text = '${c.minOrderAmount}';
    _share.text = '${c.maxOrderSharePct}';
    _budgetRef.text = '${c.budgetReference}';
    _reason.text = '';
  }

  /// Олиб ташланган қатор контроллерлари — кадр тугагач (TextField улардан узилгандан кейин).
  void _disposeLater(List<_TierRow> rows) {
    if (rows.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final r in rows) {
        r.dispose();
      }
    });
  }

  /// Бўш ёки нотўғри — -1 (текширув ушлайди; пул фақат бутун сон).
  static int _n(TextEditingController c) => int.tryParse(c.text.replaceAll(' ', '').trim()) ?? -1;

  FamilyBonusConfig _form() => FamilyBonusConfig(
        stage: _stage,
        internalPhones: familyBonusSplitList(_phones.text),
        pilotDistrictIds: familyBonusSplitList(_districts.text),
        ageMin: _n(_ageMin),
        ageMax: _n(_ageMax),
        registrationEnabled: _regEnabled,
        registrationAmount: _n(_regAmount),
        registeredSinceMs: _regSinceMs,
        relativeEnabled: _relEnabled,
        tiers: [for (final r in _tiers) FamilyBonusTier(count: _n(r.count), amount: _n(r.amount))],
        restAmount: _n(_rest),
        unlimited: _unlimited,
        maxCount: _unlimited ? null : (_maxCount.text.trim().isEmpty ? null : _n(_maxCount)),
        relations: [for (final r in kFamilyBonusRelations) if (_relations.contains(r)) r],
        retryDays: _n(_retry),
        carEnabled: _carEnabled,
        carAmount: _n(_carAmount),
        carCategories: [for (final c in kFamilyBonusCarCategories) if (_cats.contains(c)) c],
        validityDays: _n(_validity),
        minOrderAmount: _n(_minOrder),
        maxOrderSharePct: _n(_share),
        budgetReference: _n(_budgetRef),
      );

  void _say(String m, bool err) => setState(() { _msg = m; _msgError = err; });

  Future<void> _save() async {
    final cfg = _form();
    final errs = familyBonusConfigErrors(cfg);
    if (errs.isNotEmpty || !familyBonusReasonOk(_reason.text)) {
      return _say(tr('fixErrors'), true);
    }
    setState(() => _busy = true);
    try {
      final r = await _svc.setConfig(cfg, reason: _reason.text.trim(), baseVersion: _version);
      if (!mounted) return;
      setState(() => _busy = false);
      if (!r.changed) return _say(tr('noChange'), false);
      await _load();
      if (mounted) _say(tr('saved', {'v': '${r.version}'}), false);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      final key = familyBonusErrorKey(familyBonusErrorCode(e));
      if (key == 'conflict') await _load();
      if (!mounted) return;
      final code = familyBonusErrorCode(e);
      _say(tr(key, {'path': code.replaceFirst('VALIDATION_', '')}), true);
    }
  }

  Future<void> _togglePause() async {
    final pause = !_paused;
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _PauseDialog(
        title: tr(pause ? 'pauseConfirmTitle' : 'resumeConfirmTitle'),
        message: tr(pause ? 'pauseConfirmMsg' : 'resumeConfirmMsg'),
        reasonLabel: tr('reason'),
        cancel: tr('cancel'),
        confirm: tr(pause ? 'pauseBtn' : 'resumeBtn'),
      ),
    );
    if (reason == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await _svc.setPaused(pause, reason: reason, baseVersion: _version);
      if (!mounted) return;
      // Формадаги сақланмаган ўзгаришлар йўқолмасин: фақат версия ва ҳолат янгиланади.
      setState(() {
        _busy = false;
        _version = r.version;
        _paused = pause;
      });
      _say(tr(pause ? 'pausedDone' : 'resumedDone'), false);
      await _loadVersions();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      final key = familyBonusErrorKey(familyBonusErrorCode(e));
      if (key == 'conflict') await _load();
      if (mounted) _say(tr(key, {'path': familyBonusErrorCode(e)}), true);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final init = _regSinceMs > 0 ? tashkentDateOf(_regSinceMs) : DateTime(now.year, now.month, now.day);
    final d = await showDatePicker(context: context, initialDate: init, firstDate: DateTime(2020), lastDate: DateTime(now.year + 5));
    if (d != null && mounted) setState(() => _regSinceMs = tashkentDayStartMs(d));
  }

  static String _two(int v) => v.toString().padLeft(2, '0');

  /// Тошкент вақти (UTC+5): 24.12.2026 19:30.
  static String _dateTime(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(const Duration(hours: 5));
    return '${_two(t.day)}.${_two(t.month)}.${t.year} ${_two(t.hour)}:${_two(t.minute)}';
  }

  static String _date(int ms) {
    final d = tashkentDateOf(ms);
    return '${_two(d.day)}.${_two(d.month)}.${d.year}';
  }

  // ── UI ──

  @override
  Widget build(BuildContext context) {
    final s = _state;
    if (s == null) {
      if (_loadError != null) {
        return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_loadError!, key: const ValueKey('fb_load_error')),
            TextButton(onPressed: _load, child: Text(tr('reload'))),
          ]),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    final cfg = _form();
    final errs = familyBonusConfigErrors(cfg);
    final reasonOk = familyBonusReasonOk(_reason.text);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: ListView(padding: const EdgeInsets.all(16), children: [
          _header(s),
          if (_msg != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_msg!,
                  key: const ValueKey('fb_msg'),
                  style: TextStyle(color: _msgError ? Colors.red.shade700 : Colors.green.shade800, fontWeight: FontWeight.w600)),
            ),
          const SizedBox(height: 12),
          _pauseCard(),
          _budgetCard(s),
          _calcCard(cfg),
          _formCard(errs, reasonOk),
          _historyCard(),
        ]),
      ),
    );
  }

  Widget _header(FamilyBonusState s) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(tr('title'), key: const ValueKey('fb_title'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
          const SizedBox(width: 8),
          Text('(${tr('version')} $_version)', key: const ValueKey('fb_version'), style: const TextStyle(color: Colors.black54)),
          const Spacer(),
          SegmentedButton<String>(
            key: const ValueKey('fb_lang'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'uz_Cyrl', label: Text('Кир')),
              ButtonSegment(value: 'uz_Latn', label: Text('Lot')),
              ButtonSegment(value: 'ru', label: Text('Рус')),
            ],
            selected: {_lang},
            onSelectionChanged: (v) => setState(() => _lang = v.first),
          ),
          const SizedBox(width: 8),
          IconButton(key: const ValueKey('fb_reload'), tooltip: tr('reload'), onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 4),
        Text(tr('intro'), style: const TextStyle(color: Colors.black54)),
        if (s.updatedAtMs != null)
          Text(tr('updated', {'at': _dateTime(s.updatedAtMs!), 'by': s.updatedBy}), style: const TextStyle(color: Colors.black54, fontSize: 12)),
        if (!s.exists)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(tr('notSaved'), key: const ValueKey('fb_not_saved'), style: TextStyle(color: Colors.orange.shade900)),
          ),
        if (!s.canEdit)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(tr('readOnly'), key: const ValueKey('fb_readonly'), style: TextStyle(color: Colors.orange.shade900, fontWeight: FontWeight.w600)),
          ),
      ]);

  Widget _card(String title, List<Widget> children, {Key? key}) => Card(
        key: key,
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );

  Widget _pauseCard() => _card(tr('pauseTitle'), [
        Row(children: [
          Icon(_paused ? Icons.pause_circle : Icons.play_circle, color: _paused ? Colors.red.shade700 : Colors.green.shade700),
          const SizedBox(width: 8),
          Expanded(
            child: Text(tr(_paused ? 'statusPaused' : 'statusOn'),
                key: const ValueKey('fb_pause_status'), style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          FilledButton(
            key: const ValueKey('fb_pause_btn'),
            style: FilledButton.styleFrom(backgroundColor: _paused ? Colors.green.shade700 : Colors.red.shade700),
            onPressed: _canEdit ? _togglePause : null,
            child: Text(tr(_paused ? 'resumeBtn' : 'pauseBtn')),
          ),
        ]),
        const SizedBox(height: 6),
        Text(tr('pauseNote'), style: const TextStyle(color: Colors.black54, fontSize: 12)),
      ]);

  Widget _budgetCard(FamilyBonusState s) {
    final c = s.counters;
    final ref = s.config.budgetReference;
    final over = c.grantedAmount > ref;
    final pct = ref > 0 ? (c.grantedAmount * 100 ~/ ref) : 0;
    Widget row(String label, String value, {Key? key, bool bold = false, Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            SizedBox(width: 260, child: Text(label)),
            Text(value, key: key, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500, color: color)),
          ]),
        );
    String kind(FamilyBonusKindCounter k, {bool car = false}) => [
          _money(k.grantedAmount),
          tr('count', {'n': '${k.grantedCount}'}),
          if (car) tr('claimed', {'n': '${k.claimedCount}'}),
        ].join(' · ');
    return _card(tr('budgetTitle'), key: const ValueKey('fb_budget'), [
      Text(tr('budgetRef', {'sum': _money(ref), 'pct': '$pct'}),
          key: const ValueKey('fb_budget_ref'), style: TextStyle(fontWeight: FontWeight.w600, color: over ? Colors.red.shade700 : null)),
      if (over)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(tr('budgetOver'), key: const ValueKey('fb_budget_over'),
              style: TextStyle(color: Colors.red.shade700, fontWeight: FontWeight.w800)),
        ),
      const SizedBox(height: 8),
      row(tr('cGranted'), '${_money(c.grantedAmount)} · ${tr('count', {'n': '${c.grantedCount}'})}',
          key: const ValueKey('fb_c_granted'), bold: true, color: over ? Colors.red.shade700 : null),
      row('   ${tr('kind_registration')}', kind(c.registration)),
      row('   ${tr('kind_relative')}', kind(c.relative)),
      row('   ${tr('kind_car')}', kind(c.car, car: true)),
      row(tr('cSpent'), _money(c.spentAmount)),
      row(tr('cExpired'), _money(c.expiredAmount)),
      row(tr('cRevoked'), _money(c.revokedAmount)),
      row(tr('cForfeited'), _money(c.forfeitedAmount)),
      row(tr('cActive'), _money(s.activeAmount), key: const ValueKey('fb_c_active'), bold: true),
      const SizedBox(height: 6),
      Text(tr('budgetNote'), style: TextStyle(color: Colors.orange.shade900, fontSize: 12)),
    ]);
  }

  Widget _calcCard(FamilyBonusConfig cfg) {
    final n = int.tryParse(_calcN.text.trim()) ?? 0;
    final p = familyBonusPreview(cfg, relatives: n < 0 ? 0 : n, cars: _calcCar ? 1 : 0, registration: _calcReg);
    return _card(tr('calcTitle'), key: const ValueKey('fb_calc'), [
      Text(tr('calcHint'), style: const TextStyle(color: Colors.black54, fontSize: 12)),
      const SizedBox(height: 8),
      Wrap(spacing: 16, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SizedBox(
          width: 180,
          child: TextField(
            key: const ValueKey('fb_calc_n'),
            controller: _calcN,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
            decoration: InputDecoration(labelText: tr('calcRelatives'), isDense: true),
          ),
        ),
        _switch(tr('calcReg'), _calcReg, (v) => setState(() => _calcReg = v), key: 'fb_calc_reg', always: true),
        _switch(tr('calcCar'), _calcCar, (v) => setState(() => _calcCar = v), key: 'fb_calc_car', always: true),
      ]),
      const SizedBox(height: 8),
      Text(tr('calcTotal', {'sum': _money(p.total)}),
          key: const ValueKey('fb_calc_total'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
      Text(tr('calcBreak', {'a': formatPrice(p.registration), 'b': formatPrice(p.relatives), 'c': formatPrice(p.car)}),
          style: const TextStyle(color: Colors.black54, fontSize: 12)),
    ]);
  }

  Widget _switch(String label, bool value, ValueChanged<bool> onChanged, {required String key, bool always = false}) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Switch(key: ValueKey(key), value: value, onChanged: always || _canEdit ? onChanged : null),
          Text(label),
        ],
      );

  String? _fe(List<String> errs, String path) {
    final code = 'VALIDATION_$path';
    return errs.contains(code) ? tr(familyBonusErrorKey(code)) : null;
  }

  Widget _num(String key, TextEditingController c, String label, {String? error, double width = 220, int maxLen = 14}) => SizedBox(
        width: width,
        child: TextField(
          key: ValueKey(key),
          controller: c,
          enabled: _canEdit,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(maxLen)],
          decoration: InputDecoration(labelText: label, errorText: error, errorMaxLines: 3, isDense: true),
        ),
      );

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 6),
        child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      );

  Widget _formCard(List<String> errs, bool reasonOk) {
    final lastTier = _tiers.isEmpty ? 0 : _n(_tiers.last.count);
    return _card(tr('formTitle'), key: const ValueKey('fb_form'), [
      // Босқич
      Text(tr('stage')),
      const SizedBox(height: 4),
      SegmentedButton<String>(
        key: const ValueKey('fb_stage'),
        showSelectedIcon: false,
        segments: [for (final st in kFamilyBonusStages) ButtonSegment(value: st, label: Text(tr('stage_$st'), key: ValueKey('fb_stage_$st')))],
        selected: {_stage},
        onSelectionChanged: _canEdit ? (v) => setState(() => _stage = v.first) : null,
      ),
      const SizedBox(height: 8),
      TextField(
        key: const ValueKey('fb_phones'),
        controller: _phones,
        enabled: _canEdit,
        decoration: InputDecoration(labelText: tr('internalPhones'), errorText: _fe(errs, 'internalPhones'), isDense: true),
      ),
      const SizedBox(height: 8),
      TextField(
        key: const ValueKey('fb_districts'),
        controller: _districts,
        enabled: _canEdit,
        decoration: InputDecoration(labelText: tr('pilotDistricts'), errorText: _fe(errs, 'pilotDistrictIds'), isDense: true),
      ),
      _section(tr('age')),
      Wrap(spacing: 16, runSpacing: 8, children: [
        _num('fb_age_min', _ageMin, tr('ageMin'), error: _fe(errs, 'ageMin'), width: 140, maxLen: 3),
        _num('fb_age_max', _ageMax, tr('ageMax'), error: _fe(errs, 'ageMax'), width: 140, maxLen: 3),
      ]),
      // Рўйхат
      _section(tr('regTitle')),
      Wrap(spacing: 16, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _switch(tr('enabled'), _regEnabled, (v) => setState(() => _regEnabled = v), key: 'fb_reg_enabled'),
        _num('fb_reg_amount', _regAmount, tr('amount'), error: _fe(errs, 'registration.amount')),
        Text(tr('regSince', {'d': _regSinceMs > 0 ? _date(_regSinceMs) : '—'}), key: const ValueKey('fb_reg_since')),
        TextButton.icon(
          key: const ValueKey('fb_reg_since_pick'),
          onPressed: _canEdit ? _pickDate : null,
          icon: const Icon(Icons.event, size: 18),
          label: Text(tr('pickDate')),
        ),
      ]),
      // Қариндош
      _section(tr('relTitle')),
      _switch(tr('enabled'), _relEnabled, (v) => setState(() => _relEnabled = v), key: 'fb_rel_enabled'),
      Text(tr('tierHint'), style: const TextStyle(color: Colors.black54, fontSize: 12)),
      const SizedBox(height: 6),
      for (var i = 0; i < _tiers.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            SizedBox(width: 28, child: Text('${i + 1}.')),
            _num('fb_tier_count_$i', _tiers[i].count, tr('tierCount'), maxLen: 4),
            const SizedBox(width: 12),
            _num('fb_tier_amount_$i', _tiers[i].amount, tr('tierAmount'), maxLen: 8),
            IconButton(
              key: ValueKey('fb_tier_remove_$i'),
              tooltip: tr('removeTier'),
              onPressed: _canEdit && _tiers.length > 1
                  ? () => setState(() => _disposeLater([_tiers.removeAt(i)]))
                  : null,
              icon: const Icon(Icons.remove_circle_outline),
            ),
          ]),
        ),
      if (_fe(errs, 'relative.tiers') case final e?)
        Text(e, key: const ValueKey('fb_tiers_error'), style: TextStyle(color: Colors.red.shade700, fontSize: 12)),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const ValueKey('fb_tier_add'),
          onPressed: _canEdit && _tiers.length < kFamilyBonusMaxTiers
              ? () => setState(() => _tiers.add(_TierRow(
                    FamilyBonusTier(count: (lastTier > 0 ? lastTier : 0) + 5, amount: _n(_rest) > 0 ? _n(_rest) : 5000), _changed)))
              : null,
          icon: const Icon(Icons.add),
          label: Text(tr('addTier')),
        ),
      ),
      Wrap(spacing: 16, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _num('fb_rest_amount', _rest, tr('restAmount'), error: _fe(errs, 'relative.restAmount'), maxLen: 8),
        _switch(tr('unlimited'), _unlimited, (v) => setState(() => _unlimited = v), key: 'fb_unlimited'),
        if (!_unlimited) _num('fb_max_count', _maxCount, tr('maxCount'), error: _fe(errs, 'relative.maxCount'), maxLen: 5),
        _num('fb_retry_days', _retry, tr('retryDays'), error: _fe(errs, 'relative.retryDays'), maxLen: 3),
      ]),
      const SizedBox(height: 8),
      Text(tr('relations')),
      Wrap(spacing: 4, children: [
        for (final r in kFamilyBonusRelations)
          FilterChip(
            key: ValueKey('fb_rel_$r'),
            label: Text(tr('rel_$r')),
            selected: _relations.contains(r),
            onSelected: _canEdit ? (v) => setState(() => v ? _relations.add(r) : _relations.remove(r)) : null,
          ),
      ]),
      if (_fe(errs, 'relative.relations') case final e?) Text(e, style: TextStyle(color: Colors.red.shade700, fontSize: 12)),
      // Машина
      _section(tr('carTitle')),
      Wrap(spacing: 16, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _switch(tr('enabled'), _carEnabled, (v) => setState(() => _carEnabled = v), key: 'fb_car_enabled'),
        _num('fb_car_amount', _carAmount, tr('amount'), error: _fe(errs, 'car.amount'), maxLen: 8),
        Text(tr('carCats')),
        for (final c in kFamilyBonusCarCategories)
          FilterChip(
            key: ValueKey('fb_cat_$c'),
            label: Text(tr('cat_$c')),
            selected: _cats.contains(c),
            onSelected: _canEdit ? (v) => setState(() => v ? _cats.add(c) : _cats.remove(c)) : null,
          ),
      ]),
      if (_fe(errs, 'car.categories') case final e?) Text(e, style: TextStyle(color: Colors.red.shade700, fontSize: 12)),
      // Сарф
      _section(tr('spendTitle')),
      Wrap(spacing: 16, runSpacing: 8, children: [
        _num('fb_validity', _validity, tr('validityDays'), error: _fe(errs, 'spend.validityDays'), maxLen: 4),
        _num('fb_min_order', _minOrder, tr('minOrder'), error: _fe(errs, 'spend.minOrderAmount'), width: 280, maxLen: 9),
        _num('fb_share', _share, tr('maxShare'), error: _fe(errs, 'spend.maxOrderSharePct'), width: 280, maxLen: 3),
      ]),
      Text(tr('spendHint'), style: const TextStyle(color: Colors.black54, fontSize: 12)),
      const SizedBox(height: 10),
      _num('fb_budget_ref_field', _budgetRef, tr('budgetRefField'), error: _fe(errs, 'budgetReference'), width: 340, maxLen: 14),
      const Divider(height: 28),
      TextField(
        key: const ValueKey('fb_reason'),
        controller: _reason,
        enabled: _canEdit,
        maxLength: kFamilyBonusReasonMax,
        decoration: InputDecoration(labelText: tr('reason'), border: const OutlineInputBorder(), isDense: true),
      ),
      if (errs.isNotEmpty)
        Padding(
          key: const ValueKey('fb_errors'),
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('fixErrors'), style: TextStyle(color: Colors.red.shade700, fontWeight: FontWeight.w600)),
            for (final e in errs) Text('• ${tr(familyBonusErrorKey(e), {'path': e})}', style: TextStyle(color: Colors.red.shade700)),
          ]),
        ),
      Align(
        alignment: Alignment.centerRight,
        child: FilledButton.icon(
          key: const ValueKey('fb_save'),
          onPressed: _canEdit && errs.isEmpty && reasonOk ? _save : null,
          icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save),
          label: Text(tr('save')),
        ),
      ),
    ]);
  }

  Widget _historyCard() {
    final v = _versions;
    return _card(tr('historyTitle'), key: const ValueKey('fb_history'), [
      if (_versionsFailed) Text(tr('historyFail'), style: TextStyle(color: Colors.red.shade700)),
      if (v == null && !_versionsFailed) const LinearProgressIndicator(),
      if (v != null && v.isEmpty) Text(tr('historyEmpty')),
      if (v != null)
        for (final h in v)
          ListTile(
            key: ValueKey('fb_history_${h.version}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(h.kind == 'pause' ? (h.grantsPaused ? Icons.pause_circle_outline : Icons.play_circle_outline) : Icons.tune),
            title: Text([
              'v${h.version}',
              if (h.atMs > 0) _dateTime(h.atMs),
              if (h.by.isNotEmpty) h.by,
              tr('kind_${h.kind}'),
              if (h.stage.isNotEmpty) tr('stage_${h.stage}'),
              if (h.grantsPaused) tr('pausedTag'),
            ].join(' · ')),
            subtitle: Text([
              h.reason,
              if (h.changedKeys.isNotEmpty) tr('changedKeys', {'keys': h.changedKeys.join(', ')}),
            ].join('\n')),
          ),
    ]);
  }
}

class _PauseDialog extends StatefulWidget {
  const _PauseDialog({required this.title, required this.message, required this.reasonLabel, required this.cancel, required this.confirm});

  final String title;
  final String message;
  final String reasonLabel;
  final String cancel;
  final String confirm;

  @override
  State<_PauseDialog> createState() => _PauseDialogState();
}

class _PauseDialogState extends State<_PauseDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.message),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('fb_pause_reason'),
              controller: _ctrl,
              autofocus: true,
              maxLength: kFamilyBonusReasonMax,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: widget.reasonLabel, border: const OutlineInputBorder()),
            ),
          ]),
        ),
        actions: [
          TextButton(key: const ValueKey('fb_pause_cancel'), onPressed: () => Navigator.pop(context), child: Text(widget.cancel)),
          FilledButton(
            key: const ValueKey('fb_pause_ok'),
            onPressed: familyBonusReasonOk(_ctrl.text) ? () => Navigator.pop(context, _ctrl.text.trim()) : null,
            child: Text(widget.confirm),
          ),
        ],
      );
}
