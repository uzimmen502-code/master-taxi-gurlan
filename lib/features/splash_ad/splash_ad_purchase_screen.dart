import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/theme/ava_tokens.dart';
import '../../core/widgets/app_launch_splash.dart' show AppLaunchSplash;
import '../../core/utils/formatters.dart';
import '../../repositories/service_config_repository.dart';
import '../../shared/widgets/wallet_topup_ui.dart' show openWalletTopUp;
import '../home/widgets/home_ad_carousel.dart' show HomeBannerAdCard;
import '../tv_market/services/tv_social.dart';
import 'home_banner_image.dart';
import 'home_banner_sources.dart';
import 'splash_ad.dart';
import 'splash_ad_purchase_service.dart';

/// Ҳудуд манбаи (тестда сохтаси): вилоятлар ва вилоят туманлари, фойдаланувчи тилида.
abstract class SplashAreaSource {
  Future<List<({String id, String name})>> regions(String lang);
  Future<List<({String id, String name})>> districts(String regionId, String lang);
}

class GeoSplashAreaSource implements SplashAreaSource {
  GeoSplashAreaSource([ServiceConfigRepository? repo]) : _repo = repo ?? ServiceConfigRepository();
  final ServiceConfigRepository _repo;

  @override
  Future<List<({String id, String name})>> regions(String lang) async =>
      [for (final r in await _repo.fetchRegions()) (id: r.id, name: r.nameFor(lang))];

  @override
  Future<List<({String id, String name})>> districts(String regionId, String lang) async =>
      [for (final d in await _repo.fetchDistricts(regionId)) (id: d.id, name: d.nameFor(lang))];
}

/// Пуллик splash матнлари (3 тил; янги лотин: ö ğ ş ç).
class SplashBuyTexts {
  const SplashBuyTexts._();

