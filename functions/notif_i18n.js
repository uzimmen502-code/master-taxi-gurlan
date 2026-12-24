/**
 * Серверда ёзиладиган хабарлар — УЧ ТИЛДА (uz_Cyrl / uz_Latn / ru).
 *
 * Тил қоидаси (эга, 2026-10-15): матн ўзгарса учала тил бирга. Фойдаланувчи
 * тили ИЛОВАДА сақланади; сервер уни `users/{id}.appLang` дан ўқийди
 * (илова `fcm_service`/тил ўзгарганда ёзади). Майдон йўқ (эски илова) —
 * `uz_Cyrl` (аввалги ҳолат, тахмин қилинмайди).
 *
 * Фақат ҳозирча ўтказилган хабарлар шу ерда: шаҳарлараро автоматик суриш ва
 * йўқолган посилка (`lost_*`, AVA Logistics).
 * Калит → тил → { title, body }; `{name}` ўринбосарлар `render`да.
 */
'use strict';

const DEFAULT_LANG = 'uz_Cyrl';
const LANGS = ['uz_Cyrl', 'uz_Latn', 'ru'];

const MESSAGES = {
  // «AVA оилавий тармоғи» S5 (эга 2026-12-24): оилавий хабарлар. {type} — REST_FRAGMENTS.family_type_*, {author} — исм,
  // {when} — сана · вақт · манзил. Эркин матн push'га кирмайди (§6). Таъзия — хотиржам: эмодзисиз (эга §17а-10).
  family_msg_new: {
    uz_Cyrl: { title: '{type}: {author}', body: '{when}' },
    uz_Latn: { title: '{type}: {author}', body: '{when}' },
    ru: { title: '{type}: {author}', body: '{when}' },
  },
  family_msg_changed: {
    uz_Cyrl: { title: 'Ўзгарди — {type}: {author}', body: '{when}' },
    uz_Latn: { title: 'Özgardi — {type}: {author}', body: '{when}' },
    ru: { title: 'Изменено — {type}: {author}', body: '{when}' },
  },
  family_msg_cancelled: {
    uz_Cyrl: { title: 'Бекор қилинди — {type}: {author}', body: '{when}' },
    uz_Latn: { title: 'Bekor qilindi — {type}: {author}', body: '{when}' },
    ru: { title: 'Отменено — {type}: {author}', body: '{when}' },
  },
  // Робот (кунига битта push, 09:00): туғилган кунлар ва маросимлар бир карточкада (эга §17а-7/8).
  family_robot_bd_one: {
    uz_Cyrl: { title: '🎂 {days} кундан кейин {name}нинг туғилган куни', body: 'AVA робот эслатади. Табрикни олдиндан тайёрлаб қўйинг.' },
    uz_Latn: { title: '🎂 {days} kundan keyin {name}ning tuğilgan kuni', body: 'AVA robot eslatadi. Tabrikni oldindan tayyorlab qöying.' },
    ru: { title: '🎂 Через {days} дн. день рождения: {name}', body: 'Напоминание робота AVA. Подготовьте поздравление заранее.' },
  },
  family_robot_bd_today: {
    uz_Cyrl: { title: '🎂 Бугун {name}нинг туғилган куни', body: 'Табриклашни унутманг.' },
    uz_Latn: { title: '🎂 Bugun {name}ning tuğilgan kuni', body: 'Tabriklaşni unutmang.' },
    ru: { title: '🎂 Сегодня день рождения: {name}', body: 'Не забудьте поздравить.' },
  },
  family_robot_bd_many: {
    uz_Cyrl: { title: '🎂 Яқинларингизнинг туғилган кунлари', body: '{names}' },
    uz_Latn: { title: '🎂 Yaqinlaringizning tuğilgan kunlari', body: '{names}' },
    ru: { title: '🎂 Дни рождения близких', body: '{names}' },
  },
  family_robot_cer: {
    uz_Cyrl: { title: '📅 {title}', body: '{when}' },
    uz_Latn: { title: '📅 {title}', body: '{when}' },
    ru: { title: '📅 {title}', body: '{when}' },
  },
  family_robot_cer_calm: {
    uz_Cyrl: { title: '{title}', body: '{when}' },
    uz_Latn: { title: '{title}', body: '{when}' },
    ru: { title: '{title}', body: '{when}' },
  },
  family_robot_mix: {
    uz_Cyrl: { title: 'AVA робот: бугунги оилавий эслатмалар', body: '{n} та эслатма. Очиб кўринг.' },
    uz_Latn: { title: 'AVA robot: bugungi oilaviy eslatmalar', body: '{n} ta eslatma. Oçib köring.' },
    ru: { title: 'Робот AVA: семейные напоминания на сегодня', body: 'Напоминаний: {n}. Откройте, чтобы посмотреть.' },
  },
  // Юборувчига кунига БИТТА хулоса, 19:30 (эга 2026-12-24 §17б); ҳар тасдиқ учун алоҳида push ЙЎҚ.
  family_confirm_summary: {
    uz_Cyrl: { title: '✅ Хабарингиз тасдиқланди', body: 'Бугун {n} киши тасдиқлади: {title}' },
    uz_Latn: { title: '✅ Xabaringiz tasdiqlandi', body: 'Bugun {n} kişi tasdiqladi: {title}' },
    ru: { title: '✅ Ваше сообщение подтвердили', body: 'Сегодня подтвердили: {n} — {title}' },
  },
  auto_shift_driver: {
    uz_Cyrl: { title: '⏱ Рейс {hours} соатга сурилди', body: 'Салон тўлмади. Янги жўнаш вақти {time} ({n}/{max}).' },
    uz_Latn: { title: '⏱ Reys {hours} soatga surildi', body: 'Salon tölmadi. Yangi jönaş vaqti {time} ({n}/{max}).' },
    ru: { title: '⏱ Рейс перенесён на {hours} ч.', body: 'Салон не заполнен. Новое время отправления {time} ({n}/{max}).' },
  },
  auto_shift_passenger: {
    uz_Cyrl: { title: '🕐 Рейс вақти ўзгарди', body: 'Жўнаш {time} га сурилди. Қулай бўлмаса бронни бекор қилишингиз мумкин.' },
    uz_Latn: { title: '🕐 Reys vaqti özgardi', body: 'Jönaş {time} ga surildi. Qulay bölmasa bronni bekor qilişingiz mumkin.' },
    ru: { title: '🕐 Время рейса изменилось', body: 'Отправление перенесено на {time}. Если неудобно, можно отменить бронь.' },
  },
  auto_shift_stop_cap: {
    uz_Cyrl: { title: '⏱ Рейс автоматик сурилмайди', body: 'Бугунги суриш лимити ({max} марта) тугади. Янги вақтни ўзингиз белгиланг ёки рейсни тугатинг.' },
    uz_Latn: { title: '⏱ Reys avtomatik surilmaydi', body: 'Bugungi suriş limiti ({max} marta) tugadi. Yangi vaqtni özingiz belgilang yoki reysni tugating.' },
    ru: { title: '⏱ Рейс больше не переносится автоматически', body: 'Лимит переносов на сегодня ({max}) исчерпан. Укажите новое время сами или завершите рейс.' },
  },
  china_quote_ready: {
    uz_Cyrl: { title: '🇨🇳 Хитой сўровингизга таклиф келди', body: '{refNo} бўйича таклифни иловада кўришингиз мумкин.' },
    uz_Latn: { title: '🇨🇳 Xitoy sörovingizga taklif keldi', body: '{refNo} böyiça taklifni ilovada körişingiz mumkin.' },
    ru: { title: '🇨🇳 Получено предложение по запросу в Китай', body: 'Предложение по {refNo} можно посмотреть в приложении.' },
  },
  // Улгуржи/Хитой «Буюртма ёзиш» чати (deal_chats.js). Эга 2026-11-01: push'да хабар матни
  // кўрсатилсин — body = `{text}` (120 белгигача), сарлавҳа = маҳсулот номи `{title}`.
  deal_chat_message: {
    uz_Cyrl: { title: '💬 {title}', body: '{text}' },
    uz_Latn: { title: '💬 {title}', body: '{text}' },
    ru: { title: '💬 {title}', body: '{text}' },
  },
  auto_shift_stop_midnight: {
    uz_Cyrl: { title: '⏱ Рейс автоматик сурилмайди', body: 'Жўнаш вақти кеч бўлгани учун рейс бугун яна сурилмайди. Янги кунга кўчиринг ёки тугатинг.' },
    uz_Latn: { title: '⏱ Reys avtomatik surilmaydi', body: 'Jönaş vaqti keç bölgani uçun reys bugun yana surilmaydi. Yangi kunga köçiring yoki tugating.' },
    ru: { title: '⏱ Рейс больше не переносится автоматически', body: 'Время отправления слишком позднее, поэтому рейс сегодня больше не переносится. Перенесите на другой день или завершите.' },
  },

  // ── Ҳайдовчи рейсни қўлда кўчирди (`rescheduleTaxiTrip`, audit H6, 2026-10). Матн PROPOSED —
  // эга тасдиқлайди (рус тили ҳам). `{date}` — КК.ОО, `{time}` — СС:ДД (Тошкент).
  reschedule_passenger: {
    uz_Cyrl: { title: '🕐 Рейс вақти ўзгарди', body: 'Рейс {date} куни соат {time} га кўчирилди. Қулай бўлмаса бронни бекор қилишингиз мумкин.' },
    uz_Latn: { title: '🕐 Reys vaqti özgardi', body: 'Reys {date} kuni soat {time} ga köçirildi. Qulay bölmasa bronni bekor qilişingiz mumkin.' },
    ru: { title: '🕐 Время рейса изменилось', body: 'Отправление перенесено на {date}, {time}. Если неудобно, можно отменить бронь.' },
  },

  // ── Йўқолган посилка (AVA Logistics, D1, 2026-10-16). Матнлар PROPOSED — эга тасдиқлайди
  // (рус тили ҳам ҳали эга кўриб чиқмаган). `{amount}` — посилка қиймати G, `{left}` — қолган қарз.
  lost_customer_full: {
    uz_Cyrl: { title: 'Жўнатма йўқолди — пул қайтарилди', body: '{tracking} жўнатмаси йўқолган деб топилди. Посилка қиймати {amount} сўм ҳисобингизга қайтарилди. Етказиб бериш хизмати ҳақи қайтарилмайди.' },
    uz_Latn: { title: 'Jönatma yöqoldi — pul qaytarildi', body: '{tracking} jönatmasi yöqolgan deb topildi. Posilka qiymati {amount} söm hisobingizga qaytarildi. Yetkazib beriş xizmati haqi qaytarilmaydi.' },
    ru: { title: 'Посылка утеряна — деньги возвращены', body: 'Посылка {tracking} признана утерянной. Стоимость посылки {amount} сум возвращена на ваш счёт. Плата за доставку не возвращается.' },
  },
  lost_customer_partial: {
    uz_Cyrl: { title: 'Жўнатма йўқолди — пул қисман қайтарилди', body: '{tracking} жўнатмаси йўқолган деб топилди. Посилка қийматидан {amount} сўм ҳисобингизга қайтарилди. Қолган {left} сўм курьер тўлаганидан кейин қўшилади. Етказиб бериш хизмати ҳақи қайтарилмайди.' },
    uz_Latn: { title: 'Jönatma yöqoldi — pul qisman qaytarildi', body: '{tracking} jönatmasi yöqolgan deb topildi. Posilka qiymatidan {amount} söm hisobingizga qaytarildi. Qolgan {left} söm kuryer tölaganidan keyin qöşiladi. Yetkazib beriş xizmati haqi qaytarilmaydi.' },
    ru: { title: 'Посылка утеряна — деньги возвращены частично', body: 'Посылка {tracking} признана утерянной. Из стоимости посылки {amount} сум возвращено на ваш счёт. Оставшиеся {left} сум будут добавлены после оплаты курьером. Плата за доставку не возвращается.' },
  },
  lost_customer_none: {
    uz_Cyrl: { title: 'Жўнатма йўқолди', body: '{tracking} жўнатмаси йўқолган деб топилди. Посилка қиймати ({amount} сўм) курьер тўлаганидан кейин ҳисобингизга қайтарилади. Етказиб бериш хизмати ҳақи қайтарилмайди.' },
    uz_Latn: { title: 'Jönatma yöqoldi', body: '{tracking} jönatmasi yöqolgan deb topildi. Posilka qiymati ({amount} söm) kuryer tölaganidan keyin hisobingizga qaytariladi. Yetkazib beriş xizmati haqi qaytarilmaydi.' },
    ru: { title: 'Посылка утеряна', body: 'Посылка {tracking} признана утерянной. Стоимость посылки ({amount} сум) будет возвращена на ваш счёт после оплаты курьером. Плата за доставку не возвращается.' },
  },
  lost_customer_payment: {
    uz_Cyrl: { title: 'Ҳисобингизга пул қўшилди', body: '{tracking} жўнатмаси бўйича {amount} сўм ҳисобингизга қайтарилди. Қолган: {left} сўм.' },
    uz_Latn: { title: 'Hisobingizga pul qöşildi', body: '{tracking} jönatmasi böyiça {amount} söm hisobingizga qaytarildi. Qolgan: {left} söm.' },
    ru: { title: 'На ваш счёт поступили деньги', body: 'По посылке {tracking} на ваш счёт возвращено {amount} сум. Осталось: {left} сум.' },
  },
  lost_customer_done: {
    uz_Cyrl: { title: 'Посилка қиймати тўлиқ қайтарилди', body: '{tracking} жўнатмаси бўйича посилка қиймати тўлиқ қайтарилди (жами {total} сўм).' },
    uz_Latn: { title: 'Posilka qiymati töliq qaytarildi', body: '{tracking} jönatmasi böyiça posilka qiymati töliq qaytarildi (jami {total} söm).' },
    ru: { title: 'Стоимость посылки возвращена полностью', body: 'По посылке {tracking} стоимость возвращена полностью (всего {total} сум).' },
  },
  lost_courier: {
    uz_Cyrl: { title: 'Жўнатма йўқолган деб белгиланди', body: '{tracking} жўнатмаси сизда йўқолган деб белгиланди. Ҳисобингиздан {taken} сўм ечилди. Қолган қарз: {left} сўм.' },
    uz_Latn: { title: 'Jönatma yöqolgan deb belgilandi', body: '{tracking} jönatmasi sizda yöqolgan deb belgilandi. Hisobingizdan {taken} söm yeçildi. Qolgan qarz: {left} söm.' },
    ru: { title: 'Посылка отмечена как утерянная', body: 'Посылка {tracking} отмечена как утерянная у вас. С вашего счёта списано {taken} сум. Остаток долга: {left} сум.' },
  },

  // ── Мижоз тасдиғи («Олдим» / «Бердим», D2/D7, 2026-10-16). Курьер қадамини мижоз ўз қурилмасида
  // тасдиқлайди (`customer_confirm.js`). Матнлар PROPOSED — эга тасдиқлайди (рус тили ҳам).
  // Мижозга ички атамалар (LEG, зона, settlement…) кўрсатилмайди (45-банд).
  // `{summary}` — маҳсулот ва миқдор, `{amount}` — жами сўм (бўшлиқ билан).
  confirm_restaurant_received: {
    uz_Cyrl: { title: 'Буюртмани олдингизми?', body: 'Курьер буюртмани етказдим деб белгилади. Буюртмани олганингизни тасдиқланг.' },
    uz_Latn: { title: 'Buyurtmani oldingizmi?', body: 'Kuryer buyurtmani yetkazdim deb belgiladi. Buyurtmani olganingizni tasdiqlang.' },
    ru: { title: 'Вы получили заказ?', body: 'Курьер отметил, что доставил заказ. Подтвердите, что вы его получили.' },
  },
  // ── «Етказилмади» мижоз тасдиғи билан (эга, 2026-10-31). Матнлар PROPOSED — эга тасдиқлайди.
  confirm_restaurant_delivery_failed: {
    uz_Cyrl: { title: 'Курьер буюртмани етказа олмадими?', body: 'Курьер «етказиб бўлмади» деб белгилади. Буюртмани олмаган бўлсангиз, тасдиқланг. Олмоқчи бўлсангиз, «Олмоқчиман» тугмасини босинг.' },
    uz_Latn: { title: 'Kuryer buyurtmani yetkaza olmadimi?', body: 'Kuryer «yetkazib bölmadi» deb belgiladi. Buyurtmani olmagan bölsangiz, tasdiqlang. Olmoqçi bölsangiz, «Olmoqçiman» tugmasini bosing.' },
    ru: { title: 'Курьер не смог доставить заказ?', body: 'Курьер отметил, что не смог доставить заказ. Если вы не получили заказ, подтвердите. Если хотите получить его, нажмите «Хочу получить».' },
  },
  restaurant_delivery_failed_decide: {
    uz_Cyrl: { title: 'Буюртма бўйича қарор керак', body: 'Курьер «етказиб бўлмади» деди, мижоз жавоб бермади. Буюртма етказилмадими ёки курьер етказишни давом эттирсинми — ҳал қилинг.' },
    uz_Latn: { title: 'Buyurtma böyiça qaror kerak', body: 'Kuryer «yetkazib bölmadi» dedi, mijoz javob bermadi. Buyurtma yetkazilmadimi yoki kuryer yetkazişni davom ettirsinmi — hal qiling.' },
    ru: { title: 'Нужно решение по заказу', body: 'Курьер сообщил, что не смог доставить заказ, а клиент не ответил. Решите: заказ не доставлен или курьер продолжает доставку.' },
  },
  restaurant_delivery_failed_final: {
    uz_Cyrl: { title: 'Буюртма етказилмади', body: 'Буюртма «етказилмади» деб ёпилди.' },
    uz_Latn: { title: 'Buyurtma yetkazilmadi', body: 'Buyurtma «yetkazilmadi» deb yopildi.' },
    ru: { title: 'Заказ не доставлен', body: 'Заказ закрыт как недоставленный.' },
  },
  courier_delivery_failed_final: {
    uz_Cyrl: { title: 'Буюртма ёпилди', body: '«Етказиб бўлмади» тасдиқланди. Кейинги буюртмага ўтишингиз мумкин.' },
    uz_Latn: { title: 'Buyurtma yopildi', body: '«Yetkazib bölmadi» tasdiqlandi. Keyingi buyurtmaga ötişingiz mumkin.' },
    ru: { title: 'Заказ закрыт', body: 'Отметка «не удалось доставить» подтверждена. Можно переходить к следующему заказу.' },
  },
  customer_delivery_failed_final: {
    uz_Cyrl: { title: 'Буюртма етказилмади', body: 'Курьер буюртмани етказа олмади ва буюртма ёпилди.' },
    uz_Latn: { title: 'Buyurtma yetkazilmadi', body: 'Kuryer buyurtmani yetkaza olmadi va buyurtma yopildi.' },
    ru: { title: 'Заказ не доставлен', body: 'Курьер не смог доставить заказ, заказ закрыт.' },
  },
  courier_delivery_failed_continue: {
    uz_Cyrl: { title: 'Буюртмани етказинг', body: '«Етказиб бўлмади» қабул қилинмади: етказишни давом эттиринг.' },
    uz_Latn: { title: 'Buyurtmani yetkazing', body: '«Yetkazib bölmadi» qabul qilinmadi: yetkazişni davom ettiring.' },
    ru: { title: 'Продолжите доставку', body: 'Отметка «не удалось доставить» не принята: продолжайте доставку.' },
  },
  customer_delivery_failed_continue: {
    uz_Cyrl: { title: 'Буюртма етказилади', body: 'Курьер буюртмангизни етказишни давом эттиради.' },
    uz_Latn: { title: 'Buyurtma yetkaziladi', body: 'Kuryer buyurtmangizni yetkazişni davom ettiradi.' },
    ru: { title: 'Заказ будет доставлен', body: 'Курьер продолжит доставку вашего заказа.' },
  },
  // ── «Етказилмади» — нон/бозор, гилам, сут, йиғиш (эга, 2026-10-31; delivery_failed.js).
  // Матнлар PROPOSED — эга тасдиқлайди. Курьерга якун/давом — юқоридаги умумий калитлар.
  confirm_order_delivery_failed: {
    uz_Cyrl: { title: 'Курьер буюртмани етказа олмадими?', body: 'Курьер «етказиб бўлмади» деб белгилади. Буюртмани олмаган бўлсангиз, тасдиқланг — ҳамёндан тўлаган бўлсангиз, пул қайтади. Олмоқчи бўлсангиз, «Олмоқчиман» тугмасини босинг.' },
    uz_Latn: { title: 'Kuryer buyurtmani yetkaza olmadimi?', body: 'Kuryer «yetkazib bölmadi» deb belgiladi. Buyurtmani olmagan bölsangiz, tasdiqlang — hamyondan tölagan bölsangiz, pul qaytadi. Olmoqçi bölsangiz, «Olmoqçiman» tugmasini bosing.' },
    ru: { title: 'Курьер не смог доставить заказ?', body: 'Курьер отметил, что не смог доставить заказ. Если вы его не получили, подтвердите — оплата с кошелька, если была, вернётся. Если хотите получить заказ, нажмите «Хочу получить».' },
  },
  confirm_carpet_pickup_failed: {
    uz_Cyrl: { title: 'Курьер гиламни ола олмадими?', body: 'Курьер «гиламни олиб бўлмади» деб белгилади. Тўғри бўлса, тасдиқланг — гилам кейинроқ олиб кетилади. Ҳозир бермоқчи бўлсангиз, «Ҳозир бераман» тугмасини босинг.' },
    uz_Latn: { title: 'Kuryer gilamni ola olmadimi?', body: 'Kuryer «gilamni olib bölmadi» deb belgiladi. Töğri bölsa, tasdiqlang — gilam keyinroq olib ketiladi. Hozir bermoqçi bölsangiz, «Hozir beraman» tugmasini bosing.' },
    ru: { title: 'Курьер не смог забрать ковёр?', body: 'Курьер отметил, что не смог забрать ковёр. Если это так, подтвердите — ковёр заберут позже. Если хотите передать его сейчас, нажмите «Передам сейчас».' },
  },
  confirm_carpet_return_failed: {
    uz_Cyrl: { title: 'Курьер гиламни топшира олмадими?', body: 'Курьер «гиламни топшириб бўлмади» деб белгилади. Тўғри бўлса, тасдиқланг — гилам цехга қайтади ва қайта етказилади. Олмоқчи бўлсангиз, «Олмоқчиман» тугмасини босинг.' },
    uz_Latn: { title: 'Kuryer gilamni topşira olmadimi?', body: 'Kuryer «gilamni topşirib bölmadi» deb belgiladi. Töğri bölsa, tasdiqlang — gilam sexga qaytadi va qayta yetkaziladi. Olmoqçi bölsangiz, «Olmoqçiman» tugmasini bosing.' },
    ru: { title: 'Курьер не смог вернуть ковёр?', body: 'Курьер отметил, что не смог передать ковёр. Если это так, подтвердите — ковёр вернётся в цех и будет доставлен повторно. Если хотите получить его, нажмите «Хочу получить».' },
  },
  confirm_agro_pickup_failed: {
    uz_Cyrl: { title: 'Курьер маҳсулотни ола олмадими?', body: 'Курьер «маҳсулотни олиб бўлмади» деб белгилади. Тўғри бўлса, тасдиқланг — маҳсулот кейинроқ олиб кетилади. Ҳозир бермоқчи бўлсангиз, «Ҳозир бераман» тугмасини босинг.' },
    uz_Latn: { title: 'Kuryer mahsulotni ola olmadimi?', body: 'Kuryer «mahsulotni olib bölmadi» deb belgiladi. Töğri bölsa, tasdiqlang — mahsulot keyinroq olib ketiladi. Hozir bermoqçi bölsangiz, «Hozir beraman» tugmasini bosing.' },
    ru: { title: 'Курьер не смог забрать продукцию?', body: 'Курьер отметил, что не смог забрать продукцию. Если это так, подтвердите — её заберут позже. Если хотите передать её сейчас, нажмите «Передам сейчас».' },
  },
  confirm_collection_failed: {
    uz_Cyrl: { title: 'Курьер маҳсулотни ола олмадими?', body: 'Курьер «йиғиб олиш бўлмади» деб белгилади. Тўғри бўлса, тасдиқланг — админ янги вақт белгилайди. Ҳозир бермоқчи бўлсангиз, «Ҳозир бераман» тугмасини босинг.' },
    uz_Latn: { title: 'Kuryer mahsulotni ola olmadimi?', body: 'Kuryer «yiğib oliş bölmadi» deb belgiladi. Töğri bölsa, tasdiqlang — admin yangi vaqt belgilaydi. Hozir bermoqçi bölsangiz, «Hozir beraman» tugmasini bosing.' },
    ru: { title: 'Курьер не смог забрать продукцию?', body: 'Курьер отметил, что сбор не состоялся. Если это так, подтвердите — администратор назначит новое время. Если хотите передать продукцию сейчас, нажмите «Передам сейчас».' },
  },
  delivery_failed_decide: {
    uz_Cyrl: { title: 'Курьер вазифаси бўйича қарор керак', body: 'Курьер вазифани бажара олмаганини белгилади, мижоз жавоб бермади. «Етказилмади» ёки «Давом этсин» — ҳал қилинг.' },
    uz_Latn: { title: 'Kuryer vazifasi böyiça qaror kerak', body: 'Kuryer vazifani bajara olmaganini belgiladi, mijoz javob bermadi. «Yetkazilmadi» yoki «Davom etsin» — hal qiling.' },
    ru: { title: 'Нужно решение по заданию курьера', body: 'Курьер отметил, что не смог выполнить задание, а клиент не ответил. Решите: «Не доставлено» или «Продолжить».' },
  },
  customer_order_delivery_failed_refund: {
    uz_Cyrl: { title: 'Буюртма етказилмади — пул қайтарилди', body: 'Буюртма бекор қилинди. Ҳамёндан тўланган {amount} сўм ҳисобингизга қайтарилди.' },
    uz_Latn: { title: 'Buyurtma yetkazilmadi — pul qaytarildi', body: 'Buyurtma bekor qilindi. Hamyondan tölangan {amount} söm hisobingizga qaytarildi.' },
    ru: { title: 'Заказ не доставлен — деньги возвращены', body: 'Заказ отменён. Оплаченные с кошелька {amount} сум возвращены на ваш счёт.' },
  },
  customer_pickup_failed_final: {
    uz_Cyrl: { title: 'Курьер олиб кета олмади', body: 'Буюртмангиз қайта навбатга қўйилди — курьер қайта келади.' },
    uz_Latn: { title: 'Kuryer olib keta olmadi', body: 'Buyurtmangiz qayta navbatga qöyildi — kuryer qayta keladi.' },
    ru: { title: 'Курьер не смог забрать', body: 'Ваш заказ снова поставлен в очередь — курьер приедет ещё раз.' },
  },
  customer_carpet_return_failed_final: {
    uz_Cyrl: { title: 'Гилам топширилмади', body: 'Гиламингиз цехга қайтарилди ва қайта етказилади.' },
    uz_Latn: { title: 'Gilam topşirilmadi', body: 'Gilamingiz sexga qaytarildi va qayta yetkaziladi.' },
    ru: { title: 'Ковёр не передан', body: 'Ваш ковёр возвращён в цех и будет доставлен повторно.' },
  },
  customer_collection_failed_final: {
    uz_Cyrl: { title: 'Йиғиб олиш бўлмади', body: 'Курьер маҳсулотни ола олмади. Админ янги вақт белгилайди.' },
    uz_Latn: { title: 'Yiğib oliş bölmadi', body: 'Kuryer mahsulotni ola olmadi. Admin yangi vaqt belgilaydi.' },
    ru: { title: 'Сбор не состоялся', body: 'Курьер не смог забрать продукцию. Администратор назначит новое время.' },
  },
  // ── Топшириш (эга, 2026-10-31). Матнлар PROPOSED — эга тасдиқлайди.
  courier_handover_done: {
    uz_Cyrl: { title: 'Буюртма топширилди', body: 'Буюртма бошқа курьерга топширилди. Ҳақингиз масофа улушига қараб ҳисобланади.' },
    uz_Latn: { title: 'Buyurtma topşirildi', body: 'Buyurtma boşqa kuryerga topşirildi. Haqingiz masofa uluşiga qarab hisoblanadi.' },
    ru: { title: 'Заказ передан', body: 'Заказ передан другому курьеру. Ваша оплата рассчитывается по доле пройденного расстояния.' },
  },
  customer_courier_changed: {
    uz_Cyrl: { title: 'Курьер алмашди', body: 'Буюртмангизни энди бошқа курьер етказади.' },
    uz_Latn: { title: 'Kuryer almaşdi', body: 'Buyurtmangizni endi boşqa kuryer yetkazadi.' },
    ru: { title: 'Курьер сменился', body: 'Ваш заказ теперь доставит другой курьер.' },
  },
  courier_return_done: {
    uz_Cyrl: { title: 'Буюртма ресторанга қайтарилди', body: 'Ресторан буюртмани қабул қилди.' },
    uz_Latn: { title: 'Buyurtma restoranga qaytarildi', body: 'Restoran buyurtmani qabul qildi.' },
    ru: { title: 'Заказ возвращён в ресторан', body: 'Ресторан принял заказ.' },
  },
  customer_no_courier_cancel: {
    uz_Cyrl: { title: 'Буюртма бекор қилинди', body: 'Буюртмангиз учун курьер топилмади, буюртма бекор қилинди.' },
    uz_Latn: { title: 'Buyurtma bekor qilindi', body: 'Buyurtmangiz uçun kuryer topilmadi, buyurtma bekor qilindi.' },
    ru: { title: 'Заказ отменён', body: 'Для вашего заказа не нашёлся курьер, заказ отменён.' },
  },
  customer_no_courier_cancel_prepaid: {
    uz_Cyrl: { title: 'Буюртма бекор қилинди', body: 'Буюртмангиз учун курьер топилмади, буюртма бекор қилинди. Олдиндан тўлаган пулингизни қайтариш учун ресторанга хабар берилди.' },
    uz_Latn: { title: 'Buyurtma bekor qilindi', body: 'Buyurtmangiz uçun kuryer topilmadi, buyurtma bekor qilindi. Oldindan tölagan pulingizni qaytariş uçun restoranga xabar berildi.' },
    ru: { title: 'Заказ отменён', body: 'Для вашего заказа не нашёлся курьер, заказ отменён. Ресторан уведомлён о возврате вашей предоплаты.' },
  },
  restaurant_no_courier_cancel: {
    uz_Cyrl: { title: 'Буюртма бекор қилинди', body: 'Қайтарилган буюртмага 30 дақиқада курьер топилмади. AVA ҳақи қайтарилди.' },
    uz_Latn: { title: 'Buyurtma bekor qilindi', body: 'Qaytarilgan buyurtmaga 30 daqiqada kuryer topilmadi. AVA haqi qaytarildi.' },
    ru: { title: 'Заказ отменён', body: 'Для возвращённого заказа за 30 минут не нашёлся курьер. Комиссия AVA возвращена.' },
  },
  restaurant_no_courier_cancel_prepaid: {
    uz_Cyrl: { title: 'Буюртма бекор қилинди — пулни қайтаринг', body: 'Қайтарилган буюртмага 30 дақиқада курьер топилмади. Мижоз олдиндан тўлаган — пулини мижозга қайтаринг. AVA ҳақи қайтарилди.' },
    uz_Latn: { title: 'Buyurtma bekor qilindi — pulni qaytaring', body: 'Qaytarilgan buyurtmaga 30 daqiqada kuryer topilmadi. Mijoz oldindan tölagan — pulini mijozga qaytaring. AVA haqi qaytarildi.' },
    ru: { title: 'Заказ отменён — верните деньги', body: 'Для возвращённого заказа за 30 минут не нашёлся курьер. Клиент внёс предоплату — верните ему деньги. Комиссия AVA возвращена.' },
  },
  confirm_carpet_pickup: {
    uz_Cyrl: { title: 'Гиламни курьерга бердингизми?', body: 'Курьер гиламни олдим деб белгилади. Гиламни курьерга берганингизни тасдиқланг.' },
    uz_Latn: { title: 'Gilamni kuryerga berdingizmi?', body: 'Kuryer gilamni oldim deb belgiladi. Gilamni kuryerga berganingizni tasdiqlang.' },
    ru: { title: 'Вы передали ковёр курьеру?', body: 'Курьер отметил, что забрал ковёр. Подтвердите, что вы передали ковёр курьеру.' },
  },
  confirm_carpet_return: {
    uz_Cyrl: { title: 'Гиламингизни олдингизми?', body: 'Курьер гиламни етказдим деб белгилади. Гиламни қайтиб олганингизни тасдиқланг.' },
    uz_Latn: { title: 'Gilamingizni oldingizmi?', body: 'Kuryer gilamni yetkazdim deb belgiladi. Gilamni qaytib olganingizni tasdiqlang.' },
    ru: { title: 'Вы получили ковёр обратно?', body: 'Курьер отметил, что доставил ковёр. Подтвердите, что вы получили его обратно.' },
  },
  confirm_agro_pickup: {
    uz_Cyrl: { title: 'Маҳсулотни курьерга бердингизми?', body: 'Курьер маҳсулотни олдим деб белгилади. Курьерга берганингизни тасдиқланг.' },
    uz_Latn: { title: 'Mahsulotni kuryerga berdingizmi?', body: 'Kuryer mahsulotni oldim deb belgiladi. Kuryerga berganingizni tasdiqlang.' },
    ru: { title: 'Вы передали продукцию курьеру?', body: 'Курьер отметил, что забрал продукцию. Подтвердите, что вы передали её курьеру.' },
  },
  // ── «Менинг бизнесим» маҳсулот буюртмаси (эга, 2026-11-03; business_orders.js). Матнлар PROPOSED — эга тасдиқлайди.
  // `{amount}`, `{fee}`, `{buyout}` — сўм (бўшлиқ билан), `{min}` — дақиқа, `{km}` — масофа, `{name}` — объект номи.
  business_order_new: {
    uz_Cyrl: { title: 'Янги буюртма', body: '{amount} сўмлик буюртма. {min} дақиқа ичида қабул қилинг.' },
    uz_Latn: { title: 'Yangi buyurtma', body: '{amount} sömlik buyurtma. {min} daqiqa içida qabul qiling.' },
    ru: { title: 'Новый заказ', body: 'Заказ на {amount} сум. Примите его в течение {min} мин.' },
  },
  business_order_cancelled: {
    uz_Cyrl: { title: 'Буюртма бекор қилинди', body: 'Мижоз буюртмани бекор қилди.' },
    uz_Latn: { title: 'Buyurtma bekor qilindi', body: 'Mijoz buyurtmani bekor qildi.' },
    ru: { title: 'Заказ отменён', body: 'Клиент отменил заказ.' },
  },
  business_order_accepted: {
    uz_Cyrl: { title: 'Буюртма қабул қилинди', body: 'Сотувчи буюртмангизни тайёрламоқда. Курьер топилгач хабар берамиз.' },
    uz_Latn: { title: 'Buyurtma qabul qilindi', body: 'Sotuvçi buyurtmangizni tayyorlamoqda. Kuryer topilgaç xabar beramiz.' },
    ru: { title: 'Заказ принят', body: 'Продавец готовит ваш заказ. Сообщим, когда найдётся курьер.' },
  },
  business_order_rejected: {
    uz_Cyrl: { title: 'Буюртма рад этилди', body: 'Сотувчи буюртмани қабул қила олмади.' },
    uz_Latn: { title: 'Buyurtma rad etildi', body: 'Sotuvçi buyurtmani qabul qila olmadi.' },
    ru: { title: 'Заказ отклонён', body: 'Продавец не смог принять заказ.' },
  },
  business_order_cancelled_courier: {
    uz_Cyrl: { title: 'Буюртма бекор бўлди', body: 'Сотувчи буюртмани бекор қилди — уни олиб кетиш шарт эмас.' },
    uz_Latn: { title: 'Buyurtma bekor böldi', body: 'Sotuvçi buyurtmani bekor qildi — uni olib ketiş şart emas.' },
    ru: { title: 'Заказ отменён', body: 'Продавец отменил заказ — забирать его не нужно.' },
  },
  business_order_ready_courier: {
    uz_Cyrl: { title: 'Буюртма тайёр', body: 'Сотувчидан олиб кетишингиз мумкин.' },
    uz_Latn: { title: 'Buyurtma tayyor', body: 'Sotuvçidan olib ketişingiz mumkin.' },
    ru: { title: 'Заказ готов', body: 'Можно забрать у продавца.' },
  },
  business_order_courier_assigned_seller: {
    uz_Cyrl: { title: 'Курьер бириктирилди', body: 'Курьер буюртмани олиб кетишга келмоқда.' },
    uz_Latn: { title: 'Kuryer biriktirildi', body: 'Kuryer buyurtmani olib ketişga kelmoqda.' },
    ru: { title: 'Курьер назначен', body: 'Курьер едет забрать заказ.' },
  },
  business_order_courier_assigned: {
    uz_Cyrl: { title: 'Курьер топилди', body: 'Буюртмангизни курьер етказади.' },
    uz_Latn: { title: 'Kuryer topildi', body: 'Buyurtmangizni kuryer yetkazadi.' },
    ru: { title: 'Курьер найден', body: 'Курьер доставит ваш заказ.' },
  },
  business_order_picked: {
    uz_Cyrl: { title: 'Буюртма йўлда', body: 'Курьер буюртмани сотувчидан олди.' },
    uz_Latn: { title: 'Buyurtma yölda', body: 'Kuryer buyurtmani sotuvçidan oldi.' },
    ru: { title: 'Заказ в пути', body: 'Курьер забрал заказ у продавца.' },
  },
  business_order_delivered: {
    uz_Cyrl: { title: 'Буюртма етказилди', body: 'Харидингиз учун раҳмат!' },
    uz_Latn: { title: 'Buyurtma yetkazildi', body: 'Xaridingiz uçun rahmat!' },
    ru: { title: 'Заказ доставлен', body: 'Спасибо за покупку!' },
  },
  business_order_delivered_seller: {
    uz_Cyrl: { title: 'Буюртма етказилди', body: 'Курьер буюртмани мижозга топширди.' },
    uz_Latn: { title: 'Buyurtma yetkazildi', body: 'Kuryer buyurtmani mijozga topşirdi.' },
    ru: { title: 'Заказ доставлен', body: 'Курьер передал заказ клиенту.' },
  },
  business_order_expired: {
    uz_Cyrl: { title: 'Сотувчи жавоб бермади', body: 'Буюртма қабул қилинмади. Бошқа сотувчини танлаб кўринг.' },
    uz_Latn: { title: 'Sotuvçi javob bermadi', body: 'Buyurtma qabul qilinmadi. Boşqa sotuvçini tanlab köring.' },
    ru: { title: 'Продавец не ответил', body: 'Заказ не был принят. Попробуйте выбрать другого продавца.' },
  },
  business_order_expired_seller: {
    uz_Cyrl: { title: 'Буюртма ўтказиб юборилди', body: 'Буюртма вақтида қабул қилинмагани учун бекор бўлди.' },
    uz_Latn: { title: 'Buyurtma ötkazib yuborildi', body: 'Buyurtma vaqtida qabul qilinmagani uçun bekor böldi.' },
    ru: { title: 'Заказ пропущен', body: 'Заказ отменён, так как не был принят вовремя.' },
  },
  business_courier_offer: {
    uz_Cyrl: { title: 'Янги етказиш буюртмаси', body: '{name} · {km} км · етказиш {fee} сўм · выкуп {buyout} сўм' },
    uz_Latn: { title: 'Yangi yetkaziş buyurtmasi', body: '{name} · {km} km · yetkaziş {fee} söm · vykup {buyout} söm' },
    ru: { title: 'Новый заказ на доставку', body: '{name} · {km} км · доставка {fee} сум · выкуп {buyout} сум' },
  },
  // «Бозорлар» STAGE 11 — катта маиший техника етказиш нархи сўрови (delivery_quotes.js, эга 2026-11-16).
  delivery_quote_request_courier: {
    uz_Cyrl: { title: 'Етказиш нархини сўрашмоқда', body: '{title} · {name} · {km} км. Нархни ёзинг — биринчи жавоб қабул қилинади.' },
    uz_Latn: { title: 'Yetkaziş narxini söraşmoqda', body: '{title} · {name} · {km} km. Narxni yozing — birinçi javob qabul qilinadi.' },
    ru: { title: 'Запрос цены доставки', body: '{title} · {name} · {km} км. Укажите цену — принимается первый ответ.' },
  },
  delivery_quote_answered: {
    uz_Cyrl: { title: 'Етказиш нархи келди', body: '{title}: етказиш {price} сўм. Тасдиқласангиз, буюртма берилади.' },
    uz_Latn: { title: 'Yetkaziş narxi keldi', body: '{title}: yetkaziş {price} söm. Tasdiqlasangiz, buyurtma beriladi.' },
    ru: { title: 'Цена доставки получена', body: '{title}: доставка {price} сум. Подтвердите, чтобы оформить заказ.' },
  },
  confirm_collection_finalize: {
    uz_Cyrl: { title: 'Курьер ёзган миқдорни тасдиқлайсизми?', body: 'Курьер қуйидагини ёзди: {summary}. Жами: {amount} сўм. Тўғри бўлса, тасдиқланг — шундан кейин ҳисоб-китоб амалга ошади.' },
    uz_Latn: { title: 'Kuryer yozgan miqdorni tasdiqlaysizmi?', body: 'Kuryer quyidagini yozdi: {summary}. Jami: {amount} söm. Töğri bölsa, tasdiqlang — şundan keyin hisob-kitob amalga oşadi.' },
    ru: { title: 'Подтверждаете количество, указанное курьером?', body: 'Курьер указал: {summary}. Итого: {amount} сум. Если всё верно, подтвердите — после этого будет произведён расчёт.' },
  },

  // ── Улгуржи: харидор қарзини ҳамёндан тўлади (`payWholesaleBuyerDebt`, эга 2026-11-15, A вариант). Матн PROPOSED.
  ws_debt_paid_buyer: {
    uz_Cyrl: { title: 'Қарз тўланди', body: '{product}: {amount} сўм қарз AVA ҳамёнингиздан тўланди. Қарз ёпилди.' },
    uz_Latn: { title: 'Qarz tölandi', body: '{product}: {amount} söm qarz AVA hamyoningizdan tölandi. Qarz yopildi.' },
    ru: { title: 'Долг оплачен', body: '{product}: долг {amount} сум оплачен из вашего кошелька AVA. Долг закрыт.' },
  },
  ws_debt_paid_admin: {
    uz_Cyrl: { title: 'Улгуржи: харидор қарзини тўлади', body: 'Буюртма {orderId}: харидор {amount} сўм қарзни ҳамёндан тўлади.' },
    uz_Latn: { title: 'Ulgurji: xaridor qarzini töladi', body: 'Buyurtma {orderId}: xaridor {amount} söm qarzni hamyondan töladi.' },
    ru: { title: 'Оптовый рынок: покупатель оплатил долг', body: 'Заказ {orderId}: покупатель оплатил долг {amount} сум из кошелька.' },
  },
};

