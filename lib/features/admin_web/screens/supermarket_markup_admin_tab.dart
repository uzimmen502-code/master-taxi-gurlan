// «AVA устамаси» (эга 2026-12-07) — админ: СМ маҳсулотларига AVA устамаси (фоиз). Харидор нархи = ҳамкор нархи + устама,
// ФАҚАТ ЮҚОРИГА 100 сўмгача. Даражалар: маҳсулот > гуруҳ > категория > йўқ (0 %). Ҳисоб, сақлаш, аудит — серверда
// (adminGetSmMarkup / adminSetSmMarkup / adminRecomputeSmBuyerPrices); экранда фақат кўрсатиш ва таҳрир олдидан ПРЕВЬЮ.
// Матнлар 3 тилда (эга): экран ичидаги тил танлови (Кирилл / Lotin / Рус).
import 'package:flutter/material.dart';

import '../../../core/utils/formatters.dart';
import '../services/admin_supermarket_service.dart';
import 'supermarket_markup_sellers_view.dart';

/// Фоиз матни → бутун bps (float йўқ — 8-банд): '15' → 1500, '2,5' → 250, '' → null, нотўғри/чегарадан ташқари → -1.
/// Чегара — сервер `maxBps` (эга 2026-12-08: 1000 % = 100000 bps).
int? smMarkupPercentToBps(String raw, {int maxBps = kSmMarkupMaxBps}) {
  final s = raw.trim().replaceAll(',', '.').replaceAll('%', '').trim();
  if (s.isEmpty) return null;
  final m = RegExp(r'^(\d{1,4})(?:\.(\d{1,2}))?$').firstMatch(s);
  if (m == null) return -1;
  final bps = int.parse(m.group(1)!) * 100 + int.parse((m.group(2) ?? '').padRight(2, '0'));
  return bps > maxBps ? -1 : bps;
}

/// Устама юқори чегараси (сервер `sm_markup.MARKUP_MAX_BPS`; жавобдаги `maxBps` устун).
const kSmMarkupMaxBps = 100000;

/// bps → фоиз матни: 1500 → '15', 250 → '2,5', null → ''.
String smMarkupBpsText(int? bps) {
  if (bps == null) return '';
  final whole = bps ~/ 100;
  final frac = bps % 100;
  if (frac == 0) return '$whole';
  return '$whole,${frac % 10 == 0 ? '${frac ~/ 10}' : frac.toString().padLeft(2, '0')}';
}

/// ПРЕВЬЮ (сервер `sm_markup.finalPriceOf` билан бир хил; ҳақиқий нарх — сервер жавобида): bps ≤ 0 — ўзгармайди,
/// акс ҳолда ceil(p × (10000 + bps) / 10000 / 100) × 100.
int smMarkupPreviewPrice(int partnerPrice, int bps) {
  if (partnerPrice <= 0 || bps <= 0) return partnerPrice;
  const unit = 10000 * 100;
  return ((partnerPrice * (10000 + bps) + unit - 1) ~/ unit) * 100;
}