  static const Map<String, List<String>> _t = {
    'title': ['Реклама бериш', 'Reklama beriş', 'Разместить рекламу'],
    'myAds': ['Менинг рекламаларим', 'Mening reklamalarim', 'Мои рекламы'],
    'intro': [
      'Илова очилганда {n} сония кўринади. Кўп тўлаганлар кўпроқ кўрсатилади.',
      'Ilova oçilganda {n} soniya körinadi. Köp tölaganlar köproq körsatiladi.',
      'Показывается при запуске приложения: {n} сек. Чем выше оплата, тем чаще показ.',
    ],
    'duration': ['Муддат', 'Muddat', 'Срок'],
    'days': ['{n} кун', '{n} kun', '{n} дн.'],
    'start': ['Бошланиш санаси', 'Boşlaniş sanasi', 'Дата начала'],
    'area': ['Ҳудуд', 'Hudud', 'Регион показа'],
    'district': ['Туман(лар)', 'Tuman(lar)', 'Район(ы)'],
    'region': ['Бутун вилоят', 'Butun viloyat', 'Вся область'],
    'republic': ['Бутун республика', 'Butun respublika', 'Вся республика'],
    'regionPick': ['Вилоят', 'Viloyat', 'Область'],
    'pickDistricts': ['Туманларни танланг (энг кўпи {n})', 'Tumanlarni tanlang (eng köpi {n})', 'Выберите районы (не более {n})'],
    'districtsN': ['{n} туман', '{n} tuman', 'районов: {n}'],
    'imageTitle': ['Расм', 'Rasm', 'Изображение'],
    'image': ['Расм танлаш', 'Rasm tanlaş', 'Выбрать изображение'],
    'imageRemove': ['Расмсиз', 'Rasmsiz', 'Без изображения'],
    'text': ['Матн (ихтиёрий, 140 белги)', 'Matn (ixtiyoriy, 140 belgi)', 'Текст (необязательно, 140 символов)'],
    'link': ['Ҳавола (ихтиёрий, https://…)', 'Havola (ixtiyoriy, https://…)', 'Ссылка (необязательно, https://…)'],
    'perDay': ['Кунлик нарх', 'Kunlik narx', 'Цена за день'],
    'quote': ['Нархни ҳисоблаш', 'Narxni hisoblaş', 'Рассчитать цену'],
    'confirm': ['Тўловни тасдиқланг', 'Tölovni tasdiqlang', 'Подтвердите оплату'],
    'total': ['Жами', 'Jami', 'Итого'],
    'balance': ['Ҳамёнда (асосий баланс)', 'Hamyonda (asosiy balans)', 'В кошельке (основной баланс)'],
    // Эга 2026-11-29 (аудит №4): қайси баланс ишлатилиши аниқ; рағбат бонуси бу ерда сарфланмайди.
    'balanceNote': [
      'Тўлов ҳамённинг асосий балансидан ечилади. Рағбат бонуслари реклама учун ишлатилмайди.',
      'Tölov hamyonning asosiy balansidan yeçiladi. Rağbat bonuslari reklama uçun işlatilmaydi.',
      'Оплата списывается с основного баланса кошелька. Поощрительные бонусы на рекламу не тратятся.',
    ],
    'missing': ['Етишмайди: {n}', 'Yetişmaydi: {n}', 'Не хватает: {n}'],
    'topUp': ['Ҳамённи тўлдириш', 'Hamyonni töldiriş', 'Пополнить кошелёк'],
    'preview': ['Банерда шундай кўринади', 'Bannerda şunday körinadi', 'Так будет выглядеть баннер'],
    'pay': ['Ҳамёндан тўлаш', 'Hamyondan tölaş', 'Оплатить из кошелька'],
    'cancel': ['Бекор', 'Bekor', 'Отмена'],
    'insufficient': [
      'Ҳамёнда маблағ етарли эмас. Ҳамённи тўлдиринг.',
      'Hamyonda mablağ yetarli emas. Hamyonni töldiring.',
      'Недостаточно средств в кошельке. Пополните кошелёк.',
    ],
    'moderation': [
      'Тўловдан кейин реклама модерациядан ўтади. Рад этилса, пул тўлиқ қайтарилади.',
      'Tölovdan keyin reklama moderatsiyadan ötadi. Rad etilsa, pul töliq qaytariladi.',
      'После оплаты реклама проходит модерацию. При отказе деньги возвращаются полностью.',
    ],
    'paid': ['Тўланди. Реклама модерацияда.', 'Tölandi. Reklama moderatsiyada.', 'Оплачено. Реклама на модерации.'],
    'needContent': ['Расм ёки матн киритинг.', 'Rasm yoki matn kiriting.', 'Добавьте изображение или текст.'],
    'needArea': ['Ҳудудни танланг.', 'Hududni tanlang.', 'Выберите регион.'],
    'badLink': ['Ҳавола https:// билан бошлансин.', 'Havola https:// bilan boşlansin.', 'Ссылка должна начинаться с https://.'],
    'uploadFailed': [
      'Расм юкланмади. Қайта уриниб кўринг.',
      'Rasm yuklanmadi. Qayta urinib köring.',
      'Не удалось загрузить изображение. Попробуйте ещё раз.',
    ],
    'error': ['Амал бажарилмади. Қайта уриниб кўринг.', 'Amal bajarilmadi. Qayta urinib köring.', 'Не удалось выполнить. Попробуйте ещё раз.'],
    'notAvailable': [
      'Реклама сотиб олиш ҳозирча мавжуд эмас. Админ билан боғланинг.',
      'Reklama sotib oliş hozirça mavjud emas. Admin bilan boğlaning.',
      'Покупка рекламы пока недоступна. Свяжитесь с админом.',
    ],
    'adminChat': ['Админ билан чат', 'Admin bilan çat', 'Чат с админом'],
    'pending': ['Модерацияда', 'Moderatsiyada', 'На модерации'],
    'active': ['Кўрсатилмоқда', 'Körsatilmoqda', 'Показывается'],
    'scheduled': ['Бошланишини кутмоқда', 'Boşlanişini kutmoqda', 'Ожидает начала'],
    'ended': ['Тугаган', 'Tugagan', 'Завершена'],
    'rejected': ['Рад этилди', 'Rad etildi', 'Отклонена'],
    'impressions': ['Кўрсатишлар', 'Körsatişlar', 'Показы'],
    'refunded': ['Қайтарилди', 'Qaytarildi', 'Возвращено'],
    'reason': ['Сабаб', 'Sabab', 'Причина'],
    'empty': ['Ҳали реклама йўқ.', 'Hali reklama yöq.', 'Пока нет рекламы.'],
    'newAd': ['Янги реклама', 'Yangi reklama', 'Новая реклама'],
    'loadFailed': ['Юклаб бўлмади. Қайта уриниб кўринг.', 'Yuklab bölmadi. Qayta urinib köring.', 'Не удалось загрузить. Попробуйте ещё раз.'],
    'retry': ['Қайта уриниш', 'Qayta uriniş', 'Повторить'],
    // Бош экран тепа банери (эга 2026-11-29) — шу харид оқими, бошқа креатив.
    'tickerTitle': ['Тепа банерга реклама', 'Tepa bannerga reklama', 'Реклама в верхнем баннере'],
    // Эга 2026-11-30: тепа банер — расмли карусел (ҳамён, расм, матн навбат билан; ҳар слайд 4 сония).
    'tickerIntro': [
      'Бош экран энг тепасидаги каруселда навбат билан кўринади (ҳар слайд 4 сония). Кўп тўлаганлар кўпроқ кўрсатилади.',
      'Boş ekran eng tepasidagi karuselda navbat bilan körinadi (har slayd 4 soniya). Köp tölaganlar köproq körsatiladi.',
      'Показывается по очереди в самой верхней карусели главного экрана (каждый слайд 4 секунды). Чем выше оплата, тем чаще показ.',
    ],
    // Бош экран банери (эга 2026-11-29) — шу харид оқими, ўз креативи.
    'bannerTitle': ['Бош экран банери', 'Boş ekran banneri', 'Баннер на главном экране'],
    'bannerIntro': [
      'Бош экрандаги реклама каруселларида айланади. Кўп тўлаганлар кўпроқ кўрсатилади.',
      'Boş ekrandagi reklama karusellarida aylanadi. Köp tölaganlar köproq körsatiladi.',
      'Показывается в рекламных каруселях главного экрана. Чем выше оплата, тем чаще показ.',
    ],
    'bannerImageTitle': ['Банер расми (мажбурий)', 'Banner rasmi (majburiy)', 'Изображение баннера (обязательно)'],
    'bannerImageSpec': [
      '1120×400 px (нисбат 2,8 : 1). Бошқа ўлчамдаги расм марказидан шу нисбатда кесилади. Матн ва логотипни четдан камида 60 px ичкарида жойлаштиринг.',
      '1120×400 px (nisbat 2,8 : 1). Boşqa ölçamdagi rasm markazidan şu nisbatda kesiladi. Matn va logotipni çetdan kamida 60 px içkarida joylaştiring.',
      '1120×400 px (соотношение 2,8 : 1). Изображение другого размера обрезается по центру. Текст и логотип размещайте не ближе 60 px к краю.',
    ],
    'needImage': ['Банер расмини танланг.', 'Banner rasmini tanlang.', 'Выберите изображение баннера.'],
    'cropFailed': ['Расмни очиб бўлмади. Бошқа расм танланг.', 'Rasmni oçib bölmadi. Boşqa rasm tanlang.', 'Не удалось открыть изображение. Выберите другое.'],
    'targetTitle': ['Банер босилганда очилади', 'Banner bosilganda oçiladi', 'При нажатии на баннер открывается'],
    'targetLink': ['Ташқи ҳавола (сайт, Telegram, Instagram)', 'Taşqi havola (sayt, Telegram, Instagram)', 'Внешняя ссылка (сайт, Telegram, Instagram)'],
    'targetNone': [
      'AVA\'да дўконингиз ёки бизнес саҳифангиз топилмади — ташқи ҳавола киритинг.',
      "AVA'da dökoningiz yoki biznes sahifangiz topilmadi — taşqi havola kiriting.",
      'Магазин или страница бизнеса в AVA не найдены — укажите внешнюю ссылку.',
    ],
    'linkHint': ['https://…', 'https://…', 'https://…'],
    'needTarget': ['Банер босилганда нима очилишини танланг.', 'Banner bosilganda nima oçilişini tanlang.', 'Выберите, что откроется при нажатии.'],
    'needLink': ['Ҳавола https:// билан бошлансин.', 'Havola https:// bilan boşlansin.', 'Ссылка должна начинаться с https://.'],
    'videoTitle': ['Видео (ихтиёрий)', 'Video (ixtiyoriy)', 'Видео (необязательно)'],
    'videoNote': [
      'Видео AVAGram\'да оддий реклама бўлиб, банер билан бир хил муддат ва ҳудудда кўринади. Алоҳида пул олинмайди. Банерда «▶ Видео» тугмаси пайдо бўлади.',
      "Video AVAGram'da oddiy reklama bölib, banner bilan bir xil muddat va hududda körinadi. Alohida pul olinmaydi. Bannerda «▶ Video» tugmasi paydo böladi.",
      'Видео показывается в AVAGram как обычная реклама — тот же срок и регион, что у баннера. Отдельная плата не берётся. На баннере появится кнопка «▶ Видео».',
    ],
    'videoAdd': ['Видео танлаш', 'Video tanlaş', 'Выбрать видео'],
    'videoRemove': ['Видеосиз', 'Videosiz', 'Без видео'],
    'videoName': ['Видео сарлавҳаси ({n} белги)', 'Video sarlavhasi ({n} belgi)', 'Заголовок видео ({n} символов)'],
    'videoSocial': [
      'Видеом AVA\'нинг расмий саҳифаларида ({n}) ҳам жойлансин',
      "Videom AVA'ning rasmiy sahifalarida ({n}) ham joylansin",
      'Разместить моё видео и на официальных страницах AVA ({n})',
    ],
    'videoWebOnly': [
      'Видео фақат AVA иловасида (телефонда) қўшилади. Видеоли банер бериш учун иловадан фойдаланинг.',
      'Video faqat AVA ilovasida (telefonda) qöşiladi. Videoli banner beriş uçun ilovadan foydalaning.',
      'Видео добавляется только в приложении AVA (на телефоне). Чтобы разместить баннер с видео, воспользуйтесь приложением.',
    ],
    'needVideoTitle': ['Видео сарлавҳасини ёзинг.', 'Video sarlavhasini yozing.', 'Введите заголовок видео.'],
    'videoUploadFailed': ['Видео юкланмади. Қайта уриниб кўринг.', 'Video yuklanmadi. Qayta urinib köring.', 'Не удалось загрузить видео. Попробуйте ещё раз.'],
    'targetFailed': ['Дўкон ҳаволасини олиб бўлмади. Қайта уриниб кўринг.', 'Dökon havolasini olib bölmadi. Qayta urinib köring.', 'Не удалось получить ссылку на магазин. Попробуйте ещё раз.'],
    // Ягона жой (эга 2026-12-01: «фақат битта реклама», «фақат бутун республикага сотилсин, бу ҳақда хабар берилсин»).
    'oneTitle': ['Илова очилганда реклама', 'Ilova oçilganda reklama', 'Реклама при запуске приложения'],
    'heroTitle': ['Рекламангизни ҳар бир очилишда кўрсатамиз', 'Reklamangizni har bir oçilişda körsatamiz', 'Покажем вашу рекламу при каждом запуске'],
    'heroSub': [
      'AVA иловаси очилганда биринчи бўлиб {n} сония кўринади.',
      'AVA ilovasi oçilganda birinçi bölib {n} soniya körinadi.',
      'При запуске приложения AVA она показывается первой — {n} сек.',
    ],
    'stepOne': ['Бир кунда — фақат битта реклама', 'Bir kunda — faqat bitta reklama', 'Один день — только одна реклама'],
    'stepOneSub': [
      'Танланган кунларда илова очилганда фақат сизнинг рекламангиз чиқади.',
      'Tanlangan kunlarda ilova oçilganda faqat sizning reklamangiz çiqadi.',
      'В выбранные дни при запуске приложения показывается только ваша реклама.',
    ],
    'stepRepublic': ['Бутун республика бўйлаб', 'Butun respublika böylab', 'По всей республике'],
    'republicOnly': [
      'Бу жой фақат бутун республикага сотилади — реклама барча вилоят ва туманларда кўринади.',
      'Bu joy faqat butun respublikaga sotiladi — reklama barça viloyat va tumanlarda körinadi.',
      'Это место продаётся только на всю республику — реклама видна во всех областях и районах.',
    ],
    'stepDays': ['Муддат — 1, 3, 5 ёки 7 кун', 'Muddat — 1, 3, 5 yoki 7 kun', 'Срок — 1, 3, 5 или 7 дней'],
    'stepDaysSub': [
      'Банд кунлар календарда белгиланган, энг яқин бўш кунлар таклиф қилинади.',
      'Band kunlar kalendarda belgilangan, eng yaqin böş kunlar taklif qilinadi.',
      'Занятые дни отмечены в календаре, предлагаются ближайшие свободные дни.',
    ],
    'stepModeration': ['Модерация ва кафолат', 'Moderatsiya va kafolat', 'Модерация и гарантия'],
    'stepWallet': ['Тўлов ҳамёндан', 'Tölov hamyondan', 'Оплата из кошелька'],
    'otherPlaces': ['Бошқа реклама жойлари ›', 'Boşqa reklama joylari ›', 'Другие места для рекламы ›'],
    'freeNearest': ['Энг яқин бўш кунлар: {n}', 'Eng yaqin böş kunlar: {n}', 'Ближайшие свободные дни: {n}'],
    'useFree': ['Шу кунларни танлаш', 'Şu kunlarni tanlaş', 'Выбрать эти дни'],
    'rangeBusy': ['Танланган кунларда жой банд.', 'Tanlangan kunlarda joy band.', 'В выбранные дни место занято.'],
    'noFree': ['Яқин {n} кун ичида бўш кунлар йўқ.', 'Yaqin {n} kun içida böş kunlar yöq.', 'В ближайшие {n} дней свободных дней нет.'],
    'scheduleTitle': ['Танланган кунлар банд', 'Tanlangan kunlar band', 'Выбранные дни заняты'],
    'scheduleBody': [
      'Рекламангиз чиқариш жадвали: {n}. Шу кунларга ўтказайликми? Пул ҳали ечилмаган.',
      'Reklamangiz çiqariş jadvali: {n}. Şu kunlarga ötkazaylikmi? Pul hali yeçilmagan.',
      'График показа вашей рекламы: {n}. Перенести на эти дни? Деньги ещё не списаны.',
    ],
    'scheduleAccept': ['Шу кунларга ўтказиш', 'Şu kunlarga ötkaziş', 'Перенести на эти дни'],
    'secShort': ['{n} с', '{n} s', '{n} с'],
    // Эга 2026-12-01 («б) вариант»): реклама тизим белгилаган вақтда чиқади, модерация параллел.
    'moderationOne': [
      'Реклама белгиланган кунларда ўз вақтида чиқади, модерация параллел ўтади. Рад этилса, реклама олиб ташланади ва пул тўлиқ қайтарилади.',
      'Reklama belgilangan kunlarda öz vaqtida çiqadi, moderatsiya parallel ötadi. Rad etilsa, reklama olib taşlanadi va pul töliq qaytariladi.',
      'Реклама выходит в выбранные дни вовремя, модерация идёт параллельно. При отказе реклама снимается, деньги возвращаются полностью.',
    ],
    'paidOne': [
      'Тўланди. Реклама белгиланган кунларда чиқади.',
      'Tölandi. Reklama belgilangan kunlarda çiqadi.',
      'Оплачено. Реклама выйдет в выбранные дни.',
    ],
  };