// AVA дўкони (`orders` type platform, «Оформить заказ») — эга 2026-11-07: мижоз ва сотувчига
// «курьерни кутмоқда», «курьерга топширилди» + курьерни кузатиш ҳаволаси (`onOrderUpdate`).
Object.assign(MESSAGES, {
  platform_order_awaiting_courier: {
    uz_Cyrl: { title: '⏳ Буюртмангиз курьерни кутмоқда', body: 'Буюртма тайёр. Курьер тез орада олиб кетади.' },
    uz_Latn: { title: '⏳ Buyurtmangiz kuryerni kutmoqda', body: 'Buyurtma tayyor. Kuryer tez orada olib ketadi.' },
    ru: { title: '⏳ Ваш заказ ожидает курьера', body: 'Заказ готов. Курьер скоро его заберёт.' },
  },
  platform_order_handed_courier: {
    uz_Cyrl: { title: '🚚 Буюртмангиз курьерга топширилди', body: 'Курьерни кузатиш учун ҳаволага ўтинг.' },
    uz_Latn: { title: '🚚 Buyurtmangiz kuryerga topşirildi', body: 'Kuryerni kuzatiş uçun havolaga öting.' },
    ru: { title: '🚚 Ваш заказ передан курьеру', body: 'Перейдите по ссылке, чтобы отследить курьера.' },
  },
  platform_seller_awaiting_courier: {
    uz_Cyrl: { title: '⏳ Буюртма курьерни кутмоқда', body: '{label} · №{no} · {amount} сўм. Курьер ҳали олмади.' },
    uz_Latn: { title: '⏳ Buyurtma kuryerni kutmoqda', body: '{label} · №{no} · {amount} söm. Kuryer hali olmadi.' },
    ru: { title: '⏳ Заказ ожидает курьера', body: '{label} · №{no} · {amount} сум. Курьер ещё не забрал.' },
  },
  platform_seller_handed_courier: {
    uz_Cyrl: { title: '🚚 Буюртма курьерга топширилди', body: '{label} · №{no}. Курьерни кузатиш учун ҳаволага ўтинг.' },
    uz_Latn: { title: '🚚 Buyurtma kuryerga topşirildi', body: '{label} · №{no}. Kuryerni kuzatiş uçun havolaga öting.' },
    ru: { title: '🚚 Заказ передан курьеру', body: '{label} · №{no}. Перейдите по ссылке, чтобы отследить курьера.' },
  },
  // Ҳудуддаги ОНЛАЙН курьерга «янги буюртма» (эга 2026-11-07: овоз + вибрация, канал `courier_new_order`).
  courier_new_order: {
    uz_Cyrl: { title: '🔔 Янги буюртма', body: '{label} · {amount} сўм{dist}. Курьер панелида олинг.' },
    uz_Latn: { title: '🔔 Yangi buyurtma', body: '{label} · {amount} söm{dist}. Kuryer panelida oling.' },
    ru: { title: '🔔 Новый заказ', body: '{label} · {amount} сум{dist}. Заберите в панели курьера.' },
  },
  // Диспетчер курьер жойини ўқий олмайди (rules `order_courier_live`: фақат админ) — ҳаволасиз.
  platform_seller_handed_courier_nolink: {
    uz_Cyrl: { title: '🚚 Буюртма курьерга топширилди', body: '{label} · №{no}. Курьер йўлда.' },
    uz_Latn: { title: '🚚 Buyurtma kuryerga topşirildi', body: '{label} · №{no}. Kuryer yölda.' },
    ru: { title: '🚚 Заказ передан курьеру', body: '{label} · №{no}. Курьер в пути.' },
  },
});

