import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/utils/formatters.dart' show formatPrice;
import '../services/admin_family_bonus_service.dart' show familyBonusErrorCode;
import '../services/admin_invite_bonus_service.dart';
import '../utils/invite_bonus_config.dart';
import 'ava_family_bonus_panel.dart' show familyBonusDateTime;

/// «AVA бонус» → «Таклиф бонуси» (эга 2026-12-26): шахсий ҳавола орқали келган ҳар бир янги фойдаланувчи учун бонус.
/// Сумма, таклифлар чегараси ва бюджетларни АДМИН киритади (иловада ёзиб қўйилган қиймат йўқ). Сақлаш — фақат
/// superadmin (сабаб мажбурий, версия тўқнашуви текширилади); admin — фақат кўради. Ҳисоб ва текширув — СЕРВЕРда
/// (functions/invite_bonus.js); бу ерда фақат кўрсатиш ва сақлашдан олдинги текширув (§44). Намуна — «Оилавий бонус».

const _langs = ['uz_Cyrl', 'uz_Latn', 'ru'];
const _t = <String, List<String>>{
  // uz_Cyrl, uz_Latn, ru
  'title': ['Таклиф бонуси', 'Taklif bonusi', 'Бонус за приглашение'],
  'intro': [
    'Фойдаланувчи шахсий ҳаволасини Telegram\'да улашади. Шу ҳавола орқали AVA\'ни ўрнатиб, рўйхатдан ўтган ва рақамини '
        'Telegram орқали тасдиқлаган ҳар бир ЯНГИ фойдаланувчи учун таклиф қилувчига бонус берилади. Бонус фақат '
        'Супермаркетда сарфланади. Ўзгариш илова янгиланмасдан ишлайди (иловадаги ёзув кўпи билан 24 соатда янгиланади); '
        'аввал берилган бонуслар ўзгармайди.',
    "Foydalanuvchi shaxsiy havolasini Telegram'da ulashadi. Shu havola orqali AVA'ni o'rnatib, ro'yxatdan o'tgan va raqamini "
        "Telegram orqali tasdiqlagan har bir YANGI foydalanuvchi uchun taklif qiluvchiga bonus beriladi. Bonus faqat "
        "Supermarketda sarflanadi. O'zgarish ilova yangilanmasdan ishlaydi (ilovadagi yozuv ko'pi bilan 24 soatda yangilanadi); "
        "avval berilgan bonuslar o'zgarmaydi.",
    'Пользователь делится личной ссылкой в Telegram. За каждого НОВОГО пользователя, который установил AVA по этой ссылке, '
        'зарегистрировался и подтвердил номер через Telegram, пригласивший получает бонус. Бонус тратится только в '
        'Супермаркете. Изменения работают без обновления приложения (надпись в приложении обновляется не позже чем через '
        '24 часа); ранее выданные бонусы не меняются.',
  ],
  'version': ['версия', 'versiya', 'версия'],
  'updated': ['Охирги ўзгариш: {at} · {by}', "Oxirgi o'zgarish: {at} · {by}", 'Последнее изменение: {at} · {by}'],
  'notSaved': [
    'Созлама ҳали сақланмаган — дастур ўчиқ. Сумма, чегара ва бюджетларни киритиб сақланг.',
    "Sozlama hali saqlanmagan — dastur o'chiq. Summa, chegara va byudjetlarni kiritib saqlang.",
    'Настройка ещё не сохранена — программа выключена. Укажите сумму, лимит и бюджеты и сохраните.',
  ],
  'readOnly': [
    'Фақат кўриш: созламани фақат бош админ (superadmin) ўзгартира олади.',
    "Faqat ko'rish: sozlamani faqat bosh admin (superadmin) o'zgartira oladi.",
    'Только просмотр: менять настройку может только главный админ (superadmin).',
  ],
  'reload': ['Янгилаш', 'Yangilash', 'Обновить'],
  'loadFail': ['Юклаб бўлмади. Қайта уриниб кўринг.', "Yuklab bo'lmadi. Qayta urinib ko'ring.", 'Не удалось загрузить. Попробуйте ещё раз.'],
  'sum': ['сўм', "so'm", 'сум'],
  // Ҳисоблагичлар
  'totalsTitle': ['Ҳисоблагичлар', 'Hisoblagichlar', 'Счётчики'],
  'tRewarded': ['Бонус берилган янги фойдаланувчилар', 'Bonus berilgan yangi foydalanuvchilar', 'Новых пользователей с выданным бонусом'],
  'tGranted': ['Жами берилган бонус', 'Jami berilgan bonus', 'Всего выдано бонусов'],
  'tToday': ['Бугун берилган', 'Bugun berilgan', 'Выдано сегодня'],
  'tPending': [
    'Кутаётган таклифлар (рақам тасдиқланмаган, чегара ёки бюджет тугаган)',
    'Kutayotgan takliflar (raqam tasdiqlanmagan, chegara yoki byudjet tugagan)',
    'Ожидающие приглашения (номер не подтверждён, исчерпан лимит или бюджет)',
  ],
  'tSpent': ['Сарфланди', 'Sarflandi', 'Потрачено'],
  'tExpired': ['Муддати ўтди', "Muddati o'tdi", 'Истёк срок'],
  'tRevoked': ['Бекор қилинди', 'Bekor qilindi', 'Отозвано'],
  'tForfeited': ['Куйди (ҳисоб ўчирилди)', "Kuydi (hisob o'chirildi)", 'Сгорело (аккаунт удалён)'],
  'count': ['{n} та', '{n} ta', '{n} шт.'],
  // Форма
  'formTitle': ['Созлама', 'Sozlama', 'Настройка'],
  'stage': ['Босқич', 'Bosqich', 'Этап'],
  'stage_off': ['Ўчиқ', "O'chiq", 'Выключен'],
  'stage_internal': ['Ички синов', 'Ichki sinov', 'Внутренний тест'],
  'stage_pilot': ['Пилот (туманлар)', 'Pilot (tumanlar)', 'Пилот (районы)'],
  'stage_public': ['Ҳамма учун', 'Hamma uchun', 'Для всех'],
  'stageHint': [
    'Ички синов — фақат синовчи рақамлар; пилот — синовчилар ва танланган туманлардаги таклиф қилувчилар; ҳамма учун — барча.',
    "Ichki sinov — faqat sinovchi raqamlar; pilot — sinovchilar va tanlangan tumanlardagi taklif qiluvchilar; hamma uchun — barcha.",
    'Внутренний тест — только номера тестировщиков; пилот — тестировщики и приглашающие из выбранных районов; для всех — все.',
  ],
  'paused': ['Тўхтатиш', "To'xtatish", 'Остановить'],
  'pausedHint': [
    'Ёқилса — янги бонус берилмайди ва иловада бонус ёзуви кўринмайди. Ҳавола ишлайверади; аввал берилган бонуслар сарфланаверади.',
    "Yoqilsa — yangi bonus berilmaydi va ilovada bonus yozuvi ko'rinmaydi. Havola ishlayveradi; avval berilgan bonuslar sarflanaveradi.",
    'Если включено — новые бонусы не выдаются и надпись о бонусе в приложении не показывается. Ссылка работает; ранее выданные бонусы тратятся.',
  ],
  'moneyTitle': ['Сумма ва чегаралар', 'Summa va chegaralar', 'Сумма и лимиты'],
  'moneyHint': [
    'Сукут қиймат йўқ — тўртта майдон ҳам киритилмагунча бонус берилмайди.',
    "Sukut qiymat yo'q — to'rtta maydon ham kiritilmaguncha bonus berilmaydi.",
    'Значений по умолчанию нет — пока не заполнены все четыре поля, бонус не выдаётся.',
  ],
  'amount': ['Ҳар бир янги фойдаланувчи учун бонус, сўм', "Har bir yangi foydalanuvchi uchun bonus, so'm", 'Бонус за каждого нового пользователя, сум'],
  'maxPerInviter': [
    'Бир одам энг кўпи нечта таклиф учун бонус олади',
    "Bir odam eng ko'pi nechta taklif uchun bonus oladi",
    'За сколько приглашений максимум один человек получает бонус',
  ],
  'budgetTotal': ['Умумий бюджет, сўм', "Umumiy byudjet, so'm", 'Общий бюджет, сум'],
  'budgetDaily': ['Кунлик бюджет, сўм (0 — кунлик чекловсиз)', "Kunlik byudjet, so'm (0 — kunlik cheklovsiz)", 'Дневной бюджет, сум (0 — без дневного лимита)'],
  'spendTitle': ['Бонусни сарфлаш (Супермаркет)', 'Bonusni sarflash (Supermarket)', 'Расход бонуса (Супермаркет)'],
  'validityDays': ['Бонус муддати, кун', 'Bonus muddati, kun', 'Срок бонуса, дней'],
  'maxShare': ['Буюртма товарларининг энг кўпи, %', "Buyurtma tovarlarining eng ko'pi, %", 'Не больше доли товаров заказа, %'],
  'windowHours': [
    '«Янги фойдаланувчи» ойнаси, соат',
    "«Yangi foydalanuvchi» oynasi, soat",
    'Окно «нового пользователя», часов',
  ],
  'optionalHint': [
    'Бу уч майдон ихтиёрий: бўш қолса сервер сукути ишлайди ({days} кун, {pct} %, {hours} соат). Муддат ва улуш янги бериладиган бонусларга қўлланади.',
    "Bu uch maydon ixtiyoriy: bo'sh qolsa server sukuti ishlaydi ({days} kun, {pct} %, {hours} soat). Muddat va ulush yangi beriladigan bonuslarga qo'llanadi.",
    'Эти три поля необязательны: если пусто — действует значение сервера ({days} дней, {pct} %, {hours} часов). Срок и доля применяются к новым бонусам.',
  ],
  'testers': [
    'Ички синовчилар рақамлари (вергул ёки янги қатор билан; энг кўпи 50)',
    "Ichki sinovchilar raqamlari (vergul yoki yangi qator bilan; eng ko'pi 50)",
    'Номера тестировщиков (через запятую или с новой строки; не более 50)',
  ],
  'districts': [
    'Пилот туманлари ID (вергул ёки бўшлиқ билан; энг кўпи 50)',
    "Pilot tumanlari ID (vergul yoki bo'shliq bilan; eng ko'pi 50)",
    'ID пилотных районов (через запятую или пробел; не более 50)',
  ],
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
  'fixErrors': ['Хатоларни тузатинг:', 'Xatolarni tuzating:', 'Исправьте ошибки:'],
  // Хатолар (сервер кодлари: VALIDATION_<майдон>)
  'err_stage': ['Босқич нотўғри.', "Bosqich noto'g'ri.", 'Неверный этап.'],
  'err_amount': [
    'Бонус суммаси: 1 дан 10 000 000 сўмгача бутун сон.',
    "Bonus summasi: 1 dan 10 000 000 so'mgacha butun son.",
    'Сумма бонуса: целое число от 1 до 10 000 000 сум.',
  ],
  'err_maxPerInviter': [
    'Таклифлар чегараси: 1 дан 1 000 000 гача бутун сон.',
    'Takliflar chegarasi: 1 dan 1 000 000 gacha butun son.',
    'Лимит приглашений: целое число от 1 до 1 000 000.',
  ],
  'err_budgetTotal': [
    'Умумий бюджет: бонус суммасидан кам бўлмаган, 100 000 000 000 сўмгача бутун сон.',
    "Umumiy byudjet: bonus summasidan kam bo'lmagan, 100 000 000 000 so'mgacha butun son.",
    'Общий бюджет: целое число не меньше суммы бонуса и не больше 100 000 000 000 сум.',
  ],
  'err_budgetDaily': [
    'Кунлик бюджет: 0 (чекловсиз) ёки бонус суммасидан умумий бюджетгача бутун сон.',
    'Kunlik byudjet: 0 (cheklovsiz) yoki bonus summasidan umumiy byudjetgacha butun son.',
    'Дневной бюджет: 0 (без лимита) или целое число от суммы бонуса до общего бюджета.',
  ],
  'err_validityDays': ['Бонус муддати: 1 дан 3650 кунгача.', 'Bonus muddati: 1 dan 3650 kungacha.', 'Срок бонуса: от 1 до 3650 дней.'],
  'err_maxOrderSharePct': ['Буюртма улуши: 1 дан 100 % гача.', 'Buyurtma ulushi: 1 dan 100 % gacha.', 'Доля заказа: от 1 до 100 %.'],
  'err_newUserWindowHours': [
    '«Янги фойдаланувчи» ойнаси: 1 дан 8760 соатгача.',
    "«Yangi foydalanuvchi» oynasi: 1 dan 8760 soatgacha.",
    'Окно «нового пользователя»: от 1 до 8760 часов.',
  ],
  'err_testerIds': [
    'Синовчи рақамлари: ҳар бири 9 ёки 998 билан 12 рақам; энг кўпи 50 та.',
    'Sinovchi raqamlari: har biri 9 yoki 998 bilan 12 raqam; eng ko\'pi 50 ta.',
    'Номера тестировщиков: 9 цифр или 12 цифр с 998; не более 50.',
  ],
  'err_pilotDistrictIds': [
    'Туман ID: лотин ҳарфи, рақам, «_» ёки «-», 2–60 белги; энг кўпи 50 та.',
    "Tuman ID: lotin harfi, raqam, «_» yoki «-», 2–60 belgi; eng ko'pi 50 ta.",
    'ID района: латиница, цифры, «_» или «-», 2–60 символов; не более 50.',
  ],
  'err_reason': ['Сабаб: 3–300 белги.', 'Sabab: 3–300 belgi.', 'Причина: 3–300 символов.'],
  'err_config_not_found': [
    'Созлама ҳужжати бошқа турда — сақлаб бўлмади. Дастурчига мурожаат қилинг.',
    "Sozlama hujjati boshqa turda — saqlab bo'lmadi. Dasturchiga murojaat qiling.",
    'Документ настройки другого типа — сохранить не удалось. Обратитесь к разработчику.',
  ],
  'err_generic': ['Нотўғри қиймат: {path}.', "Noto'g'ri qiymat: {path}.", 'Неверное значение: {path}.'],
};

