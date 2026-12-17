import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/utils/formatters.dart';
import '../profile/screens/profile_screen.dart';
import '../profile/screens/wallet_screen.dart';
import 'models/assistant_status.dart';
import 'screens/assistant_chat_screen.dart';
import 'services/assistant_service.dart';
import 'widgets/assistant_gpt_colors.dart';
import 'widgets/assistant_pro_sheet.dart' show assistantBuyConfirmText;
import '../../core/theme/ava_tokens.dart';

/// Home'даги «AVA AI» тугмаси — кириш нуқтаси (эга қарори, 2026-09-21/22; С5, 2026-12-15):
///
/// 1. Рўйхатдан ўтмаган (телефон йўқ) — тарифлар + рўйхатдан ўтиш тавсияси (AVA чат серверда телефон талаб қилади).
/// 2. Рўйхатдан ўтган — тўғридан AVA AI чат. Ташқи ChatGPT иловасини танлаш олиб ташланди (С5, эга 2026-12-15).
///
/// Тариф (эга қарори, 2026-11-17; аввалги «бир марталик → доимий» бекор): оддий — бепул
/// 10 хабар/кун; AVA AI Plus (чат + нарх қидириш) — 25 000 сўм ТЎЛОВ ПАЙТИДАН 10 КУН (кунлар — сервер пакетидан)
/// (ҳамёндан, `assistantBuyPackage` `d10` пакети). Фаол бўлса «… гача фаол», тугаса яна «Тўлаш».
/// Дизайн — ChatGPT услуби ([GptColors], Inter).
Future<void> openAssistantEntry(
  BuildContext context, {
  required String phone,
  required Future<void> Function(Widget screen) push,
}) async {
  final registered = phoneDigits(phone).length >= 9;
  final service = AssistantService();
  if (registered) {
    // С5 (эга 2026-12-15): ташқи ChatGPT танлови йўқ — тўғридан AVA AI. `assistantGetStatus` — БИР МАРТА (аудит
    // 12-07): чат шу натижани ишлатади; хато → null, чат ўзи қайта сўрайди.
    await push(AssistantChatScreen(phone: phone, service: service, initialStatus: assistantStatusOrNull(service)));
    return;
  }

  final choice = await showModalBottomSheet<_EntryChoice>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => AssistantEntrySheet(registered: registered, service: service),
  );
  if (!context.mounted || choice == null) return;
  // Варақа энди фақат рўйхатдан ўтмаганга очилади (С5) — `ava`/`paid`/`topUp` рўйхатдан ўтган режимники.
  switch (choice) {
    case _EntryChoice.ava:
      await push(AssistantChatScreen(phone: phone, service: service));
    case _EntryChoice.paid:
      // Тўловдан кейин ҳолат ўзгарди — чат янгисини сўрайди (эски натижа узатилмайди).
      await push(AssistantChatScreen(phone: phone, service: service));
    case _EntryChoice.register:
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const ProfileScreen()),
      );
    case _EntryChoice.topUp:
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => WalletScreen(phone: phone)),
      );
  }
}

enum _EntryChoice { ava, paid, register, topUp }

/// `assistantGetStatus` натижаси; хато бўлса `null` (кутувчи хатони ушлаши шарт эмас).
Future<AssistantStatus?> assistantStatusOrNull(AssistantService service) async {
  try {
    return await service.getStatus();
  } catch (e) {
    debugPrint('[Assistant] ASSISTANT_STATUS_FAILED: $e');
    return null;
  }
}

/// Эркин AI чат очиқми — ЯГОНА қоида (эга 2026-12-17: савол-жавоб APK 149 кунидан ёпилади): фақат сервер калити
/// ёқиқ бўлса (`assistantGetStatus.enabled` = `settings/assistant.enabled`). Ҳолат йўқ (хато; эски сервер меҳмонга
/// бермайди) — ёпиқ. Робот варақаси (`avaQuickAiVisible`) ва [AssistantChatGate] («＋» «AVA AI», «chatgpt» плиткаси) — шу қоида.
bool assistantChatOpen(AssistantStatus? s) => s?.enabled == true;