// ── Кафе-ресторан буюртмаси ва стол брони (restaurant_orders.js, restaurant_bookings.js; эга 2026-11-29:
// «Хабарлар фақат эски лотин ёзувида — тузат»). Аввал ~25 матн эски uz_Latn'да hardcode эди. Матнлар
// маъноси ўзгармади (эски матнлар таржимаси) — `rest_c_delivered`га «баҳоланг» қўшилди (баҳолаш экрани).
// Префикс: `rest_c_` мижоз, `rest_r_` ресторан а'золари, `rest_k_` курьер, `rest_bk_` стол брони.
// `{amount}`/`{fee}` — сўм (бўшлиқ билан), `{min}` — дақиқа, `{when}` — `21.10 19:00`, `{reason}` — сабаб матни.
Object.assign(MESSAGES, {
  rest_r_new_order: {
    uz_Cyrl: { title: '🍽 Янги буюртма', body: '{amount} сўм · {min} дақиқада қабул қилинг' },
    uz_Latn: { title: '🍽 Yangi buyurtma', body: '{amount} söm · {min} daqiqada qabul qiling' },
    ru: { title: '🍽 Новый заказ', body: '{amount} сум · примите за {min} мин' },
  },
  rest_r_new_preorder: {
    uz_Cyrl: { title: '📅 Олдиндан буюртма', body: '{amount} сўм · {when} га · қабул қилинг' },
    uz_Latn: { title: '📅 Oldindan buyurtma', body: '{amount} söm · {when} ga · qabul qiling' },
    ru: { title: '📅 Предзаказ', body: '{amount} сум · на {when} · примите заказ' },
  },
  rest_r_customer_cancelled: {
    uz_Cyrl: { title: 'Буюртма бекор қилинди', body: 'Мижоз буюртмани бекор қилди' },
    uz_Latn: { title: 'Buyurtma bekor qilindi', body: 'Mijoz buyurtmani bekor qildi' },
    ru: { title: 'Заказ отменён', body: 'Клиент отменил заказ' },
  },
  rest_r_admin_cancelled: {
    uz_Cyrl: { title: 'Буюртма бекор қилинди (админ)', body: '{reason}' },
    uz_Latn: { title: 'Buyurtma bekor qilindi (admin)', body: '{reason}' },
    ru: { title: 'Заказ отменён (администратор)', body: '{reason}' },
  },
  rest_c_admin_cancelled: {
    uz_Cyrl: { title: 'Буюртма бекор қилинди', body: '{reason}' },
    uz_Latn: { title: 'Buyurtma bekor qilindi', body: '{reason}' },
    ru: { title: 'Заказ отменён', body: '{reason}' },
  },
  rest_k_admin_cancelled: {
    uz_Cyrl: { title: 'Буюртма бекор бўлди', body: 'Админ буюртмани бекор қилди' },
    uz_Latn: { title: 'Buyurtma bekor böldi', body: 'Admin buyurtmani bekor qildi' },
    ru: { title: 'Заказ отменён', body: 'Администратор отменил заказ' },
  },
  rest_c_accepted: {
    uz_Cyrl: { title: '✅ Буюртма қабул қилинди', body: 'Тайёрланмоқда, ~{min} дақиқа' },
    uz_Latn: { title: '✅ Buyurtma qabul qilindi', body: 'Tayyorlanmoqda, ~{min} daqiqa' },
    ru: { title: '✅ Заказ принят', body: 'Готовится, ~{min} мин' },
  },
  rest_c_preorder_accepted: {
    uz_Cyrl: { title: '✅ Олдиндан буюртма қабул қилинди', body: '{when} га тайёр бўлади' },
    uz_Latn: { title: '✅ Oldindan buyurtma qabul qilindi', body: '{when} ga tayyor böladi' },
    ru: { title: '✅ Предзаказ принят', body: 'Будет готов к {when}' },
  },
  rest_c_rejected: {
    uz_Cyrl: { title: 'Буюртма рад этилди', body: '{reason}' },
    uz_Latn: { title: 'Buyurtma rad etildi', body: '{reason}' },
    ru: { title: 'Заказ отклонён', body: '{reason}' },
  },
  rest_k_restaurant_rejected: {
    uz_Cyrl: { title: 'Буюртма бекор бўлди', body: 'Ресторан буюртмани рад этди' },
    uz_Latn: { title: 'Buyurtma bekor böldi', body: 'Restoran buyurtmani rad etdi' },
    ru: { title: 'Заказ отменён', body: 'Ресторан отклонил заказ' },
  },
  rest_k_ready: {
    uz_Cyrl: { title: '🍽 Буюртма тайёр', body: 'Ресторандан олиб кетишингиз мумкин' },
    uz_Latn: { title: '🍽 Buyurtma tayyor', body: 'Restorandan olib ketişingiz mumkin' },
    ru: { title: '🍽 Заказ готов', body: 'Можно забрать в ресторане' },
  },
  rest_c_ready_pickup: {
    uz_Cyrl: { title: '🍽 Буюртмангиз тайёр', body: 'Олиб кетишингиз мумкин' },
    uz_Latn: { title: '🍽 Buyurtmangiz tayyor', body: 'Olib ketişingiz mumkin' },
    ru: { title: '🍽 Ваш заказ готов', body: 'Можно забирать' },
  },
  rest_c_delivered: {
    uz_Cyrl: { title: '✅ Буюртма етказилди', body: 'Ёқимли иштаҳа! Таомларни баҳолаб қўйинг.' },
    uz_Latn: { title: '✅ Buyurtma yetkazildi', body: 'Yoqimli iştaha! Taomlarni baholab qöying.' },
    ru: { title: '✅ Заказ доставлен', body: 'Приятного аппетита! Оцените блюда.' },
  },
  rest_r_courier_assigned: {
    uz_Cyrl: { title: '🛵 Курьер бириктирилди', body: 'Курьер буюртмани олишга келмоқда' },
    uz_Latn: { title: '🛵 Kuryer biriktirildi', body: 'Kuryer buyurtmani olişga kelmoqda' },
    ru: { title: '🛵 Курьер назначен', body: 'Курьер едет за заказом' },
  },
  rest_c_courier_found: {
    uz_Cyrl: { title: '🛵 Курьер топилди', body: 'Буюртмангизни курьер етказади' },
    uz_Latn: { title: '🛵 Kuryer topildi', body: 'Buyurtmangizni kuryer yetkazadi' },
    ru: { title: '🛵 Курьер найден', body: 'Курьер доставит ваш заказ' },
  },
  rest_c_picked: {
    uz_Cyrl: { title: '🛵 Буюртма йўлда', body: 'Курьер ресторандан олиб чиқди' },
    uz_Latn: { title: '🛵 Buyurtma yölda', body: 'Kuryer restorandan olib çiqdi' },
    ru: { title: '🛵 Заказ в пути', body: 'Курьер забрал заказ из ресторана' },
  },
  rest_c_courier_arrived: {
    uz_Cyrl: { title: '🔔 Курьер етиб келди', body: 'Курьер манзилингизга етиб келди. Илтимос, кутиб олинг.' },
    uz_Latn: { title: '🔔 Kuryer yetib keldi', body: 'Kuryer manzilingizga yetib keldi. Iltimos, kutib oling.' },
    ru: { title: '🔔 Курьер прибыл', body: 'Курьер прибыл по вашему адресу. Пожалуйста, встретьте его.' },
  },
  rest_r_delivery_failed: {
    uz_Cyrl: { title: 'Етказиб бўлмади', body: 'Курьер буюртмани етказа олмади' },
    uz_Latn: { title: 'Yetkazib bölmadi', body: 'Kuryer buyurtmani yetkaza olmadi' },
    ru: { title: 'Доставка не удалась', body: 'Курьер не смог доставить заказ' },
  },
  rest_c_timeout: {
    uz_Cyrl: { title: 'Ресторан жавоб бермади', body: 'Буюртма қабул қилинмади — бошқа ресторанни танланг' },
    uz_Latn: { title: 'Restoran javob bermadi', body: 'Buyurtma qabul qilinmadi — boşqa restoranni tanlang' },
    ru: { title: 'Ресторан не ответил', body: 'Заказ не принят — выберите другой ресторан' },
  },
  // Яқиндаги онлайн курьерга таклиф (FCM, `notifyNearbyCouriers`). `{extra}` — [REST_FRAGMENTS] бўлаклари.
  rest_k_offer: {
    uz_Cyrl: { title: '🍽 Янги ресторан буюртмаси', body: '{name} · {km} км · етказиш {fee} сўм{extra}' },
    uz_Latn: { title: '🍽 Yangi restoran buyurtmasi', body: '{name} · {km} km · yetkaziş {fee} söm{extra}' },
    ru: { title: '🍽 Новый заказ из ресторана', body: '{name} · {km} км · доставка {fee} сум{extra}' },
  },
  rest_k_offer_ready: {
    uz_Cyrl: { title: '🍽 Тайёр буюртма — курьер керак', body: '{name} · {km} км · етказиш {fee} сўм{extra}' },
    uz_Latn: { title: '🍽 Tayyor buyurtma — kuryer kerak', body: '{name} · {km} km · yetkaziş {fee} söm{extra}' },
    ru: { title: '🍽 Заказ готов — нужен курьер', body: '{name} · {km} км · доставка {fee} сум{extra}' },
  },
  // Стол брони (restaurant_bookings.js).
  rest_bk_r_new: {
    uz_Cyrl: { title: '🍽 Янги стол брон сўрови', body: '{guests} киши · {when}' },
    uz_Latn: { title: '🍽 Yangi stol bron sörovi', body: '{guests} kişi · {when}' },
    ru: { title: '🍽 Новый запрос на бронь столика', body: '{guests} чел. · {when}' },
  },
  rest_bk_g_confirmed: {
    uz_Cyrl: { title: '✅ Стол брон қилинди', body: '{name} · {when}' },
    uz_Latn: { title: '✅ Stol bron qilindi', body: '{name} · {when}' },
    ru: { title: '✅ Столик забронирован', body: '{name} · {when}' },
  },
  rest_bk_g_rejected: {
    uz_Cyrl: { title: 'Брон рад этилди', body: '{reason}' },
    uz_Latn: { title: 'Bron rad etildi', body: '{reason}' },
    ru: { title: 'Бронь отклонена', body: '{reason}' },
  },
  rest_bk_g_cancelled: {
    uz_Cyrl: { title: 'Брон бекор қилинди', body: '{name} · {when}' },
    uz_Latn: { title: 'Bron bekor qilindi', body: '{name} · {when}' },
    ru: { title: 'Бронь отменена', body: '{name} · {when}' },
  },
  rest_bk_r_cancelled: {
    uz_Cyrl: { title: 'Брон бекор қилинди', body: '{guests} киши · {when}' },
    uz_Latn: { title: 'Bron bekor qilindi', body: '{guests} kişi · {when}' },
    ru: { title: 'Бронь отменена', body: '{guests} чел. · {when}' },
  },
  rest_bk_g_timeout: {
    uz_Cyrl: { title: 'Ресторан жавоб бермади', body: 'Брон қабул қилинмади — бошқа вақт ёки ресторанни танланг' },
    uz_Latn: { title: 'Restoran javob bermadi', body: 'Bron qabul qilinmadi — boşqa vaqt yoki restoranni tanlang' },
    ru: { title: 'Ресторан не ответил', body: 'Бронь не принята — выберите другое время или ресторан' },
  },
});