const _langs = ['uz_Cyrl', 'uz_Latn', 'ru'];
const _t = <String, List<String>>{
  // uz_Cyrl, uz_Latn, ru
  'title': ['AVA устамаси', 'AVA ustamasi', 'Наценка AVA'],
  'hint': [
    'Харидор нархи = ҳамкор нархи + устама, фақат юқорига 100 сўмгача. Маҳсулот → сотувчи → гуруҳ → категория; бўш — кейинги даража (йўқ бўлса 0 %). '
        'Ҳамкор устамани кўрмайди. Воситачилик ҳақи ўзгармайди (ҳамкор нархидан). Ўзгариш фақат янги буюртмаларга.',
    "Xaridor narxi = hamkor narxi + ustama, faqat yuqoriga 100 so'mgacha. Mahsulot → sotuvchi → guruh → kategoriya; bo'sh — keyingi daraja (yo'q bo'lsa 0 %). "
        "Hamkor ustamani ko'rmaydi. Vositachilik haqi o'zgarmaydi (hamkor narxidan). O'zgarish faqat yangi buyurtmalarga.",
    'Цена для покупателя = цена партнёра + наценка, округление только вверх до 100 сум. Товар → продавец → группа → категория; пусто — следующий уровень (нет — 0 %). '
        'Партнёр наценку не видит. Комиссия не меняется (от цены партнёра). Изменения — только для новых заказов.',
  ],
  'version': ['версия', 'versiya', 'версия'],
  'search': ['Қидириш (ном)', 'Qidirish (nom)', 'Поиск (название)'],
  'allCats': ['Барча категориялар', 'Barcha kategoriyalar', 'Все категории'],
  'allGroups': ['Барча гуруҳлар', 'Barcha guruhlar', 'Все группы'],
  'onlyMarked': ['Фақат устамалилар', 'Faqat ustamalilar', 'Только с наценкой'],
  'product': ['Маҳсулот', 'Mahsulot', 'Товар'],
  'partnerPrice': ['Ҳамкор нархи', 'Hamkor narxi', 'Цена партнёра'],
  'markupPct': ['Устама %', 'Ustama %', 'Наценка %'],
  'markupSum': ['Устама, сўм', "Ustama, so'm", 'Наценка, сум'],
  'final': ['Харидор нархи', 'Xaridor narxi', 'Цена покупателя'],
  'catLevel': ['Категория устамаси', 'Kategoriya ustamasi', 'Наценка категории'],
  'groupLevel': ['Гуруҳ устамаси', 'Guruh ustamasi', 'Наценка группы'],
  'save': ['Сақлаш', 'Saqlash', 'Сохранить'],
  'reset': ['Бекор', 'Bekor', 'Отменить'],
  'recompute': ['Қайта ҳисоблаш', 'Qayta hisoblash', 'Пересчитать'],
  'saved': ['Сақланди. Харидор нархлари янгиланди.', "Saqlandi. Xaridor narxlari yangilandi.", 'Сохранено. Цены для покупателей обновлены.'],
  'savedPartial': [
    'Сақланди, лекин нархларни янгилаш тугамади — «Қайта ҳисоблаш»ни босинг.',
    "Saqlandi, lekin narxlarni yangilash tugamadi — «Qayta hisoblash»ni bosing.",
    'Сохранено, но обновление цен не завершилось — нажмите «Пересчитать».',
  ],
  'conflict': ['Бошқа админ ўзгартирди — қайта юкланди.', "Boshqa admin o'zgartirdi — qayta yuklandi.", 'Изменено другим админом — перезагружено.'],
  'invalid': ['Нотўғри фоиз: 0–{max} %, кўпи 2 хона каср (масалан 15 ёки 2,5).', "Noto'g'ri foiz: 0–{max} %, ko'pi 2 xona kasr (masalan 15 yoki 2,5).",
    'Неверный процент: 0–{max} %, до 2 знаков после запятой (например 15 или 2,5).'],
  'loadFail': ['Юклаб бўлмади. Қайта уриниб кўринг.', "Yuklab bo'lmadi. Qayta urinib ko'ring.", 'Не удалось загрузить. Попробуйте ещё раз.'],
  'saveFail': ['Сақлаб бўлмади. Қайта уриниб кўринг.', "Saqlab bo'lmadi. Qayta urinib ko'ring.", 'Не удалось сохранить. Попробуйте ещё раз.'],
  'recomputed': ['Қайта ҳисобланди: {n} та нарх янгиланди.', 'Qayta hisoblandi: {n} ta narx yangilandi.', 'Пересчитано: обновлено цен — {n}.'],
  'stale': ['эски', 'eski', 'устар.'],
  'from': ['дан', 'dan', 'от'],
  'lvl_product': ['маҳсулот', 'mahsulot', 'товар'],
  'lvl_group': ['гуруҳ', 'guruh', 'группа'],
  'lvl_category': ['категория', 'kategoriya', 'категория'],
  'lvl_none': ['йўқ', "yo'q", 'нет'],
  'preview': ['превью', 'prevyu', 'превью'],
  'empty': ['Маҳсулот топилмади', 'Mahsulot topilmadi', 'Товары не найдены'],
  'truncated': ['Рўйхат қисқартирилди (5000 та).', "Ro'yxat qisqartirildi (5000 ta).", 'Список сокращён (5000).'],
  'sum': ['сўм', "so'm", 'сум'],
  'kg': ['/кг', '/kg', '/кг'],
  'changes': ['ўзгариш', "o'zgarish", 'изменений'],
  'noProducts': ['Маҳсулот йўқ', "Mahsulot yo'q", 'Нет товаров'],
  'confirmTitle': ['Устамани тасдиқланг', 'Ustamani tasdiqlang', 'Подтвердите наценку'],
  'confirmIntro': ['Қуйидаги маҳсулотлар янги нархни олади:', "Quyidagi mahsulotlar yangi narxni oladi:", 'Новую цену получат товары:'],
  'confirmNone': [
    'Бу даражадан фойдаланадиган маҳсулот йўқ (ҳаммасида ўз устамаси бор ёки маҳсулот йўқ).',
    "Bu darajadan foydalanadigan mahsulot yo'q (hammasida o'z ustamasi bor yoki mahsulot yo'q).",
    'Нет товаров, которые используют этот уровень (у всех своя наценка или товаров нет).',
  ],
  'confirmOk': ['Тасдиқлаш ва сақлаш', 'Tasdiqlash va saqlash', 'Подтвердить и сохранить'],
  'removed': ['олиб ташланади', 'olib tashlanadi', 'удаляется'],
  // «Сотувчилар» (эга 2026-12-08).
  'tabProducts': ['Маҳсулотлар', 'Mahsulotlar', 'Товары'],
  'tabSellers': ['Сотувчилар', 'Sotuvchilar', 'Продавцы'],
  'lvl_seller': ['сотувчи', 'sotuvchi', 'продавец'],
  'seller': ['Сотувчи', 'Sotuvchi', 'Продавец'],
  'sellerSearch': ['Қидириш (ном ёки телефон охири)', "Qidirish (nom yoki telefon oxiri)", 'Поиск (название или конец номера)'],
  'sellerOrder': ['Тартиб: маҳсулот → сотувчи → гуруҳ → категория', 'Tartib: mahsulot → sotuvchi → guruh → kategoriya',
    'Порядок: товар → продавец → группа → категория'],
  'sellerDistrict': ['Туман', 'Tuman', 'Район'],
  'sellerPhone': ['Телефон', 'Telefon', 'Телефон'],
  'sellerCounts': ['Маҳсулот / буюртма', 'Mahsulot / buyurtma', 'Товары / заказы'],
  'sellerStatus': ['Ҳолат', 'Holat', 'Статус'],
  'sellerActive': ['Фаол', 'Faol', 'Активен'],
  'sellerSuspended': ['Тўхтатилган', "To'xtatilgan", 'Приостановлен'],
  // Ҳамкорликни ўзи тугатган (ҳамкор ҳужжати status 'left'; эга 2026-12-14).
  'sellerLeft': ['Чиқиб кетган', 'Chiqib ketgan', 'Вышел из партнёрства'],
  'sellerOffer': ['Оферта', 'Oferta', 'Оферта'],
  'sellerOfferNewer': ['(янгиси бор)', '(yangisi bor)', '(есть новая)'],
  'sellerFallback': ['гуруҳдан', 'guruhdan', 'от группы'],
  'sellerLegal': ['Мақоми', 'Maqomi', 'Правовая форма'],
  'sellerStir': ['СТИР', 'STIR', 'ИНН'],
  'sellerClose': ['Ёпиш', 'Yopish', 'Закрыть'],
  'sellerMore': ['Яна юклаш', 'Yana yuklash', 'Загрузить ещё'],
  'sellerEmpty': ['Сотувчи топилмади', 'Sotuvchi topilmadi', 'Продавцы не найдены'],
  'sellerAffects': ['{n} маҳсулотга таъсир қилади', "{n} mahsulotga ta'sir qiladi", 'Затронет товаров: {n}'],
  'sellerExample': ['масалан {a} → {b}', 'masalan {a} → {b}', 'например {a} → {b}'],
  'sellerRemoveAffects': ['{n} маҳсулот гуруҳ/категория устамасига қайтади', "{n} mahsulot guruh/kategoriya ustamasiga qaytadi",
    'Товаров вернётся к наценке группы/категории: {n}'],
};