  static String of(String key, String lang, {Object? n}) {
    final v = _t[key]!;
    final s = v[lang == 'uz_Latn' ? 1 : lang == 'ru' ? 2 : 0];
    return n == null ? s : s.replaceAll('{n}', '$n');
  }
}

/// Тасдиқлаш ойнасидаги танлов.
enum _Choice { pay, cancel, topUp }

String _dayKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// `YYYY-MM-DD` → `DD.MM.YYYY`.
String _fmtDay(String k) {
  final p = k.split('-');
  return p.length == 3 ? '${p[2]}.${p[1]}.${p[0]}' : k;
}

String _fmtRange(SplashSlotRange r) =>
    r.startDay == r.endDay ? _fmtDay(r.startDay) : '${_fmtDay(r.startDay)} – ${_fmtDay(r.endDay)}';

DateTime _parseDay(String s) {
  final p = s.split('-').map(int.tryParse).toList();
  if (p.length == 3 && p.every((x) => x != null)) return DateTime(p[0]!, p[1]!, p[2]!);
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

/// «Реклама бериш» — пуллик splash харид оқими (эга 2026-11-28): муддат → сана → ҳудуд → креатив →
/// сервер нархи → ҳамёндан тўлов → модерация.
class SplashAdPurchaseScreen extends StatefulWidget {
  const SplashAdPurchaseScreen({
    super.key,
    required this.ownerPhone,
    this.service,
    this.areas,
    this.initialRegionId = '',
    this.initialDistrictId = '',
    this.pickImage,
    this.onAdminChat,
    this.myAdsBuilder,
    this.placement = AdPlacementIds.splash,
    this.onTopUp,
    this.bannerTargets,
    this.bannerVideo,
    this.cropBannerImage,
    this.onOtherPlacements,
  });

  /// Ягона жой тушунтиришидаги «Бошқа реклама жойлари ›» (эга 2026-12-01); `null` — ҳавола йўқ
  /// (масалан, «Реклама бериш» марказининг ўзидан очилганда).
  final VoidCallback? onOtherPlacements;
  static const otherPlacesKey = Key('splash-buy-other-places');
  static const introKey = Key('splash-buy-one-intro');
  static const republicOnlyKey = Key('splash-buy-republic-only');
  static const freeNearestKey = Key('splash-buy-free-nearest');
  static const scheduleAcceptKey = Key('splash-buy-schedule-accept');

  /// Бош экран банери (эга 2026-11-29): рекламачининг AVA ичидаги дўкони/бизнеси; бўш — Firestore + `getMyShopLink`.
  final HomeBannerTargets? bannerTargets;

  /// Бош экран банери видеоси (танлаш/юклаш); бўш — AVAGram юклаш йўли.
  final HomeBannerVideoSource? bannerVideo;

  /// Расмни 1120×400 га кесиш (тестда алмаштирилади); бўш — [cropHomeBannerImage].
  final Future<Uint8List?> Function(Uint8List source)? cropBannerImage;

  bool get isBanner => placement == AdPlacementIds.homeBanner;

  static const myAdsKey = Key('splash-buy-my-ads');
  static const videoConsentKey = Key('splash-buy-video-consent');
  static const videoWebNoteKey = Key('splash-buy-video-web-note');
  static const bannerPreviewKey = Key('splash-buy-banner-preview');
  static const bannerLinkKey = Key('splash-buy-banner-link');
  static const videoTitleKey = Key('splash-buy-video-title');
  static Key targetKey(String k) => Key('splash-buy-target-$k');

  /// Пул етмаганда «Ҳамённи тўлдириш» (эга 2026-11-29): етишмаётган сумма билан. Берилмаса — мавжуд ягона йўл
  /// `openWalletTopUp` (ҳамён экрани, сумма олдиндан ёзилган).
  final void Function(BuildContext context, int missing)? onTopUp;

  static const topUpKey = Key('splash-buy-topup');

  /// [AdPlacementIds] (эга 2026-11-29): `home_top_ticker` — шу оқим; эга 2026-11-30 дан креативи бош экран банериники
  /// (расм, дўкон/бизнес ёки ҳавола, ихтиёрий видео).
  final String placement;
  bool get isTicker => placement == AdPlacementIds.homeTopTicker;

  /// Канон телефон (998…) — расм `ads/{телефон}/` га юкланади.
  final String ownerPhone;
  final SplashAdPurchaseService? service;
  final SplashAreaSource? areas;
  final String initialRegionId;
  final String initialDistrictId;
  final Future<XFile?> Function()? pickImage;

  /// Харид ёпиқ бўлса — мавжуд «Админ билан чат» йўли.
  final VoidCallback? onAdminChat;
  final WidgetBuilder? myAdsBuilder;

  static const quoteKey = Key('splash-buy-quote');
  static const payKey = Key('splash-buy-pay');
  static const textKey = Key('splash-buy-text');
  static const creativeSpecKey = Key('splash-buy-creative-spec');

  @override
  State<SplashAdPurchaseScreen> createState() => _SplashAdPurchaseScreenState();
}

class _SplashAdPurchaseScreenState extends State<SplashAdPurchaseScreen> {
  late final SplashAdPurchaseService _svc = widget.service ?? SplashAdPurchaseService();
  late final SplashAreaSource _areas = widget.areas ?? GeoSplashAreaSource();

  /// Экран сессиясида БИТТА — тармоқ узилиб қайта юборилса, сервер қайта ечмайди.
  final String _clientRequestId = const Uuid().v4().replaceAll('-', '');
  final _text = TextEditingController();
  final _link = TextEditingController();
  final _videoTitle = TextEditingController();
  /// Тепа банер — фақат сарлавҳа/кириш матни учун; креатив [_banner] билан бир хил.
  bool get _ticker => widget.isTicker;

  /// Расмли банер креативи (расм 1120×400, дўкон/бизнес ёки ҳавола, ихтиёрий видео): бош экран каруселлари ва
  /// эга 2026-11-30 дан тепа банер ҳам («тенглаштир»).
  bool get _banner => widget.isBanner || widget.isTicker;

  // Бош экран банери.
  late final HomeBannerTargets _targetsSrc = widget.bannerTargets ?? FirestoreHomeBannerTargets();
  late final HomeBannerVideoSource _videoSrc = widget.bannerVideo ?? DefaultHomeBannerVideoSource();
  List<HomeBannerTarget> _targets = const [];

  /// Танланган: [HomeBannerTarget.key] ёки `link`; бўш — ҳали танланмаган.
  String _target = '';
  String _publicId = '';
  String _publicIdFor = '';
  PickedBannerVideo? _video;
  HomeBannerVideo? _uploadedVideo;
  double? _videoProgress;

  /// Видео AVA'нинг расмий тармоқларига ҳам чиқсинми (эга 2026-11-29: рекламачи розилиги; сукут — йўқ).
  bool _videoSocial = false;

  SplashAdPurchaseInfo? _info;
  bool _loadFailed = false;
  bool _busy = false;
  int _days = 1;
  DateTime _start = DateTime.now();
  String _level = 'district';
  late String _regionId = widget.initialRegionId;
  final Set<String> _districts = {};
  List<({String id, String name})> _regions = const [];
  final Map<String, List<({String id, String name})>> _districtsByRegion = {};
  XFile? _image;
  Uint8List? _imageBytes;
  String _uploadedUrl = '';

  String get _lang => context.contentLang;
  String _t(String k, {Object? n}) => SplashBuyTexts.of(k, _lang, n: n);

  @override
  void initState() {
    super.initState();
    if (widget.initialDistrictId.isNotEmpty) _districts.add(widget.initialDistrictId);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _text.dispose();
    _link.dispose();
    _videoTitle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadFailed = false);
    try {
      final info = await _svc.getInfo(placement: widget.placement);
      if (!mounted) return;
      setState(() {
        _info = info;
        _days = info.durations.isNotEmpty ? info.durations.first : 1;
        if (info.today.isNotEmpty) _start = _parseDay(info.today);
        if (!info.areaLevels.contains(_level)) _level = info.areaLevels.first;
        _moveToFreeIfBusy(info);
      });
      if (!info.available) return;
      if (_banner) {
        final targets = await _targetsSrc.mine(widget.ownerPhone);
        if (!mounted) return;
        setState(() {
          _targets = targets;
          // Битта саҳифа бўлса — олдиндан танланган; ҳеч бири бўлмаса — ҳавола.
          _target = targets.length == 1 ? targets.first.key : (targets.isEmpty ? 'link' : '');
        });
      }
      final regions = await _areas.regions(_lang);
      if (!mounted) return;
      setState(() => _regions = regions);
      if (_regionId.isNotEmpty) await _ensureDistricts(_regionId);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  /// Ягона жой: танланган давр банд бўлса — шу муддатнинг энг яқин бўш даврига (бўлса).
  void _moveToFreeIfBusy(SplashAdPurchaseInfo info) {
    if (!info.exclusive || info.rangeFree(_dayKey(_start), _days)) return;
    final r = info.suggestions[_days];
    if (r != null) _start = _parseDay(r.startDay);
  }

  /// Банд кунга харид (`SLOT_TAKEN`) ёки банд нарх сўрови: сервер таклиф қилган жадвални кўрсатади; рози бўлса —
  /// бошланиш санаси шу даврга ўтади (пул ҳали ечилмаган). Таклиф йўқ — хабар.
  Future<bool> _acceptSchedule(SplashSlotRange? r) async {
    if (r == null) {
      _snack(_t('noFree', n: _info?.maxStartAheadDays ?? 60));
      return false;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(_t('scheduleTitle')),
        content: Text(_t('scheduleBody', n: _fmtRange(r))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(_t('cancel'))),
          FilledButton(
            key: SplashAdPurchaseScreen.scheduleAcceptKey,
            onPressed: () => Navigator.pop(c, true),
            child: Text(_t('scheduleAccept')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return false;
    setState(() => _start = _parseDay(r.startDay));
    return true;
  }

  Future<void> _ensureDistricts(String regionId) async {
    if (regionId.isEmpty || _districtsByRegion.containsKey(regionId)) return;
    try {
      final list = await _areas.districts(regionId, _lang);
      if (mounted) setState(() => _districtsByRegion[regionId] = list);
    } catch (_) {}
  }

  Future<void> _pick() async {
    final f = widget.pickImage != null
        ? await widget.pickImage!()
        : await ImagePicker().pickImage(
            source: ImageSource.gallery, maxWidth: _banner ? 2240 : 1440, imageQuality: _banner ? 90 : 80);
    if (f == null) return;
    var bytes = await f.readAsBytes();
    if (_banner) {
      // Эга 2026-11-29: банер 1120×400 (2,8 : 1) — марказидан кесилади, намунада айнан шундай кўринади.
      final cropped = await (widget.cropBannerImage ?? cropHomeBannerImage)(bytes);
      if (!mounted) return;
      if (cropped == null) {
        _snack(_t('cropFailed'));
        return;
      }
      bytes = cropped;
    }
    if (!mounted) return;
    setState(() {
      _image = f;
      _imageBytes = bytes;
      _uploadedUrl = '';
    });
  }

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  /// Клиент текшируви — фақат UX учун (сервер барибир текширади).
  String? _validate() {
    if (_banner) {
      if (_imageBytes == null) return _t('needImage');
      if (_target.isEmpty) return _t('needTarget');
      if (_target == 'link' && !_link.text.trim().startsWith('https://')) return _t('needLink');
      if (_video != null && _videoTitle.text.trim().isEmpty) return _t('needVideoTitle');
    } else if (_image == null && _text.text.trim().isEmpty) {
      return _t('needContent');
    }
    if (_level == 'district' && _districts.isEmpty) return _t('needArea');
    if (_level == 'region' && _regionId.isEmpty) return _t('needArea');
    final link = _link.text.trim();
    if (link.isNotEmpty && !link.startsWith('https://')) return _t('badLink');
    return null;
  }

  Future<SplashAdPurchaseRequest?> _request() async {
    if (_image != null && _uploadedUrl.isEmpty) {
      try {
        // Банер — кесилган байтлар (1120×400); бошқалари — асл расм.
        _uploadedUrl = _banner
            ? await _svc.uploadImageBytes(ownerPhone: widget.ownerPhone, bytes: _imageBytes!)
            : await _svc.uploadImage(ownerPhone: widget.ownerPhone, image: _image!);
      } catch (_) {
        _snack(_t('uploadFailed'));
        return null;
      }
    }
    if (_banner) return _bannerRequest();
    return SplashAdPurchaseRequest(
      clientRequestId: _clientRequestId,
      days: _days,
      startDay: _dayKey(_start),
      areaLevel: _level,
      districts: _districts.toList()..sort(),
      regionId: _regionId,
      imageUrl: _image == null ? '' : _uploadedUrl,
      text: _text.text.trim(),
      linkUrl: _link.text.trim(),
      placement: widget.placement,
    );
  }

  /// Бош экран банери сўрови: дўкон/бизнес ҳаволаси (бир марта олинади) ва ихтиёрий видео (бир марта юкланади —
  /// нарх ўзгариб қайта сўралса ҳам қайта юкланмайди).
  Future<SplashAdPurchaseRequest?> _bannerRequest() async {
    var publicId = '';
    if (_target != 'link') {
      final t = _targets.where((x) => x.key == _target).firstOrNull;
      if (t == null) {
        _snack(_t('needTarget'));
        return null;
      }
      if (_publicIdFor != t.key || _publicId.isEmpty) {
        try {
          _publicId = await _targetsSrc.publicIdFor(t);
          _publicIdFor = t.key;
        } catch (_) {
          _publicId = '';
        }
        if (_publicId.isEmpty) {
          _snack(_t('targetFailed'));
          return null;
        }
      }
      publicId = _publicId;
    }
    HomeBannerVideo? video;
    final picked = _video;
    if (picked != null) {
      if (_uploadedVideo == null) {
        try {
          setState(() => _videoProgress = 0);
          final up = await _videoSrc.upload(widget.ownerPhone, picked,
              onProgress: (p) => mounted ? setState(() => _videoProgress = p) : null);
          _uploadedVideo = HomeBannerVideo(videoUrl: up.videoUrl, posterUrl: up.posterUrl, title: '', ownerName: up.ownerName);
        } catch (_) {
          _snack(_t('videoUploadFailed'));
          return null;
        } finally {
          if (mounted) setState(() => _videoProgress = null);
        }
      }
      final u = _uploadedVideo!;
      video = HomeBannerVideo(
        videoUrl: u.videoUrl,
        posterUrl: u.posterUrl,
        title: _videoTitle.text.trim(),
        ownerName: u.ownerName,
        socialConsent: _videoSocial,
      );
    }
    return SplashAdPurchaseRequest(
      clientRequestId: _clientRequestId,
      days: _days,
      startDay: _dayKey(_start),
      areaLevel: _level,
      districts: _districts.toList()..sort(),
      regionId: _regionId,
      imageUrl: _uploadedUrl,
      linkUrl: _target == 'link' ? _link.text.trim() : '',
      placement: widget.placement,
      publicId: publicId,
      video: video,
    );
  }

  Future<void> _quoteAndPay() async {
    final err = _validate();
    if (err != null) {
      _snack(err);
      return;
    }
    setState(() => _busy = true);
    try {
      var req = await _request();
      if (req == null) return;
      var q = await _svc.quote(req);
      while (mounted) {
        setState(() => _busy = false); // диалог орқасида айланувчи белги йўқ
        // Ягона жой: танланган кунлар банд — жадвал таклифи, рози бўлса янги кунлар билан қайта ҳисоб.
        if (q.slotFree == false) {
          if (!await _acceptSchedule(q.proposal)) return;
          req = await _request();
          if (req == null || !mounted) return;
          setState(() => _busy = true);
          q = await _svc.quote(req);
          continue;
        }
        final choice = await _confirm(q);
        if (!mounted) return;
        if (choice == _Choice.topUp) {
          final missing = q.amount - q.balance;
          if (widget.onTopUp != null) {
            widget.onTopUp!(context, missing);
          } else {
            await openWalletTopUp(Navigator.of(context), suggestedAmount: missing > 0 ? missing : null);
          }
          return;
        }
        if (choice != _Choice.pay) return;
        setState(() => _busy = true);
        try {
          await _svc.purchase(req!, expectedAmount: q.amount);
          if (!mounted) return;
          _snack(_t((_info?.exclusive ?? false) ? 'paidOne' : 'paid'));
          await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
            builder: widget.myAdsBuilder ?? (_) => MySplashAdsScreen(service: _svc),
          ));
          return;
        } on SplashAdPurchaseError catch (e) {
          if (e.code == 'SLOT_TAKEN') {
            // Бошқа рекламачи шу пайтда олиб қўйди (пул ечилмаган) — унга ҳам жадвал таклиф қилинади.
            setState(() => _busy = false);
            if (!await _acceptSchedule(e.proposal)) return;
            req = await _request();
            if (req == null || !mounted) return;
            setState(() => _busy = true);
            q = await _svc.quote(req);
            continue;
          }
          if (e.code != 'PRICE_CHANGED') rethrow;
          q = await _svc.quote(req!); // нарх ўзгарди — янги нархни қайта кўрсатиш
        }
      }
    } on SplashAdPurchaseError catch (e) {
      if (mounted) _snack(e.messageFor(_lang, _t('error')));
    } catch (_) {
      if (mounted) _snack(_t('error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<_Choice?> _confirm(SplashAdQuote q) => showDialog<_Choice>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(_t('confirm')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${_t('perDay')}: ${formatMoney(q.pricePerDay)} × ${_t('days', n: _days)}'),
            const SizedBox(height: 6),
            Text('${_t('total')}: ${formatMoney(q.amount)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
            Text('${_t('balance')}: ${formatMoney(q.balance)}'),
            const SizedBox(height: 4),
            Text(_t('balanceNote'), style: TextStyle(fontSize: 12, color: Theme.of(c).hintColor)),
            const SizedBox(height: 10),
            if (!q.sufficient) ...[
              Text(_t('insufficient'), style: TextStyle(color: Theme.of(c).colorScheme.error)),
              Text(_t('missing', n: formatMoney(q.amount - q.balance)),
                  style: TextStyle(color: Theme.of(c).colorScheme.error, fontWeight: FontWeight.w700)),
            ] else
              Text(_t((_info?.exclusive ?? false) ? 'moderationOne' : 'moderation'), style: const TextStyle(fontSize: 12)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, _Choice.cancel), child: Text(_t('cancel'))),
            if (!q.sufficient)
              FilledButton(
                key: SplashAdPurchaseScreen.topUpKey,
                onPressed: () => Navigator.pop(c, _Choice.topUp),
                child: Text(_t('topUp')),
              )
            else
              FilledButton(
                key: SplashAdPurchaseScreen.payKey,
                onPressed: () => Navigator.pop(c, _Choice.pay),
                child: Text(_t('pay')),
              ),
          ],
        ),
      );

  Future<void> _pickDate() async {
    final info = _info!;
    final first = info.today.isNotEmpty ? _parseDay(info.today) : DateTime.now();
    bool selectable(DateTime d) => info.rangeFree(_dayKey(d), _days);
    final last = first.add(Duration(days: info.maxStartAheadDays));
    var initial = _start;
    if (!selectable(initial)) {
      final r = info.suggestions[_days];
      initial = r != null ? _parseDay(r.startDay) : initial;
    }
    final usePredicate = info.exclusive && selectable(initial);
    final d = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      selectableDayPredicate: usePredicate ? selectable : null,
    );
    if (d != null) setState(() => _start = d);
  }

  Widget _section(String title, Widget child) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          child,
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return Scaffold(
      appBar: AppBar(
        title: Text(_t(_ticker ? 'tickerTitle' : _banner ? 'bannerTitle' : (info?.exclusive ?? false) ? 'oneTitle' : 'title')),
        // Эга 2026-11-29 («тузат»): 360 px да «Менинг рекламаларим» матни сарлавҳани кесарди («Бош экран бан…») —
        // энди белги-тугма (номи — подсказка ва экран ўқувчи учун), сарлавҳа тўлиқ кўринади.
        actions: [
          IconButton(
            key: SplashAdPurchaseScreen.myAdsKey,
            tooltip: _t('myAds'),
            icon: const Icon(Icons.campaign_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: widget.myAdsBuilder ?? (_) => MySplashAdsScreen(service: _svc),
            )),
          ),
        ],
      ),
      body: info == null
          ? Center(
              child: _loadFailed
                  ? Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_t('loadFailed')),
                      TextButton(onPressed: _load, child: Text(_t('retry'))),
                    ])
                  : const CircularProgressIndicator(),
            )
          : !info.available
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_t('notAvailable'), textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      if (widget.onAdminChat != null)
                        FilledButton.icon(
                          onPressed: widget.onAdminChat,
                          icon: const Icon(Icons.chat_outlined),
                          label: Text(_t('adminChat')),
                        ),
                    ]),
                  ),
                )
              : _form(info),
    );
  }

  /// Битта танлов қатори (дўкон / бизнес / ташқи ҳавола) — танлангани белгиланади.
  Widget _targetTile(String key, IconData icon, String title) {
    final on = _target == key;
    return ListTile(
      key: SplashAdPurchaseScreen.targetKey(key),
      contentPadding: EdgeInsets.zero,
      dense: true,
      selected: on,
      leading: Icon(icon),
      title: Text(title),
      trailing: Icon(on ? Icons.radio_button_checked : Icons.radio_button_unchecked),
      onTap: _busy ? null : () => setState(() => _target = key),
    );
  }

  /// Бош экран банери креативи: расм (1120×400, намуна — бош экрандаги картанинг ўзи), босилганда нима очилиши,
  /// ихтиёрий видео.
  List<Widget> _bannerCreative() {
    final hint = Theme.of(context).hintColor;
    final bytes = _imageBytes;
    return [
      _section(
        _t('bannerImageTitle'),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_t('bannerImageSpec'), key: SplashAdPurchaseScreen.creativeSpecKey, style: TextStyle(fontSize: 12, color: hint)),
          const SizedBox(height: 8),
          if (bytes != null) ...[
            Text(_t('preview'), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            AspectRatio(
              key: SplashAdPurchaseScreen.bannerPreviewKey,
              aspectRatio: kHomeBannerImageAspect,
              child: HomeBannerAdCard(image: MemoryImage(bytes), hasVideo: _video != null),
            ),
            const SizedBox(height: 8),
          ],
          OutlinedButton.icon(
            onPressed: _busy ? null : _pick,
            icon: const Icon(Icons.image_outlined),
            label: Text(_t('image')),
          ),
        ]),
      ),
      _section(
        _t('targetTitle'),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_targets.isEmpty) Text(_t('targetNone'), style: TextStyle(fontSize: 12, color: hint)),
          for (final t in _targets)
            _targetTile(t.key, t.isShop ? Icons.storefront_outlined : Icons.business_outlined, t.name),
          if (_targets.isNotEmpty) _targetTile('link', Icons.link, _t('targetLink')),
          if (_target == 'link')
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: TextField(
                key: SplashAdPurchaseScreen.bannerLinkKey,
                controller: _link,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: _t('targetLink'),
                  hintText: _t('linkHint'),
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
        ]),
      ),
      // Эга 2026-11-29: вебда видео юклаб бўлмайди — фойдаланувчига айтилади (тугма ўрнида изоҳ).
      if (!_videoSrc.supported)
        _section(
          _t('videoTitle'),
          Text(_t('videoWebOnly'), key: SplashAdPurchaseScreen.videoWebNoteKey, style: TextStyle(fontSize: 12, color: hint)),
        )
      else
        _section(
          _t('videoTitle'),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_t('videoNote'), style: TextStyle(fontSize: 12, color: hint)),
            const SizedBox(height: 8),
            Row(children: [
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        final v = await _videoSrc.pick();
                        if (v != null && mounted) {
                          setState(() {
                            _video = v;
                            _uploadedVideo = null;
                          });
                        }
                      },
                icon: const Icon(Icons.videocam_outlined),
                label: Text(_video == null ? _t('videoAdd') : _video!.name),
              ),
              if (_video != null)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            _video = null;
                            _uploadedVideo = null;
                          }),
                  child: Text(_t('videoRemove')),
                ),
            ]),
            if (_video != null) ...[
              const SizedBox(height: 8),
              TextField(
                key: SplashAdPurchaseScreen.videoTitleKey,
                controller: _videoTitle,
                maxLength: HomeBannerAdLimits.videoTitle,
                decoration: InputDecoration(
                    labelText: _t('videoName', n: HomeBannerAdLimits.videoTitle), border: const OutlineInputBorder()),
              ),
              // Эга 2026-11-29: AVA'нинг расмий тармоқларига — фақат рекламачи розилиги билан (сукут — белгиланмаган;
              // сервер `tv_social_publish` банер видеоси учун шу белгига қарайди).
              CheckboxListTile(
                key: SplashAdPurchaseScreen.videoConsentKey,
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: _videoSocial,
                onChanged: _busy ? null : (v) => setState(() => _videoSocial = v ?? false),
                title: Text(_t('videoSocial',
                    n: [for (final id in TvSocial.adForced) context.tr(TvSocial.labelKey(id))].join(', '))),
              ),
              if (_videoProgress != null) ...[
                const SizedBox(height: 6),
                LinearProgressIndicator(value: _videoProgress),
              ],
            ],
          ]),
        ),
    ];
  }

  /// Ягона жой: танланган давр банд бўлса — огоҳлантириш ва энг яқин бўш кунлар (бир босишда танлаш).
  List<Widget> _slotHint(SplashAdPurchaseInfo info) {
    if (info.rangeFree(_dayKey(_start), _days)) return const [];
    final r = info.suggestions[_days];
    final c = context.ava;
    return [
      const SizedBox(height: 8),
      Text(_t('rangeBusy'), style: TextStyle(color: c.danger, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      if (r == null)
        Text(_t('noFree', n: info.maxStartAheadDays), style: TextStyle(color: c.ink2))
      else
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
          Text(_t('freeNearest', n: _fmtRange(r)), key: SplashAdPurchaseScreen.freeNearestKey, style: TextStyle(color: c.ink2)),
          TextButton(
            onPressed: () => setState(() => _start = _parseDay(r.startDay)),
            child: Text(_t('useFree')),
          ),
        ]),
    ];
  }

  Widget _form(SplashAdPurchaseInfo info) {
    final districts = _districtsByRegion[_regionId] ?? const [];
    final perDay = info.perDay[_level];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        if (info.exclusive && !_banner)
          _SplashOneIntro(t: _t, onOtherPlacements: widget.onOtherPlacements)
        else
          Text(
              _ticker
                  ? _t('tickerIntro')
                  : _banner
                      ? _t('bannerIntro')
                      : _t('intro', n: AppLaunchSplash.displaySecondsLabel),
              style: TextStyle(color: Theme.of(context).hintColor)),
        _section(
          _t('duration'),
          Wrap(spacing: 8, children: [
            for (final d in info.durations)
              ChoiceChip(
                label: Text(_t('days', n: d)),
                selected: _days == d,
                onSelected: (_) => setState(() {
                  _days = d;
                  _moveToFreeIfBusy(info);
                }),
              ),
          ]),
        ),
        _section(
          _t('start'),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            OutlinedButton.icon(onPressed: _pickDate, icon: const Icon(Icons.event), label: Text(_fmtDay(_dayKey(_start)))),
            if (info.exclusive) ..._slotHint(info),
          ]),
        ),
        if (info.areaLevels.length == 1 && info.areaLevels.first == 'republic')
          _section(
            _t('area'),
            Container(
              key: SplashAdPurchaseScreen.republicOnlyKey,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: context.ava.brandSoft, borderRadius: BorderRadius.circular(12)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.public_rounded, color: context.ava.brandText, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_t('republic'), style: TextStyle(fontWeight: FontWeight.w700, color: context.ava.ink)),
                    const SizedBox(height: 2),
                    Text(_t('republicOnly'), style: TextStyle(fontSize: 13, color: context.ava.ink2)),
                    if (perDay != null) ...[
                      const SizedBox(height: 6),
                      Text('${_t('perDay')}: ${formatMoney(perDay)}', style: TextStyle(color: context.ava.ink)),
                    ],
                  ]),
                ),
              ]),
            ),
          )
        else
        _section(
          _t('area'),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, children: [
              for (final l in const ['district', 'region', 'republic'])
                ChoiceChip(label: Text(_t(l)), selected: _level == l, onSelected: (_) => setState(() => _level = l)),
            ]),
            if (_level != 'republic') ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                key: ValueKey('splash-region-${_regions.length}-$_regionId'),
                initialValue: _regions.any((r) => r.id == _regionId) ? _regionId : null,
                decoration: InputDecoration(labelText: _t('regionPick'), border: const OutlineInputBorder(), isDense: true),
                items: [for (final r in _regions) DropdownMenuItem(value: r.id, child: Text(r.name))],
                onChanged: (id) {
                  setState(() {
                    _regionId = id ?? '';
                    _districts.clear();
                  });
                  _ensureDistricts(_regionId);
                },
              ),
            ],
            if (_level == 'district' && districts.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(_t('pickDistricts', n: info.maxDistricts), style: const TextStyle(fontSize: 12)),
              Wrap(spacing: 6, runSpacing: 4, children: [
                for (final d in districts)
                  FilterChip(
                    label: Text(d.name),
                    selected: _districts.contains(d.id),
                    onSelected: (on) => setState(() {
                      if (!on) {
                        _districts.remove(d.id);
                      } else if (_districts.length < info.maxDistricts) {
                        _districts.add(d.id);
                      }
                    }),
                  ),
              ]),
            ],
            if (perDay != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '${_t('perDay')}: ${formatMoney(perDay)}'
                  '${_level == 'district' ? ' × ${_t('districtsN', n: _districts.length)}' : ''}',
                ),
              ),
          ]),
        ),
        if (_banner) ..._bannerCreative() else
        _section(
          _t('imageTitle'),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              SplashAdTexts.creativeSpec(_lang),
              key: SplashAdPurchaseScreen.creativeSpecKey,
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
            ),
            const SizedBox(height: 8),
            Row(children: [
            if (_imageBytes != null)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(_imageBytes!, height: 96, fit: BoxFit.cover),
                ),
              ),
            OutlinedButton.icon(
                onPressed: _busy ? null : _pick,
                icon: const Icon(Icons.image_outlined),
                label: Text(_t('image'))),
            if (_imageBytes != null)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _image = null;
                          _imageBytes = null;
                          _uploadedUrl = '';
                        }),
                child: Text(_t('imageRemove')),
              ),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
        if (!_banner)
          TextField(
            key: SplashAdPurchaseScreen.textKey,
            controller: _text,
            maxLength: 140,
            decoration: InputDecoration(labelText: _t('text'), border: const OutlineInputBorder()),
          ),
        if (!_banner)
          TextField(
            controller: _link,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(labelText: _t('link'), border: const OutlineInputBorder()),
          ),
        const SizedBox(height: 20),
        FilledButton(
          key: SplashAdPurchaseScreen.quoteKey,
          onPressed: _busy ? null : _quoteAndPay,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: _busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(_t('quote')),
          ),
        ),
      ],
    );
  }
}