// «Бошқа фойдаланувчига push» callable (`sendUserNotification`, user_notifications.js; эга 2026-12-06).
// Матн — иловадаги мавжуд таржималар (assets/lang `pickup_accepted_title` /
// `intercity_pickup_request_body`), аввал клиент юборувчи тилида ўзи ёзарди; энди сервер
// ҚАБУЛ ҚИЛУВЧИ тилида ёзади.
Object.assign(MESSAGES, {
  intercity_pickup_request: {
    uz_Cyrl: { title: 'Ҳайдовчи сўровингизни қабул қилди 🚖', body: 'Олиб кетиш манзилингизни киритинг' },
    uz_Latn: { title: 'Haydovçi sörovingizni qabul qildi 🚖', body: 'Olib ketiş manzilingizni kiriting' },
    ru: { title: 'Водитель принял ваш запрос 🚖', body: 'Укажите адрес посадки' },
  },
});

/**
 * Хабар бўлаклари (сарлавҳасиз): курьер таклифи қўшимчалари, рад/бекор сабаблари, ресторан номи
 * бўлмаганда. Сабаб КОДЛАРИ клиентда ҳам шу маънода таржима қилинади (`restaurants_reject_code_*`).
 */
const REST_FRAGMENTS = Object.freeze({
  // S5 оилавий хабар турлари (концепция §9, C1) — push сарлавҳаси.
  family_type_wedding: { uz_Cyrl: 'Никоҳ тўйи', uz_Latn: 'Nikoh töyi', ru: 'Свадьба' },
  family_type_circumcision: { uz_Cyrl: 'Суннат тўйи', uz_Latn: 'Sunnat töyi', ru: 'Суннат той' },
  family_type_birth: { uz_Cyrl: 'Фарзанд туғилиши', uz_Latn: 'Farzand tuğilişi', ru: 'Рождение ребёнка' },
  family_type_birthday: { uz_Cyrl: 'Туғилган кун', uz_Latn: 'Tuğilgan kun', ru: 'День рождения' },
  family_type_gathering: { uz_Cyrl: 'Оилавий йиғилиш', uz_Latn: 'Oilaviy yiğiliş', ru: 'Семейная встреча' },
  family_type_hajj_umrah: { uz_Cyrl: 'Ҳаж ва умра', uz_Latn: 'Haj va umra', ru: 'Хадж и умра' },
  family_type_condolence: { uz_Cyrl: 'Таъзия хабари', uz_Latn: 'Taʼziya xabari', ru: 'Соболезнование' },
  family_type_album: { uz_Cyrl: 'Фотоальбом', uz_Latn: 'Fotoalbom', ru: 'Фотоальбом' },
  family_type_other: { uz_Cyrl: 'Оилавий хабар', uz_Latn: 'Oilaviy xabar', ru: 'Семейное сообщение' },
  offer_trip: { uz_Cyrl: ' · мижозгача {km} км', uz_Latn: ' · mijozgaça {km} km', ru: ' · до клиента {km} км' },
  offer_buyout: { uz_Cyrl: ' · нақд (выкуп {amount} сўм)', uz_Latn: ' · naqd (vykup {amount} söm)', ru: ' · наличные (выкуп {amount} сум)' },
  restaurant_default: { uz_Cyrl: 'Ресторан', uz_Latn: 'Restoran', ru: 'Ресторан' },
  booking_rejected_default: { uz_Cyrl: 'Ресторан бронни қабул қила олмади', uz_Latn: 'Restoran bronni qabul qila olmadi', ru: 'Ресторан не смог принять бронь' },
  reason_busy: { uz_Cyrl: 'Ресторан ҳозир банд', uz_Latn: 'Restoran hozir band', ru: 'Ресторан сейчас занят' },
  reason_out_of_stock: { uz_Cyrl: 'Таом тугаб қолган', uz_Latn: 'Taom tugab qolgan', ru: 'Блюдо закончилось' },
  reason_closing: { uz_Cyrl: 'Ресторан ёпилмоқда', uz_Latn: 'Restoran yopilmoqda', ru: 'Ресторан закрывается' },
  reason_no_delivery_area: { uz_Cyrl: 'Бу манзилга етказиб бўлмайди', uz_Latn: 'Bu manzilga yetkazib bölmaydi', ru: 'Доставка по этому адресу невозможна' },
  reason_other: { uz_Cyrl: 'Ресторан буюртмани қабул қила олмади', uz_Latn: 'Restoran buyurtmani qabul qila olmadi', ru: 'Ресторан не смог принять заказ' },
  reason_admin_cancelled: { uz_Cyrl: 'Администратор буюртмани бекор қилди', uz_Latn: 'Administrator buyurtmani bekor qildi', ru: 'Администратор отменил заказ' },
});