class SmMarkupAdminTab extends StatefulWidget {
  const SmMarkupAdminTab({super.key, required this.service, this.initialLang = 'uz_Cyrl'});
  final AdminSupermarketService service;
  final String initialLang;

  @override
  State<SmMarkupAdminTab> createState() => _SmMarkupAdminTabState();
}

class _SmMarkupAdminTabState extends State<SmMarkupAdminTab> {
  late String _lang = _langs.contains(widget.initialLang) ? widget.initialLang : 'uz_Cyrl';
  int _version = 0;
  int _maxBps = kSmMarkupMaxBps;
  bool _truncated = false;
  final Map<String, Map<String, int>> _saved = {'products': {}, 'groups': {}, 'categories': {}};
  final Map<String, Map<String, TextEditingController>> _edit = {'products': {}, 'groups': {}, 'categories': {}};
  List<Map<String, dynamic>> _cats = const [];
  List<Map<String, dynamic>> _rows = const [];
  final _search = TextEditingController();
  String _catFilter = '';
  String _groupFilter = '';
  bool _onlyMarked = false;
  String _view = 'products';
  bool _loaded = false;
  bool _busy = false;
  String? _msg;
  bool _msgError = false;

  void _say(String m, bool err) => setState(() { _msg = m; _msgError = err; });