/// Ягона жой тушунтириши (эга 2026-12-01; намуна тасдиқланган): тепада «ҳар очилишда» блоки, остида қоидалар
/// (бир кунда битта реклама, фақат бутун республика, муддат ва бўш кунлар, модерация, ҳамён) ва
/// «Бошқа реклама жойлари ›». Матнлар — [SplashBuyTexts] (3 тил).
class _SplashOneIntro extends StatelessWidget {
  const _SplashOneIntro({required this.t, this.onOtherPlacements});

  final String Function(String k, {Object? n}) t;
  final VoidCallback? onOtherPlacements;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    // Эга 2026-12-14: 3,5 с — каср сония («3,5»), ягона манба.
    final secs = AppLaunchSplash.displaySecondsLabel;
    Widget step(IconData i, String title, String sub) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(10)),
              child: Icon(i, size: 20, color: c.brandText),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: c.ink)),
                const SizedBox(height: 2),
                Text(sub, style: TextStyle(fontSize: 13.5, color: c.ink2, height: 1.3)),
              ]),
            ),
          ]),
        );
    return Column(key: SplashAdPurchaseScreen.introKey, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFFFFA500), Color(0xFFFF8A00)]),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(children: [
          Container(
            width: 72,
            height: 120,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(color: const Color(0xFF1F2937), borderRadius: BorderRadius.circular(14)),
            child: Container(
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                  height: 56,
                  decoration: BoxDecoration(color: const Color(0xFFFFE7BF), borderRadius: BorderRadius.circular(6)),
                  child: const Center(child: Icon(Icons.campaign_rounded, color: Color(0xFFE07B00), size: 28)),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: const Color(0xFF1F2937), borderRadius: BorderRadius.circular(8)),
                  child: Text(t('secShort', n: secs), style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                ),
              ]),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t('heroTitle'),
                  style: const TextStyle(color: Color(0xFF1F1300), fontSize: 18, fontWeight: FontWeight.w800, height: 1.2)),
              const SizedBox(height: 6),
              Text(t('heroSub', n: secs), style: const TextStyle(color: Color(0xFF3A2600), fontSize: 13.5, height: 1.3)),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.line)),
        child: Column(children: [
          step(Icons.looks_one_rounded, t('stepOne'), t('stepOneSub')),
          step(Icons.public_rounded, t('stepRepublic'), t('republicOnly')),
          step(Icons.calendar_month_rounded, t('stepDays'), t('stepDaysSub')),
          step(Icons.verified_user_rounded, t('stepModeration'), t('moderationOne')),
          step(Icons.account_balance_wallet_rounded, t('stepWallet'), t('balanceNote')),
        ]),
      ),
      if (onOtherPlacements != null)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: SplashAdPurchaseScreen.otherPlacesKey,
            onPressed: onOtherPlacements,
            child: Text(t('otherPlaces'), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
          ),
        ),
    ]);
  }
}