/** Бўлак матни (номаълум калит — бўш; номаълум тил — `uz_Cyrl`). */
function fragment(key, lang, params = {}) {
  const f = REST_FRAGMENTS[key];
  if (!f) return '';
  return f[normalizeLang(lang)].replace(/\{(\w+)\}/g, (_, k) => (params[k] === undefined ? `{${k}}` : String(params[k])));
}

/** Номаълум/бўш → `uz_Cyrl`. */
function normalizeLang(v) {
  const s = String(v || '');
  return LANGS.includes(s) ? s : DEFAULT_LANG;
}

function render(key, lang, params = {}) {
  const m = MESSAGES[key];
  if (!m) throw new Error(`notif_i18n: unknown key ${key}`);
  const t = m[normalizeLang(lang)];
  const fill = (s) => s.replace(/\{(\w+)\}/g, (_, k) => (params[k] === undefined ? `{${k}}` : String(params[k])));
  return { title: fill(t.title), body: fill(t.body) };
}

/** `users/{999…|9 рақам}` ҳужжатидан тил (бир марта ўқиш; хато — default). */
async function langOfPhone(db, phone) {
  const d = String(phone || '').replace(/\D/g, '');
  const ids = d.length === 9 ? [`998${d}`, d] : [d];
  for (const id of ids) {
    try {
      const s = await db.collection('users').doc(id).get();
      if (s.exists) return normalizeLang((s.data() || {}).appLang);
    } catch (_) { /* default */ }
  }
  return DEFAULT_LANG;
}

/** `langOfPhone`нинг транзакция ичидаги варианти (ёзишдан ОЛДИН чақирилади). */
async function langOfPhoneTx(tx, db, phone) {
  const d = String(phone || '').replace(/\D/g, '');
  const ids = d.length === 9 ? [`998${d}`, d] : [d];
  for (const id of ids) {
    const s = await tx.get(db.collection('users').doc(id));
    if (s.exists) return normalizeLang((s.data() || {}).appLang);
  }
  return DEFAULT_LANG;
}

module.exports = { MESSAGES, LANGS, DEFAULT_LANG, REST_FRAGMENTS, normalizeLang, render, fragment, langOfPhone, langOfPhoneTx };