String inviteBonusText(String lang, String key, [Map<String, String> args = const {}]) {
  var s = (_t[key] ?? [key, key, key])[_langs.contains(lang) ? _langs.indexOf(lang) : 0];
  args.forEach((a, v) => s = s.replaceAll('{$a}', v));
  return s;
}

/// Сервер/клиент хато коди → матн калити (`VALIDATION_amount` → `err_amount`; номаълум майдон → `err_generic`).
String inviteBonusErrorKey(String code) {
  if (code == 'CONFIG_VERSION_CONFLICT') return 'conflict';
  if (code == 'PERMISSION_DENIED') return 'denied';
  if (code == 'CONFIG_NOT_FOUND') return 'err_config_not_found';
  if (!code.startsWith('VALIDATION_')) return 'saveFail';
  final key = 'err_${code.substring('VALIDATION_'.length)}';
  return _t.containsKey(key) ? key : 'err_generic';
}

class AvaInviteBonusPanel extends StatefulWidget {
  const AvaInviteBonusPanel({super.key, this.service, this.initialLang = 'uz_Cyrl'});

  /// Тестда фейк; сукут — [AdminInviteBonusService].
  final AdminInviteBonusService? service;
  final String initialLang;

  @override
  State<AvaInviteBonusPanel> createState() => _AvaInviteBonusPanelState();
}