  String tr(String k, [Map<String, String> args = const {}]) {
    var s = (_t[k] ?? [k, k, k])[_langs.indexOf(_lang)];
    args.forEach((a, v) => s = s.replaceAll('{$a}', v));
    return s;
  }

  String _nm(Object? names, String fb) {
    if (names is! Map) return fb;
    final v = '${names[_lang] ?? ''}'.trim();
    if (v.isNotEmpty) return v;
    final c = '${names['uz_Cyrl'] ?? ''}'.trim();
    return c.isNotEmpty ? c : fb;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    for (final m in _edit.values) {
      for (final c in m.values) {
        c.dispose();
      }
    }
    super.dispose();
  }

  List<Map<String, dynamic>> _list(Object? v) => [for (final x in (v is List ? v : const [])) if (x is Map) Map<String, dynamic>.from(x)];

  /// Гуруҳ/категория номлари (id → names) ва гуруҳдаги маҳсулотлар сони (фильтрсиз).
  Map<String, Object?> _groupNames = const {};
  Map<String, Object?> _catNames = const {};
  Map<String, int> _groupCount = const {};
  Map<String, int> _catCount = const {};

  /// Эга 2026-12-07: ҲАР қатор номли. Таклиф номи; бўш (ёки id) бўлса — гуруҳ номи + нав + қадоқ; ҳеч қачон бўш/id эмас.
  String _productName(Map<String, dynamic> r) {
    final pid = '${r['productId'] ?? ''}';
    final n = '${r['name'] ?? ''}'.trim();
    if (n.isNotEmpty && n != pid) return n;
    final gid = '${r['groupId'] ?? ''}';
    final parts = [
      _nm(_groupNames[gid], gid),
      _nm(r['varietyNames'], ''),
      '${r['packLabel'] ?? ''}'.trim(),
    ].where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? (n.isNotEmpty ? n : pid) : parts.join(' · ');
  }

  Future<void> _load() async {
    try {
      final r = await widget.service.getSmMarkup();
      if (!mounted) return;
      final m = r['markup'] is Map ? Map<String, dynamic>.from(r['markup'] as Map) : <String, dynamic>{};
      setState(() {
        _version = (m['version'] as num?)?.toInt() ?? 0;
        _maxBps = (r['maxBps'] as num?)?.toInt() ?? kSmMarkupMaxBps;
        _truncated = r['truncated'] == true;
        _cats = _list(r['categories']);
        _rows = _list(r['products']);
        _catNames = {for (final c in _cats) '${c['id']}': c['names']};
        _groupNames = {for (final c in _cats) for (final g in _list(c['groups'])) '${g['id']}': g['names']};
        final gc = <String, int>{};
        final cc = <String, int>{};
        for (final row in _rows) {
          gc['${row['groupId']}'] = (gc['${row['groupId']}'] ?? 0) + 1;
          cc['${row['categoryId']}'] = (cc['${row['categoryId']}'] ?? 0) + 1;
        }
        _groupCount = gc;
        _catCount = cc;
        for (final lvl in _saved.keys) {
          _saved[lvl] = {
            if (m[lvl] is Map)
              for (final e in (m[lvl] as Map).entries)
                if (e.value is num) '${e.key}': (e.value as num).toInt(),
          };
          for (final c in _edit[lvl]!.values) {
            c.dispose();
          }
          _edit[lvl]!.clear();
        }
        _loaded = true;
      });
    } catch (_) {
      if (mounted) _say(tr('loadFail'), true);
    }
  }