/// «＋» менюсидаги «AVA AI» ва «Барча хизматлар»даги «chatgpt» плиткаси — робот варақасидаги ЎША сервер калити
/// ([assistantChatOpen], эга 2026-12-17): калит ўчиқ бўлса улар КЎРИНМАЙДИ («ўчирилган» деб эмас). Ҳолат сеансда бир
/// марта сўралади (37-банд: ҳар чизишда callable йўқ), тортиб янгилашда қайта ([load] `force`); робот варақаси ҳар
/// очилишда ўзи сўрайверади. Ҳолат ҳали келмаган ёки хато — кўринмайди (робот варақаси каби).
/// Эга 2026-12-17 («кўрсатилаверсин»): меҳмонга ҳам — калит ёқиқ бўлса кўринади, босилса [openAssistantEntry] меҳмон
/// варақаси (рўйхатдан ўтиш; чат серверда телефон талаб қилади). Меҳмон ҳолати — ўша `assistantGetStatus` (сервер
/// телефонсизга фақат `enabled` қайтаради); сервер буни бермаса (эски сервер — `permission-denied`) — меҳмонга кўринмайди.
class AssistantChatGate {
  AssistantChatGate._();

  /// Меҳмон ҳолати калити (рақам ўрнида).
  static const _guest = 'guest';

  static AssistantStatus? _status;

  /// Ҳолат кимники: рақам (≥ 9), [_guest] ёки '' (ҳали сўралмаган).
  static String _key = '';
  static Future<bool>? _inFlight;
  static String _inFlightKey = '';

  static String _keyOf(String phone) {
    final p = phoneDigits(phone);
    return p.length >= 9 ? p : _guest;
  }

  /// Кириш нуқталари кўринадими — охирги маълум ҳолат бўйича.
  static bool get open => _key.isNotEmpty && assistantChatOpen(_status);

  /// [phone] (бўш ёки < 9 рақам — меҳмон) учун ҳолат олинганми (хато бўлса — йўқ, кейинги чақирув қайта сўрайди).
  static bool loadedFor(String phone) => _keyOf(phone) == _key && _status != null;

  /// Ҳолатни сўрайди — шу фойдаланувчи (рақам ёки меҳмон) учун ҳали олинмаган (ёки [force]) бўлса; бир вақтда битта
  /// сўров. Рақам алмашса (чиқиб кетди — меҳмон) — аввалги ҳолат унутилади. Хато (`null`) охирги маълум ҳолатни
  /// бузмайди. [fetch] — тест учун (сукут `assistantGetStatus`). Натижа — [open].
  static Future<bool> load(String phone, {bool force = false, Future<AssistantStatus?> Function()? fetch}) {
    final p = _keyOf(phone);
    if (p != _key) {
      _key = p;
      _status = null;
    }
    if (_status != null && !force) return Future.value(open);
    final pending = _inFlight;
    if (pending != null && _inFlightKey == p) return pending;
    _inFlightKey = p;
    late final Future<bool> f;
    f = Future<AssistantStatus?>.microtask(fetch ?? () => assistantStatusOrNull(AssistantService()))
        .catchError((Object e) {
          debugPrint('[Assistant] ASSISTANT_GATE_FAILED: $e');
          return null;
        })
        .then((s) {
          if (s != null && p == _key) _status = s;
          return open;
        })
        .whenComplete(() {
          if (identical(_inFlight, f)) _inFlight = null;
        });
    _inFlight = f;
    return f;
  }

  /// Тест учун: сеанс ҳолатини тозалайди.
  @visibleForTesting
  static void resetForTest() {
    _status = null;
    _key = '';
    _inFlight = null;
    _inFlightKey = '';
  }
}

/// Муддатли Plus нархи — сервер default'и билан бир хил (ҳақиқий нарх
/// статусдан келади; бу фақат рўйхатдан ўтмаганларга кўрсатиш учун).
const _kPassPriceFallback = 25000;