/// Кўрсатиладиган ҳолат (сана бўйича, Тошкент куни): pending / scheduled / active / ended / rejected.
class MySplashAdsScreenStatus {
  const MySplashAdsScreenStatus._();

  static String of(SplashAdOrderView o, String today) {
    if (o.status == 'rejected') return 'rejected';
    // Ягона жой (эга 2026-12-01 «б»): модерацияда бўлса ҳам банд кунларда кўрсатилади — ҳолат сана бўйича.
    if (o.status != 'approved' && !o.liveOnPay) return 'pending';
    if (o.endDay.compareTo(today) < 0) return 'ended';
    if (o.startDay.compareTo(today) > 0) return 'scheduled';
    return 'active';
  }
}

/// «Менинг рекламаларим»: ҳолат, саналар, кўрсатишлар.
class MySplashAdsScreen extends StatefulWidget {
  const MySplashAdsScreen({super.key, this.service, this.now});

  final SplashAdPurchaseService? service;
  final DateTime Function()? now;

  @override
  State<MySplashAdsScreen> createState() => _MySplashAdsScreenState();
}

class _MySplashAdsScreenState extends State<MySplashAdsScreen> {
  late final SplashAdPurchaseService _svc = widget.service ?? SplashAdPurchaseService();
  late Future<List<SplashAdOrderView>> _f = _svc.myOrders();