class _AvaInviteBonusPanelState extends State<AvaInviteBonusPanel> {
  late final AdminInviteBonusService _svc = widget.service ?? AdminInviteBonusService();
  late String _lang = _langs.contains(widget.initialLang) ? widget.initialLang : 'uz_Cyrl';

  InviteBonusAdminState? _state;
  String? _loadError;
  bool _busy = false;
  String? _msg;
  bool _msgError = false;
  int _version = 0;

  // Форма
  String _stage = 'off';
  bool _paused = false;
  late final _amount = _ctl();
  late final _maxPerInviter = _ctl();
  late final _budgetTotal = _ctl();
  late final _budgetDaily = _ctl();
  late final _validity = _ctl();
  late final _share = _ctl();
  late final _window = _ctl();
  late final _testers = _ctl();
  late final _districts = _ctl();
  late final _reason = _ctl();

  final List<TextEditingController> _all = [];

  TextEditingController _ctl() {
    final c = TextEditingController()..addListener(_changed);
    _all.add(c);
    return c;
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  String tr(String k, [Map<String, String> args = const {}]) => inviteBonusText(_lang, k, args);

  String _money(int v) => '${formatPrice(v)} ${tr('sum')}';

  bool get _canEdit => _state?.canEdit == true && !_busy;

  /// Бўш майдон — `null` (киритилмаган); фақат рақам қабул қилинади (каср ва манфий киритиб бўлмайди).
  int? _n(TextEditingController c) {
    final t = c.text.trim();
    return t.isEmpty ? null : int.tryParse(t);
  }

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
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final s = await _svc.getConfig();
      if (!mounted) return;
      setState(() {
        _state = s;
        _version = s.version;
        _apply(s.config);
      });
    } catch (_) {
      if (mounted) setState(() => _loadError = tr('loadFail'));
    }
  }

  void _apply(InviteBonusConfig c) {
    String s(int? v) => v == null ? '' : '$v';
    _stage = c.stage;
    _paused = c.paused;
    _amount.text = s(c.amount);
    _maxPerInviter.text = s(c.maxPerInviter);
    _budgetTotal.text = s(c.budgetTotal);
    _budgetDaily.text = s(c.budgetDaily);
    _validity.text = s(c.validityDays);
    _share.text = s(c.maxOrderSharePct);
    _window.text = s(c.newUserWindowHours);
    _testers.text = c.testerIds.join('\n');
    _districts.text = c.pilotDistrictIds.join(', ');
    _reason.text = '';
  }

  InviteBonusConfig _form() => InviteBonusConfig(
        stage: _stage,
        amount: _n(_amount),
        maxPerInviter: _n(_maxPerInviter),
        budgetTotal: _n(_budgetTotal),
        budgetDaily: _n(_budgetDaily),
        validityDays: _n(_validity),
        maxOrderSharePct: _n(_share),
        newUserWindowHours: _n(_window),
        testerIds: inviteBonusSplitList(_testers.text),
        pilotDistrictIds: inviteBonusSplitList(_districts.text, splitOnSpace: true),
        paused: _paused,
      );

  void _say(String m, bool err) => setState(() {
        _msg = m;
        _msgError = err;
      });

  Future<void> _save() async {
    final cfg = _form();
    if (inviteBonusConfigErrors(cfg).isNotEmpty || !inviteBonusReasonOk(_reason.text)) {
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
      final code = familyBonusErrorCode(e);
      final key = inviteBonusErrorKey(code);
      // Орада бошқа админ сақлаган — янги версия юкланади (форма сервер ҳолатига қайтади), админ қайта киритади.
      if (key == 'conflict') await _load();
      if (!mounted) return;
      _say(tr(key, {'path': code.replaceFirst('VALIDATION_', '')}), true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    if (s == null) {
      if (_loadError != null) {
        return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_loadError!, key: const ValueKey('ib_load_error')),
            TextButton(onPressed: _load, child: Text(tr('reload'))),
          ]),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    final errs = inviteBonusConfigErrors(_form());
    final reasonOk = inviteBonusReasonOk(_reason.text);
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
                  key: const ValueKey('ib_msg'),
                  style: TextStyle(color: _msgError ? Colors.red.shade700 : Colors.green.shade800, fontWeight: FontWeight.w600)),
            ),
          const SizedBox(height: 12),
          _totalsCard(s),
          _formCard(s, errs, reasonOk),
        ]),
      ),
    );
  }

  Widget _header(InviteBonusAdminState s) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(tr('title'), key: const ValueKey('ib_title'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
          const SizedBox(width: 8),
          Text('(${tr('version')} $_version)', key: const ValueKey('ib_version'), style: const TextStyle(color: Colors.black54)),
          const Spacer(),
          SegmentedButton<String>(
            key: const ValueKey('ib_lang'),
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
          IconButton(key: const ValueKey('ib_reload'), tooltip: tr('reload'), onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 4),
        Text(tr('intro'), style: const TextStyle(color: Colors.black54)),
        if (s.updatedAtMs != null)
          Text(tr('updated', {'at': familyBonusDateTime(s.updatedAtMs!), 'by': s.updatedBy}),
              key: const ValueKey('ib_updated'), style: const TextStyle(color: Colors.black54, fontSize: 12)),
        if (!s.exists)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(tr('notSaved'), key: const ValueKey('ib_not_saved'), style: TextStyle(color: Colors.orange.shade900)),
          ),
        if (!s.canEdit)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(tr('readOnly'),
                key: const ValueKey('ib_readonly'), style: TextStyle(color: Colors.orange.shade900, fontWeight: FontWeight.w600)),
          ),
      ]);

  Widget _card(String title, List<Widget> children, {Key? key, IconData? icon}) => Card(
        key: key,
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (icon != null) ...[Icon(icon, size: 20, color: Colors.black54), const SizedBox(width: 8)],
              Flexible(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
            ]),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );

  Widget _totalsCard(InviteBonusAdminState s) {
    final t = s.totals;
    Widget row(String name, String label, String value, {bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(label)),
            Text(value, key: ValueKey('ib_total_$name'), style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w600)),
          ]),
        );
    return _card(tr('totalsTitle'), key: const ValueKey('ib_totals'), icon: Icons.insights_outlined, [
      row('rewardedInvitees', tr('tRewarded'), tr('count', {'n': formatPrice(t.rewardedInvitees)}), bold: true),
      row('grantedAmount', tr('tGranted'), _money(t.grantedAmount), bold: true),
      row('todayGrantedAmount', tr('tToday'), _money(t.todayGrantedAmount)),
      row('pendingClaims', tr('tPending'), tr('count', {'n': formatPrice(t.pendingClaims)})),
      row('spentAmount', tr('tSpent'), _money(t.spentAmount)),
      row('expiredAmount', tr('tExpired'), _money(t.expiredAmount)),
      row('revokedAmount', tr('tRevoked'), _money(t.revokedAmount)),
      row('forfeitedAmount', tr('tForfeited'), _money(t.forfeitedAmount)),
    ]);
  }

  String? _fe(List<String> errs, String field) {
    final code = 'VALIDATION_$field';
    return errs.contains(code) ? tr(inviteBonusErrorKey(code)) : null;
  }

  Widget _num(String key, TextEditingController c, String label, {String? error, double width = 300, int maxLen = 14}) => SizedBox(
        width: width,
        child: TextField(
          key: ValueKey(key),
          controller: c,
          enabled: _canEdit,
          keyboardType: TextInputType.number,
          // Фақат рақам: каср, манфий ва ҳарф киритиб бўлмайди (пул — бутун сўм).
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(maxLen)],
          decoration: InputDecoration(labelText: label, errorText: error, errorMaxLines: 3, isDense: true),
        ),
      );

  Widget _list(String key, TextEditingController c, String label, {String? error}) => TextField(
        key: ValueKey(key),
        controller: c,
        enabled: _canEdit,
        minLines: 1,
        maxLines: 4,
        decoration: InputDecoration(labelText: label, errorText: error, errorMaxLines: 3, border: const OutlineInputBorder(), isDense: true),
      );

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 6),
        child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      );

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(text, style: const TextStyle(color: Colors.black54, fontSize: 12)),
      );

  Widget _formCard(InviteBonusAdminState s, List<String> errs, bool reasonOk) {
    final d = s.defaults;
    String def(int? v) => v == null ? '—' : '$v';
    return _card(tr('formTitle'), key: const ValueKey('ib_form'), [
      Text(tr('stage')),
      const SizedBox(height: 4),
      SegmentedButton<String>(
        key: const ValueKey('ib_stage'),
        showSelectedIcon: false,
        segments: [
          for (final st in kInviteBonusStages) ButtonSegment(value: st, label: Text(tr('stage_$st'), key: ValueKey('ib_stage_$st'))),
        ],
        selected: {_stage},
        onSelectionChanged: _canEdit ? (v) => setState(() => _stage = v.first) : null,
      ),
      _hint(tr('stageHint')),
      const SizedBox(height: 8),
      Row(mainAxisSize: MainAxisSize.min, children: [
        Switch(key: const ValueKey('ib_paused'), value: _paused, onChanged: _canEdit ? (v) => setState(() => _paused = v) : null),
        Text(tr('paused'), style: const TextStyle(fontWeight: FontWeight.w600)),
      ]),
      _hint(tr('pausedHint')),
      _section(tr('moneyTitle')),
      Wrap(spacing: 16, runSpacing: 8, children: [
        _num('ib_amount', _amount, tr('amount'), error: _fe(errs, 'amount'), width: 340, maxLen: 8),
        _num('ib_max_per_inviter', _maxPerInviter, tr('maxPerInviter'), error: _fe(errs, 'maxPerInviter'), width: 420, maxLen: 7),
        _num('ib_budget_total', _budgetTotal, tr('budgetTotal'), error: _fe(errs, 'budgetTotal'), width: 340, maxLen: 12),
        _num('ib_budget_daily', _budgetDaily, tr('budgetDaily'), error: _fe(errs, 'budgetDaily'), width: 420, maxLen: 12),
      ]),
      _hint(tr('moneyHint')),
      _section(tr('spendTitle')),
      Wrap(spacing: 16, runSpacing: 8, children: [
        _num('ib_validity_days', _validity, tr('validityDays'), error: _fe(errs, 'validityDays'), width: 220, maxLen: 4),
        _num('ib_max_share', _share, tr('maxShare'), error: _fe(errs, 'maxOrderSharePct'), width: 300, maxLen: 3),
        _num('ib_window_hours', _window, tr('windowHours'), error: _fe(errs, 'newUserWindowHours'), width: 300, maxLen: 4),
      ]),
      _hint(tr('optionalHint', {
        'days': def(d.validityDays),
        'pct': def(d.maxOrderSharePct),
        'hours': def(d.newUserWindowHours),
      })),
      const SizedBox(height: 14),
      _list('ib_testers', _testers, tr('testers'), error: _fe(errs, 'testerIds')),
      const SizedBox(height: 10),
      _list('ib_districts', _districts, tr('districts'), error: _fe(errs, 'pilotDistrictIds')),
      const Divider(height: 28),
      TextField(
        key: const ValueKey('ib_reason'),
        controller: _reason,
        enabled: _canEdit,
        maxLength: kInviteBonusReasonMax,
        decoration: InputDecoration(labelText: tr('reason'), border: const OutlineInputBorder(), isDense: true),
      ),
      if (errs.isNotEmpty)
        Padding(
          key: const ValueKey('ib_errors'),
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('fixErrors'), style: TextStyle(color: Colors.red.shade700, fontWeight: FontWeight.w600)),
            for (final e in errs)
              Text('• ${tr(inviteBonusErrorKey(e), {'path': e.replaceFirst('VALIDATION_', '')})}',
                  style: TextStyle(color: Colors.red.shade700)),
          ]),
        ),
      Align(
        alignment: Alignment.centerRight,
        child: FilledButton.icon(
          key: const ValueKey('ib_save'),
          onPressed: _canEdit && errs.isEmpty && reasonOk ? _save : null,
          icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save),
          label: Text(tr('save')),
        ),
      ),
    ]);
  }
}