/// Пасс муддати (кун) — рўйхатдан ўтмаганлар учун; ҳақиқий қиймат сервер пакетидан (эга 2026-11-17: 10 кун).
const _kPassDaysFallback = 10;

/// Кириш варақаси. Рўйхатдан ўтган фойдаланувчига Plus таклифи («… сўм · Тўлаш») ФАҚАТ ҳолат маълум бўлгач
/// кўрсатилади (аудит 12-07: ҳолат 6.8 с юкланар, шу орада ТЎЛАГАН фойдаланувчи ҳам «Тўлаш»ни кўрарди): юкланаётганда
/// — «Юкланмоқда…»; ҳолат олинмаса — тариф қатори йўқ (чат ўзи қайта сўрайди).
class AssistantEntrySheet extends StatefulWidget {
  const AssistantEntrySheet({
    super.key,
    required this.registered,
    this.status,
    this.service,
  });

  final bool registered;

  /// Кириш нуқтаси сўраган ҳолат (чат ҳам шуни олади). `null` ва рўйхатдан ўтган — варақа ўзи сўрайди.
  final Future<AssistantStatus?>? status;
  final AssistantService? service;

  @override
  State<AssistantEntrySheet> createState() => _AssistantEntrySheetState();
}

class _AssistantEntrySheetState extends State<AssistantEntrySheet> {
  late final AssistantService _service = widget.service ?? AssistantService();
  AssistantStatus? _status;
  bool _statusLoading = false;
  bool _paying = false;

  bool get registered => widget.registered;

  @override
  void initState() {
    super.initState();
    if (registered) _loadStatus();
  }

  Future<void> _loadStatus() async {
    _statusLoading = true;
    final s = await (widget.status ?? assistantStatusOrNull(_service));
    if (!mounted) return;
    setState(() {
      _status = s;
      _statusLoading = false;
    });
  }

  AssistantPackage? get _passPkg => _status?.passPackage;

  int get _price => _passPkg?.price ?? _kPassPriceFallback;