  @override
  Widget build(BuildContext context) {
    final lang = context.contentLang;
    String t(String k, {Object? n}) => SplashBuyTexts.of(k, lang, n: n);
    final now = (widget.now ?? DateTime.now)();
    final today = now.toUtc().add(const Duration(hours: 5)).toIso8601String().substring(0, 10);
    return Scaffold(
      appBar: AppBar(title: Text(t('myAds'))),
      body: FutureBuilder<List<SplashAdOrderView>>(
        future: _f,
        builder: (context, s) {
          if (s.hasError) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(t('loadFailed')),
                TextButton(onPressed: () => setState(() => _f = _svc.myOrders()), child: Text(t('retry'))),
              ]),
            );
          }
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final list = s.data!;
          if (list.isEmpty) return Center(child: Text(t('empty')));
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: list.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final o = list[i];
              final st = MySplashAdsScreenStatus.of(o, today);
              final area = o.areaLevel == 'district' ? t('districtsN', n: o.districtCount) : t(o.areaLevel == 'region' ? 'region' : 'republic');
              final color = switch (st) {
                'active' => Colors.green,
                'rejected' => Theme.of(context).colorScheme.error,
                'ended' => Colors.grey,
                _ => Colors.orange,
              };
              return Card(
                child: ListTile(
                  leading: o.imageUrl.isNotEmpty
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.network(o.imageUrl, width: 52, height: 52, fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const Icon(Icons.campaign_outlined)),
                        )
                      : const Icon(Icons.campaign_outlined, size: 36),
                  title: Text(t(st), style: TextStyle(color: color, fontWeight: FontWeight.w600)),
                  subtitle: Text([
                    '${o.startDay} → ${o.endDay} · ${t('days', n: o.days)} · $area',
                    '${formatMoney(o.amount)} · ${t('impressions')}: ${o.impressions}',
                    if (st == 'rejected') '${t('reason')}: ${o.rejectReason} · ${t('refunded')}: ${formatMoney(o.refundWallet)}',
                  ].join('\n')),
                  isThreeLine: true,
                ),
              );
            },
          );
        },
      ),
    );
  }
}