  TextEditingController _ctl(String lvl, String id) =>
      _edit[lvl]!.putIfAbsent(id, () => TextEditingController(text: smMarkupBpsText(_saved[lvl]![id]))..addListener(() => setState(() {})));

  /// Таҳрирдаги қиймат: null — бўш (юқори даража), -1 — нотўғри; таҳрир қилинмаган — сақлангани.
  int? _cur(String lvl, String id) {
    final c = _edit[lvl]![id];
    if (c == null) return _saved[lvl]![id];
    return smMarkupPercentToBps(c.text, maxBps: _maxBps);
  }

  ({int bps, String level}) _resolve(Map<String, dynamic> row) {
    final own = _cur('products', '${row['productId']}');
    if (own != null && own >= 0) return (bps: own, level: 'product');
    // Сотувчи даражаси (эга 2026-12-08): сервер ҳисоблаган `markupLevel == 'seller'` — маҳсулотдан кейин, гуруҳдан олдин.
    if (row['markupLevel'] == 'seller' && row['markupBps'] is num) return (bps: (row['markupBps'] as num).toInt(), level: 'seller');
    for (final (lvl, id, name) in [
      ('groups', '${row['groupId']}', 'group'),
      ('categories', '${row['categoryId']}', 'category'),
    ]) {
      final v = _cur(lvl, id);
      if (v != null && v >= 0) return (bps: v, level: name);
    }
    return (bps: 0, level: 'none');
  }

  List<Map<String, dynamic>> _changes() {
    final out = <Map<String, dynamic>>[];
    for (final lvl in _edit.keys) {
      for (final e in _edit[lvl]!.entries) {
        final v = smMarkupPercentToBps(e.value.text, maxBps: _maxBps);
        if (v != null && v < 0) continue;
        if (v != _saved[lvl]![e.key]) out.add({'level': lvl, 'id': e.key, 'bps': v});
      }
    }
    return out;
  }

  bool get _hasInvalid => _edit.values.any((m) => m.values.any((c) => (smMarkupPercentToBps(c.text, maxBps: _maxBps) ?? 0) < 0));