  void _snack(String text, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), action: action));
  }

  /// Тўлаш: тасдиқ → ҳамёндан ечиш → чатни очиш.
  Future<void> _pay() async {
    if (_paying) return;
    final pkg = _passPkg;
    if (pkg == null) {
      _snack(context.tr('assistant_err_unavailable'));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('assistant_pro_sheet_title')),
        content: Text(assistantBuyConfirmText(ctx, pkg)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('assistant_pay')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _paying = true);
    try {
      await _service.buyPackage(pkg.id);
      if (!mounted) return;
      Navigator.pop(context, _EntryChoice.paid);
    } on AssistantException catch (err) {
      if (!mounted) return;
      setState(() => _paying = false);
      if (err.isInsufficientBalance) {
        final bal = (err.details['balance'] as num?)?.toInt();
        _snack(
          bal == null
              ? context.tr('assistant_insufficient')
              : '${context.tr('assistant_insufficient')} (${context.trMsg('assistant_balance', params: {'amount': formatPrice(bal)})})',
          action: SnackBarAction(
            label: context.tr('assistant_topup'),
            onPressed: () {
              if (mounted) Navigator.pop(context, _EntryChoice.topUp);
            },
          ),
        );
      } else {
        _snack(context.tr('assistant_err_unavailable'));
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _paying = false);
      _snack(context.tr('assistant_err_unavailable'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = GptColors.of(context);
    final paid = _status?.pro == true;
    final until = _status?.paidUntil;
    final unlimited = _status?.unlimited == true;
    final bottom = MediaQuery.paddingOf(context).bottom;
    // Катта тизим шрифтида ҳам ихчам қолсин (ChatGPT варақалари каби).
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(textScaler: mq.textScaler.clamp(maxScaleFactor: 1.1)),
      child: Container(
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + bottom),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height -
            MediaQuery.paddingOf(context).top -
            24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: c.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            // Сарлавҳа
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: c.sendBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.auto_awesome_rounded, color: c.sendFg, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.tr('home_module_chatgpt'),
                        style: GoogleFonts.inter(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: c.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        registered
                            ? context.tr('assistant_choose_title')
                            : context.tr('assistant_guest_title'),
                        style: GoogleFonts.inter(fontSize: 12.5, color: c.subtle),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // AVA AI картаси + тарифлар — картанинг ўзи босилади (тугмасиз).
            Material(
              color: c.bubble,
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: registered
                  ? () => Navigator.pop(context, _EntryChoice.ava)
                  : null,
              child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.tr('assistant_choose_ava_desc'),
                          style: GoogleFonts.inter(
                              fontSize: 13, color: c.text, height: 1.35),
                        ),
                      ),
                      if (registered) ...[
                        const SizedBox(width: 6),
                        Icon(Icons.chevron_right_rounded, color: c.subtle),
                      ],
                    ],
                  ),
                  if (registered && _statusLoading) ...[
                    const SizedBox(height: 8),
                    Divider(height: 1, color: c.border),
                    const SizedBox(height: 10),
                    Row(
                      key: const ValueKey('assistant_entry_status_loading'),
                      children: [
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: c.subtle),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          context.tr('loading'),
                          style: GoogleFonts.inter(fontSize: 13, color: c.subtle, height: 1.35),
                        ),
                      ],
                    ),
                  ] else if (!registered || _status != null) ...[
                  const SizedBox(height: 8),
                  Divider(height: 1, color: c.border),
                  const SizedBox(height: 10),
                  // Муддатли Plus (кунлар — сервер пакетидан): жумла + кичик тугма (ChatGPT'дек ихчам); фаол бўлса — «… гача фаол».
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          registered && paid && unlimited
                              ? context.tr('assistant_pro_unlimited')
                              : registered && paid && until != null
                                  ? context.trMsg('assistant_pro_until',
                                      params: {'date': formatDateShort(until)})
                                  : context.trMsg('assistant_pass_text', params: {
                                      'price': formatPrice(_price),
                                      'days': '${_passPkg?.days ?? _kPassDaysFallback}',
                                    }),
                          key: const ValueKey('assistant_entry_plan_text'),
                          style: GoogleFonts.inter(
                              fontSize: 13, color: c.text, height: 1.35),
                        ),
                      ),
                      const SizedBox(width: 10),
                      if (registered && paid)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: AvaLight.okSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.check_rounded,
                                  size: 14, color: AvaLight.ok),
                              const SizedBox(width: 4),
                              Text(
                                context.tr(unlimited ? 'assistant_paid' : 'assistant_active'),
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AvaLight.ok,
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (registered && _status != null)
                        SizedBox(
                          height: 32,
                          child: FilledButton(
                            key: const ValueKey('assistant_entry_pay'),
                            onPressed: _paying ? null : _pay,
                            style: FilledButton.styleFrom(
                              backgroundColor: c.sendBg,
                              foregroundColor: c.sendFg,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: const StadiumBorder(),
                            ),
                            child: _paying
                                ? SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: c.sendFg),
                                  )
                                : Text(
                                    context.tr('assistant_pay'),
                                    style: GoogleFonts.inter(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600),
                                  ),
                          ),
                        ),
                    ],
                  ),
                  ],
                  if (!registered) ...[
                    const SizedBox(height: 10),
                    Text(
                      context.tr('assistant_guest_note'),
                      style: GoogleFonts.inter(
                          fontSize: 12.5, color: c.subtle, height: 1.35),
                    ),
                  ],
                  if (!registered) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 44,
                      child: FilledButton(
                        onPressed: () =>
                            Navigator.pop(context, _EntryChoice.register),
                        style: FilledButton.styleFrom(
                          backgroundColor: c.sendBg,
                          foregroundColor: c.sendFg,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: Text(
                          context.tr('assistant_guest_register'),
                          style: GoogleFonts.inter(
                              fontSize: 14.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