  Future<void> _save() async {
    if (_hasInvalid) return _say(tr('invalid', {'max': '${_maxBps ~/ 100}'}), true);
    final ch = _changes();
    if (ch.isEmpty) return;
    // Эга 2026-12-07: гуруҳ/категория устамаси — сақлашдан олдин қайси маҳсулотлар олиши (ҳамкор нархи → янги нарх).
    final wide = [for (final c in ch) if (c['level'] != 'products') c];
    if (wide.isNotEmpty && await _confirmWide(wide) != true) return;
    if (!mounted) return;
    setState(() { _busy = true; _msg = null; });
    try {
      final r = await widget.service.setSmMarkup(_version, ch);
      await _load();
      if (mounted) _say(tr(r['recomputeFailed'] == true ? 'savedPartial' : 'saved'), r['recomputeFailed'] == true);
    } catch (e) {
      final conflict = '$e'.contains('SETTINGS_VERSION_CONFLICT');
      if (conflict) await _load();
      if (mounted) _say(tr(conflict ? 'conflict' : 'saveFail'), true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Гуруҳ/категория ўзгариши олдидан: ўша даражадан нарх оладиган маҳсулотлар (пастроқ даражада ўз устамаси борлари эмас).
  List<Map<String, dynamic>> _affected(Map<String, dynamic> change) {
    final id = change['id'];
    final isGroup = change['level'] == 'groups';
    return [
      for (final r in _rows)
        if ((isGroup ? r['groupId'] : r['categoryId']) == id &&
            _cur('products', '${r['productId']}') == null &&
            r['markupLevel'] != 'seller' &&
            (isGroup || _cur('groups', '${r['groupId']}') == null))
          r,
    ];
  }

  Future<bool?> _confirmWide(List<Map<String, dynamic>> wide) {
    final sections = <Widget>[];
    for (final c in wide) {
      final isGroup = c['level'] == 'groups';
      final id = '${c['id']}';
      final bps = c['bps'] as int?;
      final label = '${tr(isGroup ? 'groupLevel' : 'catLevel')}:${_nm(isGroup ? _groupNames[id] : _catNames[id], id)} — '
          '${bps == null ? tr('removed') : '${smMarkupBpsText(bps)} %'}';
      final rows = _affected(c);
      sections.add(Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 4),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
      ));
      if (rows.isEmpty) {
        sections.add(Text(tr('confirmNone'), style: const TextStyle(color: Colors.black54, fontSize: 12)));
      }
      for (final r in rows) {
        final partner = (r['partnerPrice'] as num?)?.toInt() ?? 0;
        final perKg = r['weighed'] == true || r['unit'] == 'kg' ? tr('kg') : '';
        sections.add(Padding(
          key: ValueKey('smmk_confirm_row_${r['productId']}'),
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(_productName(r))),
            Text('${_money(partner)}$perKg → ', style: const TextStyle(color: Colors.black54)),
            Text('${_money(smMarkupPreviewPrice(partner, _resolve(r).bps))}$perKg', style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ));
      }
    }
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('smmk_confirm'),
        title: Text(tr('confirmTitle')),
        content: SizedBox(
          width: 560,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 440),
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                Text(tr('confirmIntro'), style: const TextStyle(color: Colors.black54)),
                ...sections,
              ]),
            ),
          ),
        ),
        actions: [
          TextButton(key: const ValueKey('smmk_confirm_cancel'), onPressed: () => Navigator.of(ctx).pop(false), child: Text(tr('reset'))),
          FilledButton(key: const ValueKey('smmk_confirm_ok'), onPressed: () => Navigator.of(ctx).pop(true), child: Text(tr('confirmOk'))),
        ],
      ),
    );
  }

  Future<void> _recompute() async {
    setState(() { _busy = true; _msg = null; });
    try {
      final r = await widget.service.recomputeSmBuyerPrices();
      await _load();
      if (mounted) _say(tr('recomputed', {'n': '${(r['updated'] as num?)?.toInt() ?? 0}'}), false);
    } catch (_) {
      if (mounted) _say(tr('saveFail'), true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _money(int v) => '${formatPrice(v)} ${tr('sum')}';

  Widget _pct(String lvl, String id, {String? hint, double width = 92}) {
    final c = _ctl(lvl, id);
    final bad = (smMarkupPercentToBps(c.text, maxBps: _maxBps) ?? 0) < 0;
    return SizedBox(
      width: width,
      child: TextField(
        key: ValueKey('smmk_${lvl}_$id'),
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        style: const TextStyle(fontSize: 13),
        decoration: InputDecoration(
          isDense: true,
          suffixText: '%',
          hintText: hint,
          errorText: bad ? '' : null,
          border: const OutlineInputBorder(),
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        ),
      ),
    );
  }

  Widget _row(Map<String, dynamic> r) {
    final partner = (r['partnerPrice'] as num?)?.toInt() ?? 0;
    final res = _resolve(r);
    final finalP = smMarkupPreviewPrice(partner, res.bps);
    final serverFinal = (r['finalPrice'] as num?)?.toInt() ?? partner;
    final isPreview = finalP != serverFinal;
    final inherited = _cur('products', '${r['productId']}') == null;
    final perKg = r['weighed'] == true || r['unit'] == 'kg';
    return Container(
      key: ValueKey('smmk_row_${r['productId']}'),
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEEEEEE)))),
      child: Row(children: [
        Expanded(
          flex: 4,
          child: Text.rich(TextSpan(children: [
            TextSpan(text: _productName(r)),
            if (r['stale'] == true) TextSpan(text: '  · ${tr('stale')}', style: const TextStyle(color: Colors.orange, fontSize: 12)),
          ])),
        ),
        Expanded(flex: 2, child: Text('${_money(partner)}${perKg ? tr('kg') : ''}', textAlign: TextAlign.right)),
        const SizedBox(width: 12),
        _pct('products', '${r['productId']}', hint: inherited && res.bps > 0 ? smMarkupBpsText(res.bps) : null),
        SizedBox(
          width: 86,
          child: Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Text(tr('lvl_${res.level}'), style: TextStyle(fontSize: 11, color: inherited ? Colors.black45 : Colors.black87)),
          ),
        ),
        Expanded(flex: 2, child: Text(_money(finalP - partner), textAlign: TextAlign.right, style: const TextStyle(color: Color(0xFF2E7D32)))),
        Expanded(
          flex: 2,
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: _money(finalP), style: const TextStyle(fontWeight: FontWeight.w700)),
              if (isPreview) TextSpan(text: '\n${tr('preview')}', style: const TextStyle(fontSize: 10, color: Colors.orange)),
            ]),
            textAlign: TextAlign.right,
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded && _msg == null) return const Center(child: CircularProgressIndicator());
    final q = _search.text.trim().toLowerCase();
    final visible = [
      for (final r in _rows)
        if ((_catFilter.isEmpty || r['categoryId'] == _catFilter) &&
            (_groupFilter.isEmpty || r['groupId'] == _groupFilter) &&
            (q.isEmpty || _productName(r).toLowerCase().contains(q)) &&
            (!_onlyMarked || _resolve(r).bps > 0))
          r,
    ];
    final byCat = <String, Map<String, List<Map<String, dynamic>>>>{};
    for (final r in visible) {
      byCat.putIfAbsent('${r['categoryId']}', () => {}).putIfAbsent('${r['groupId']}', () => []).add(r);
    }
    final groupsOfFilter = [for (final c in _cats) if (c['id'] == _catFilter) ..._list(c['groups'])];
    final pending = _changes().length;
    final children = <Widget>[];
    // Эга 2026-12-07: қидирув/«фақат устамалилар» йўқда барча гуруҳлар кўринади; маҳсулотсиз гуруҳ/категория — «Маҳсулот йўқ»
    // (бўш киритиш майдони эмас).
    final showEmpty = q.isEmpty && !_onlyMarked;
    Widget noProducts(String key) =>
        Text(tr('noProducts'), key: ValueKey(key), style: const TextStyle(fontSize: 12, color: Colors.black45, fontStyle: FontStyle.italic));
    for (final c in _cats) {
      final cid = '${c['id']}';
      if (_catFilter.isNotEmpty && cid != _catFilter) continue;
      final groups = byCat[cid];
      if (groups == null && !showEmpty) continue;
      children.add(Container(
        color: const Color(0xFFFFF3E0),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        margin: const EdgeInsets.only(top: 10),
        child: Row(children: [
          Expanded(child: Text(_nm(c['names'], cid), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
          if ((_catCount[cid] ?? 0) == 0)
            noProducts('smmk_empty_cat_$cid')
          else ...[
            Text('${tr('catLevel')}  ', style: const TextStyle(fontSize: 12)),
            _pct('categories', cid),
          ],
        ]),
      ));
      for (final g in _list(c['groups'])) {
        final gid = '${g['id']}';
        if (_groupFilter.isNotEmpty && gid != _groupFilter) continue;
        final rows = groups?[gid];
        final empty = (_groupCount[gid] ?? 0) == 0;
        if (rows == null && !(showEmpty && empty)) continue;
        children.add(Container(
          color: const Color(0xFFF7F7F7),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(children: [
            Expanded(child: Text('   ${_nm(g['names'], gid)} (${rows?.length ?? 0})', style: const TextStyle(fontWeight: FontWeight.w700))),
            if (empty)
              noProducts('smmk_empty_group_$gid')
            else ...[
              Text('${tr('groupLevel')}  ', style: const TextStyle(fontSize: 12)),
              _pct('groups', gid),
            ],
          ]),
        ));
        if (rows != null) children.addAll(rows.map(_row));
      }
    }
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('${tr('title')}  ', key: const ValueKey('smmk_title'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
          Text('(${tr('version')} $_version)', style: const TextStyle(color: Colors.black54)),
          const Spacer(),
          SegmentedButton<String>(
            key: const ValueKey('smmk_lang'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'uz_Cyrl', label: Text('Кир')),
              ButtonSegment(value: 'uz_Latn', label: Text('Lot')),
              ButtonSegment(value: 'ru', label: Text('Рус')),
            ],
            selected: {_lang},
            onSelectionChanged: (s) => setState(() => _lang = s.first),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            key: const ValueKey('smmk_recompute'),
            onPressed: _busy ? null : _recompute,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(tr('recompute')),
          ),
        ]),
        const SizedBox(height: 4),
        Text(tr('hint'), style: const TextStyle(color: Colors.black54, fontSize: 12)),
        const SizedBox(height: 8),
        // Эга 2026-12-08: «Маҳсулотлар» ёнида «Сотувчилар».
        Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<String>(
            key: const ValueKey('smmk_view'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: 'products', label: Text(tr('tabProducts'), key: const ValueKey('smmk_view_products'))),
              ButtonSegment(value: 'sellers', label: Text(tr('tabSellers'), key: const ValueKey('smmk_view_sellers'))),
            ],
            selected: {_view},
            onSelectionChanged: (s) => setState(() => _view = s.first),
          ),
        ),
        const SizedBox(height: 10),
        if (_view == 'sellers')
          Expanded(
            child: SmMarkupSellersView(
              service: widget.service,
              tr: tr,
              version: _version,
              maxBps: _maxBps,
              rows: _rows,
              onSaved: _load,
            ),
          )
        else ...[
        Row(children: [
          SizedBox(
            width: 260,
            child: TextField(
              key: const ValueKey('smmk_search'),
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search), hintText: tr('search'), border: const OutlineInputBorder()),
            ),
          ),
          const SizedBox(width: 10),
          DropdownButton<String>(
            key: const ValueKey('smmk_cat'),
            value: _catFilter,
            items: [
              DropdownMenuItem(value: '', child: Text(tr('allCats'))),
              for (final c in _cats) DropdownMenuItem(value: '${c['id']}', child: Text(_nm(c['names'], '${c['id']}'))),
            ],
            onChanged: (v) => setState(() { _catFilter = v ?? ''; _groupFilter = ''; }),
          ),
          const SizedBox(width: 10),
          if (_catFilter.isNotEmpty)
            DropdownButton<String>(
              key: const ValueKey('smmk_group'),
              value: _groupFilter,
              items: [
                DropdownMenuItem(value: '', child: Text(tr('allGroups'))),
                for (final g in groupsOfFilter) DropdownMenuItem(value: '${g['id']}', child: Text(_nm(g['names'], '${g['id']}'))),
              ],
              onChanged: (v) => setState(() => _groupFilter = v ?? ''),
            ),
          const SizedBox(width: 10),
          FilterChip(label: Text(tr('onlyMarked')), selected: _onlyMarked, onSelected: (v) => setState(() => _onlyMarked = v)),
          const Spacer(),
          if (pending > 0) Text('$pending ${tr('changes')}  ', style: const TextStyle(color: Colors.black54)),
          TextButton(onPressed: _busy || pending == 0 ? null : () => setState(() => _edit.forEach((_, m) => m.clear())), child: Text(tr('reset'))),
          FilledButton.icon(
            key: const ValueKey('smmk_save'),
            onPressed: _busy || (pending == 0 && !_hasInvalid) ? null : _save,
            icon: const Icon(Icons.save, size: 18),
            label: Text(tr('save')),
          ),
        ]),
        if (_msg != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_msg!, key: const ValueKey('smmk_msg'), style: TextStyle(color: _msgError ? Colors.red : const Color(0xFF2E7D32))),
          ),
        if (_truncated) Text(tr('truncated'), style: const TextStyle(color: Colors.orange)),
        const SizedBox(height: 8),
        Container(
          color: const Color(0xFFFAFAFA),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: DefaultTextStyle.merge(
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: Colors.black54),
            child: Row(children: [
              Expanded(flex: 4, child: Text(tr('product'))),
              Expanded(flex: 2, child: Text(tr('partnerPrice'), textAlign: TextAlign.right)),
              const SizedBox(width: 12),
              SizedBox(width: 178, child: Text(tr('markupPct'))),
              Expanded(flex: 2, child: Text(tr('markupSum'), textAlign: TextAlign.right)),
              Expanded(flex: 2, child: Text(tr('final'), textAlign: TextAlign.right)),
            ]),
          ),
        ),
        Expanded(
          child: children.isEmpty
              ? Center(child: Text(tr('empty')))
              : ListView(key: const ValueKey('smmk_list'), children: children),
        ),
        ],
      ]),
    );
  }
}
