import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/formatters.dart';
import '../../profile/screens/wallet_screen.dart';
import '../agent/ava_ai_contract.dart';
import '../floating/ava_bubble_controller.dart' show AvaBubbleScope;
import '../models/assistant_chat_context.dart';
import '../models/assistant_conversation.dart';
import '../models/assistant_message.dart';
import '../models/assistant_status.dart';
import '../services/assistant_service.dart';
import '../widgets/assistant_drawer.dart';
import '../widgets/assistant_gpt_colors.dart';
import '../widgets/assistant_pro_sheet.dart';
import '../widgets/cards/ava_cards_view.dart';
import 'assistant_memory_screen.dart';
import 'price_search_screen.dart';

/// «AVA ёрдамчиси» — илова ичидаги AI чат (В-1).
///
/// Кўриниш — расмий ChatGPT мобил иловаси услубида (эга талаби,
/// 2026-09-22): оқ/қора фон, фойдаланувчи хабари — кулранг думалоқ
/// пуфакча ўнгда, ёрдамчи жавоби — пуфакчасиз Markdown матн, pill input +
/// доира "юқорига стрелка" тугмаси, жавоб "ёзилаётгандек" очилади.
/// ChatGPT'нинг Söhne шрифти проприетар — энг яқин очиқ шрифт Inter.
///
/// Суҳбатлар ChatGPT каби алоҳида (`assistant_conversations`), чап панел
/// ([AssistantDrawer]); «Янги суҳбат» эскисини ўчирмайди; экран ҳар сафар
/// янги суҳбатдан бошланади. Юбориш — `assistantChat` callable. Лимит/Plus
/// ҳолати серверда ([AssistantStatus]).
class AssistantChatScreen extends StatefulWidget {
  const AssistantChatScreen({
    super.key,
    required this.phone,
    this.service,
    this.initialStatus,
    this.initialPrompt,
    this.initialContext,
  });

  final String phone;

  /// Кириш нуқтаси билан бир хил сервис (бўлмаса — янги).
  final AssistantService? service;

  /// Кириш нуқтаси аллақачон сўраган `assistantGetStatus` (иккинчи марта чақирилмайди, аудит 12-07).
  /// `null` натижа (хато) — экран ўзи бир марта қайта сўрайди.
  final Future<AssistantStatus?>? initialStatus;

  /// AI пуфакчадан (эга 2026-12-13): танланган/ёзилган савол — ҳолат маълум бўлгач БИР марта ўзи юборилади
  /// (лимит тугаган бўлса — одатдагидек Pro варақаси). `null` — бўш суҳбат.
  final String? initialPrompt;

  /// Робот варақасидан (эга 2026-12-15, шартнома v1 §1): қайси экрандан келди — модул, мавзу, фаол туман. Ҳар
  /// юборишда `context` сифатида кетади (сервер қайта текширади). `null` — фақат фаол туман ([GeoContext]).
  final AssistantChatContext? initialContext;

  @override
  State<AssistantChatScreen> createState() => _AssistantChatScreenState();
}

class _AssistantChatScreenState extends State<AssistantChatScreen> {
  late final AssistantService _service = widget.service ?? AssistantService();
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final _focus = FocusNode();
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  /// Фаол суҳбат; `null` — янги (бўш) суҳбат, биринчи хабарда сервер яратади.
  String? _convId;
  String _convTitle = '';
  bool _convLoaded = false;
  String? _titleSubId;
  StreamSubscription<AssistantConversation?>? _titleSub;

  /// Хабарлар оқими state'да (аудит 12-07): аввал build() ичида яратиларди — ҳар ҳарф ва typewriter'нинг
  /// ҳар қадамида (~33/с) Firestore listener қайта очиларди.
  Stream<List<AssistantMessage>>? _messages;
  String? _messagesConvId;

  /// Тезлик аудити 2-тўлқин (эга 2026-12-15): энг янги [AssistantService.messagesPageSize] та хабар;
  /// «Олдинги хабарлар» ойнани бир бетга кенгайтиради (аввал ҳар очилишда 400 та).
  int _messagesLimit = AssistantService.messagesPageSize;
  int? _messagesLimitUsed;

  /// Охирги марта пастга суриб қўйилган хабар — фақат янги хабар келганда пастга сурилади
  /// («Олдинги хабарлар» юклангач экран пастга сакрамайди).
  String? _scrolledEndId;

  Stream<List<AssistantMessage>> _messagesFor(String convId) {
    if (_messages == null || _messagesConvId != convId || _messagesLimitUsed != _messagesLimit) {
      _messagesConvId = convId;
      _messagesLimitUsed = _messagesLimit;
      _messages = _service.watchMessages(_uid, convId, limit: _messagesLimit);
    }
    return _messages!;
  }

  AssistantStatus? _status;
  bool _sending = false;
  AssistantMessage? _pendingUser;

  /// Typewriter: серверда сақланган жавоб id → тўлиқ матн. Очилиш эффекти ўз виджетида
  /// ([_TypewriterMessage]) — бутун экран ҳар 30 мс да қайта қурилмайди (тезлик аудити 2-тўлқин).
  String? _revealId;
  String _revealFull = '';

  /// Юбориш пайтида экранда бўлган хабар id'лари: сервердан келган ЯНГИ
  /// жавоб typewriter бошлангунча яширилади (акс ҳолда бутун матн бир зумда
  /// кўриниб, кейин қайта «ёзила» бошлайди).
  Set<String> _idsBeforeSend = const {};
  bool _awaitReveal = false;

  /// Охирги snapshot (улашиш/нусхалаш учун).
  List<AssistantMessage> _lastMessages = const [];

  /// Жавобдаги карточкалар (хабар id → карточкалар): хабар ҳужжатида карточка бўлмаса шу кўрсатилади; ҳужжатдагиси
  /// (сервер ҳолати билан) устун.
  final Map<String, List<AvaCard>> _liveCards = {};

  String get _uid => phoneDigits(widget.phone);

  /// `assistantChat.context`: экран модули/мавзуси (робот варақасидан) + фаол туман (варақа узатгани, бўлмаса —
  /// ҳозирги [GeoContext.active]). Шахсий маълумот йўқ.
  AssistantChatContext _chatContext() {
    final base = widget.initialContext ?? const AssistantChatContext();
    final passed = base.activeDistrictId?.trim() ?? '';
    return base.withDistrict(passed.isNotEmpty ? passed : GeoContext.active.districtId);
  }

  /// Карточка тугмаси натижаси → сервер (хатоси фақат логга).
  Future<void> _cardResult(AvaCardRef ref, String result, {String? refId, String? errorCode}) =>
      _service.cardResult(ref, result, refId: refId, errorCode: errorCode);

  /// Ёрдамчи хабари остидаги карточкалар; йўқ — `null`.
  Widget? _cardsFor(AssistantMessage m) {
    final cards = m.cards.isNotEmpty ? m.cards : (_liveCards[m.id] ?? const <AvaCard>[]);
    final conv = _convId;
    if (cards.isEmpty || conv == null) return null;
    return AvaCardsView(
      key: ValueKey('assistant_cards_${m.id}'),
      cards: cards,
      conversationId: conv,
      messageId: m.id,
      onResult: _cardResult,
    );
  }

  @override
  void initState() {
    super.initState();
    // Композитор ўзи [ValueListenableBuilder] билан қайта чизилади — ҳар ҳарфда бутун экран эмас.
    final initial = widget.initialStatus;
    final statusReady = initial != null ? _useInitialStatus(initial) : _refreshStatus();
    final prompt = widget.initialPrompt?.trim() ?? '';
    if (prompt.isNotEmpty) {
      unawaited(statusReady.then((_) {
        if (mounted) _send(prompt);
      }));
    }
    // ChatGPT каби: экран ҳар сафар янги (бўш) суҳбатдан бошланади;
    // эскилари чап панелда.
    _convLoaded = true;
  }

  Future<void> _useInitialStatus(Future<AssistantStatus?> initial) async {
    final s = await initial;
    if (!mounted) return;
    if (s == null) {
      await _refreshStatus();
    } else {
      setState(() => _status = s);
    }
  }

  void _openConversation(AssistantConversation conv) {
    setState(() {
      _convId = conv.id;
      _convTitle = conv.title;
      _revealId = null;
      _messagesLimit = AssistantService.messagesPageSize;
      _scrolledEndId = null;
    });
    _scrollToEnd(animate: false);
  }

  /// «Олдинги хабарлар»: ойна бир бетга кенгаяди (хабарларни фақат сервер ёзади — бирлаштириш шарт эмас).
  void _loadOlderMessages() {
    setState(() => _messagesLimit += AssistantService.messagesPageSize);
  }

  @override
  void dispose() {
    _titleSub?.cancel();
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _refreshStatus() async {
    try {
      final s = await _service.getStatus();
      if (mounted) setState(() => _status = s);
    } catch (_) {
      // Статус — фақат кўрсатиш учун; юбориш барибир серверда текширилади.
    }
  }

  void _scrollToEnd({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      final target = _scrollCtrl.position.maxScrollExtent;
      if (animate) {
        _scrollCtrl.animateTo(
          target,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      } else {
        _scrollCtrl.jumpTo(target);
      }
    });
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// ChatGPT каби жавобни бўлак-бўлак очиш (сервер бутун матнни қайтаради). Чақирувчи кейин setState қилади.
  void _startReveal(String id, String full) {
    _revealId = id;
    _revealFull = full;
  }

  void _onRevealDone() {
    if (mounted) setState(() => _revealId = null);
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _inputCtrl.text).trim();
    if (text.isEmpty || _sending) return;

    final s = _status;
    if (s != null && !s.pro && s.remainingToday <= 0) {
      await _openProSheet(limitReached: true);
      return;
    }

    _inputCtrl.clear();
    setState(() {
      _sending = true;
      _awaitReveal = true;
      _idsBeforeSend = _lastMessages.map((m) => m.id).toSet();
      _pendingUser = AssistantMessage.localUser(text);
    });
    _scrollToEnd();

    try {
      final reply = await _service.send(
        text,
        conversationId: _convId,
        lang: context.contentLang,
        context: _chatContext(),
      );
      if (!mounted) return;
      setState(() {
        _status = reply.status;
        if (reply.cards.isNotEmpty && reply.messageId.isNotEmpty) _liveCards[reply.messageId] = reply.cards;
        if (_convId != reply.conversationId) {
          _convId = reply.conversationId;
          _convTitle = '';
        }
      });
      _startReveal(reply.messageId, reply.reply);
      setState(() => _awaitReveal = false);
    } on AssistantException catch (e) {
      if (!mounted) return;
      _inputCtrl.text = text;
      if (e.isDailyLimit) {
        await _refreshStatus();
        await _openProSheet(limitReached: true);
      } else {
        _snack(_errorText(e));
      }
    } catch (_) {
      if (!mounted) return;
      _inputCtrl.text = text;
      _snack(context.tr('assistant_err_unavailable'));
    } finally {
      if (mounted) {
        setState(() {
          _sending = false;
          _awaitReveal = false;
          _pendingUser = null;
        });
      }
    }
  }

  String _errorText(AssistantException e) {
    switch (e.code) {
      case 'too_fast':
        return context.tr('assistant_err_too_fast');
      case 'assistant_disabled':
        return context.tr('assistant_err_disabled');
      case 'text_too_long':
        return context.tr('assistant_err_too_long');
      default:
        return context.tr('assistant_err_unavailable');
    }
  }

  /// «Нарх қидириш» (Plus). Plus йўқ — аввал Plus варақаси (изоҳ билан); олинса — экран очилади.
  Future<void> _openPriceSearch() async {
    var s = _status;
    if (s == null) {
      await _refreshStatus();
      s = _status;
    }
    if (!mounted || s == null) return;
    if (!s.pro) {
      await _openProSheet(priceSearchRequired: true);
      if (!mounted || _status?.pro != true) return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PriceSearchScreen(
          phone: widget.phone,
          service: _service,
          onPlusRequired: () async {
            await _refreshStatus();
            if (mounted) await _openProSheet(priceSearchRequired: true);
          },
        ),
      ),
    );
  }

  Future<void> _openProSheet({bool limitReached = false, bool priceSearchRequired = false}) async {
    AssistantStatus? status = _status;
    if (status == null) {
      try {
        status = await _service.getStatus();
      } catch (_) {
        if (!mounted) return;
        _snack(context.tr('assistant_err_unavailable'));
        return;
      }
    }
    if (!mounted) return;
    final sheetStatus = status;
    final result = await showModalBottomSheet<AssistantPurchaseResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AssistantProSheet(
        status: sheetStatus,
        service: _service,
        limitReached: limitReached,
        priceSearchRequired: priceSearchRequired,
        onTopUp: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => WalletScreen(phone: widget.phone)),
        ),
      ),
    );
    if (result != null && mounted) {
      _snack(context.trMsg('assistant_purchased',
          params: {'date': formatDateShort(result.paidUntil)}));
      await _refreshStatus();
    }
  }

  /// ChatGPT каби: эски суҳбат сақланади, янги бўш суҳбат очилади.
  void _newChat() {
    setState(() {
      _convId = null;
      _convTitle = '';
      _revealId = null;
      _pendingUser = null;
      _messages = null;
      _messagesConvId = null;
      _messagesLimit = AssistantService.messagesPageSize;
      _scrolledEndId = null;
    });
  }

  /// Сарлавҳа — суҳбат ҳужжатидан (trigger 1–3 с кейин ёзади). Фақат шу ҳужжат тингланади
  /// (аввал сарлавҳа учун 300 та суҳбат рўйхати ўқиларди).
  void _syncTitle(AsyncSnapshot<List<AssistantMessage>> snap) {
    final id = _convId;
    if (id == null || _titleSubId == id) return;
    _titleSubId = id;
    _titleSub?.cancel();
    _titleSub = _service.watchConversation(_uid, id).listen((conv) {
      if (conv != null && mounted && conv.id == _convId && conv.title != _convTitle) {
        setState(() => _convTitle = conv.title);
      }
    });
  }

  PopupMenuItem<String> _menuItem(
    BuildContext ctx,
    String value,
    IconData icon,
    String label, {
    Color? color,
  }) {
    final c = GptColors.of(ctx);
    return PopupMenuItem<String>(
      value: value,
      height: 44,
      child: Row(
        children: [
          Icon(icon, size: 20, color: color ?? c.text),
          const SizedBox(width: 12),
          Text(label, style: GoogleFonts.inter(fontSize: 15, color: color ?? c.text)),
        ],
      ),
    );
  }

  /// Суҳбат матни (улашиш/нусхалаш учун) — ChatGPT экспорти услубида.
  String _transcript() {
    final b = StringBuffer();
    if (_convTitle.isNotEmpty) b.writeln('# $_convTitle\n');
    for (final m in _lastMessages) {
      b.writeln(m.isUser
          ? '**${context.tr('passenger_map_you')}:**'
          : '**${context.tr('assistant_title')}:**');
      b.writeln(m.text.trim());
      b.writeln();
    }
    return b.toString().trim();
  }

  Future<void> _onMenu(String action) async {
    switch (action) {
      case 'share':
        final text = _transcript();
        if (text.isNotEmpty) await Share.share(text);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: _transcript()));
        if (mounted) _snack(context.tr('assistant_copied'));
      case 'rename':
        await _renameCurrent();
      case 'delete':
        await _deleteCurrent();
      case 'memory':
        _openMemory();
      case 'pro':
        await _openProSheet();
      case 'price_search':
        await _openPriceSearch();
    }
  }

  Future<void> _renameCurrent() async {
    final id = _convId;
    if (id == null) return;
    final ctrl = TextEditingController(text: _convTitle);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('assistant_rename')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text(ctx.tr('save')),
          ),
        ],
      ),
    );
    if (title == null || title.isEmpty || title == _convTitle) return;
    try {
      await _service.renameConversation(id, title);
      if (mounted) setState(() => _convTitle = title);
    } catch (_) {
      if (mounted) _snack(context.tr('assistant_err_unavailable'));
    }
  }

  Future<void> _deleteCurrent() async {
    final id = _convId;
    if (id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('delete')),
        content: Text(ctx.tr('assistant_delete_confirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.tr('cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE53935)),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _service.deleteConversation(id);
      if (mounted) _newChat();
    } catch (_) {
      if (mounted) _snack(context.tr('assistant_err_unavailable'));
    }
  }

  void _openMemory() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AssistantMemoryScreen(uid: _uid, service: _service),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = GptColors.of(context);
    final s = _status;
    final String? subtitle;
    if (s == null) {
      subtitle = null;
    } else if (s.unlimited || s.lifetime || (s.pro && s.paidUntil == null)) {
      subtitle = context.tr('assistant_pro_unlimited');
    } else if (s.pro) {
      subtitle = context.trMsg('assistant_pro_until',
          params: {'date': formatDateShort(s.paidUntil)});
    } else {
      subtitle = context.trMsg('assistant_free_left',
          params: {'count': '${s.remainingToday}'});
    }

    // AI чатнинг ўзида пуфакча кўринмайди (эга 2026-12-13).
    return AvaBubbleScope(hidden: true, child: Theme(
      data: Theme.of(context).copyWith(
        textTheme: GoogleFonts.interTextTheme(Theme.of(context).textTheme),
      ),
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: c.bg,
        drawer: AssistantDrawer(
          uid: _uid,
          service: _service,
          activeId: _convId,
          onNewChat: () {
            Navigator.pop(context);
            _newChat();
          },
          onOpen: (conv) {
            Navigator.pop(context);
            _openConversation(conv);
          },
          onOpenMemory: () {
            Navigator.pop(context);
            _openMemory();
          },
        ),
        appBar: AppBar(
          backgroundColor: c.bg,
          surfaceTintColor: Colors.transparent,
          foregroundColor: c.text,
          // Илова темаси AppBar иконкаларини оқ қилади (яшил AppBar учун) —
          // ChatGPT'нинг оқ фонида кўринмай қолади, шунинг учун аниқ берамиз.
          iconTheme: IconThemeData(color: c.text),
          actionsIconTheme: IconThemeData(color: c.text),
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: false,
          titleSpacing: 0,
          leading: IconButton(
            icon: Icon(Icons.menu_rounded, color: c.text),
            onPressed: () => _scaffoldKey.currentState?.openDrawer(),
          ),
          title: InkWell(
            onTap: () => _openProSheet(),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _convTitle.isNotEmpty
                        ? _convTitle
                        : context.tr('assistant_title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: c.text,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: c.subtle,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            if (s != null && !s.pro)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: TextButton(
                  onPressed: () => _openProSheet(),
                  style: TextButton.styleFrom(
                    foregroundColor: c.text,
                    backgroundColor: c.bubble,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    minimumSize: const Size(0, 34),
                  ),
                  child: Text(
                    context.tr('assistant_pro_button'),
                    style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            if (s != null && s.priceSearchEnabled)
              IconButton(
                key: const ValueKey('assistant_price_search_btn'),
                tooltip: context.tr('ps_title'),
                icon: Icon(Icons.price_check_rounded, size: 24, color: c.text),
                onPressed: _openPriceSearch,
              ),
            IconButton(
              tooltip: context.tr('assistant_new_chat'),
              icon: Icon(Icons.edit_square, size: 22, color: c.text),
              onPressed: _newChat,
            ),
            PopupMenuButton<String>(
              tooltip: '',
              icon: Icon(Icons.more_horiz_rounded, color: c.text),
              color: c.bg,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: c.border),
              ),
              onSelected: _onMenu,
              itemBuilder: (ctx) => [
                if (_convId != null) ...[
                  _menuItem(ctx, 'share', Icons.ios_share_rounded,
                      ctx.tr('assistant_share')),
                  _menuItem(ctx, 'copy', Icons.copy_rounded,
                      ctx.tr('assistant_copy_chat')),
                  _menuItem(ctx, 'rename', Icons.drive_file_rename_outline,
                      ctx.tr('assistant_rename')),
                  const PopupMenuDivider(),
                ],
                _menuItem(ctx, 'memory', Icons.psychology_outlined,
                    ctx.tr('assistant_memory')),
                _menuItem(ctx, 'pro', Icons.workspace_premium_rounded,
                    ctx.tr('assistant_pro_sheet_title')),
                if (s != null && s.priceSearchEnabled)
                  _menuItem(ctx, 'price_search', Icons.price_check_rounded,
                      ctx.tr('ps_title')),
                if (_convId != null) ...[
                  const PopupMenuDivider(),
                  _menuItem(ctx, 'delete', Icons.delete_outline,
                      ctx.tr('delete'),
                      color: const Color(0xFFE53935)),
                ],
              ],
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: !_convLoaded
                  ? const SizedBox.shrink()
                  : _convId == null
                  ? (_sending
                      ? ListView(
                          controller: _scrollCtrl,
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                          children: [
                            if (_pendingUser != null)
                              _UserBubble(text: _pendingUser!.text),
                            const _ThinkingDot(),
                          ],
                        )
                      : _EmptyState(onTap: (q) => _send(q), onPriceSearch: (_status?.priceSearchEnabled ?? false) ? _openPriceSearch : null))
                  : StreamBuilder<List<AssistantMessage>>(
                key: ValueKey(_convId),
                stream: _messagesFor(_convId!),
                builder: (context, snap) {
                  final server = snap.data ?? const <AssistantMessage>[];
                  if (snap.hasData) _lastMessages = server;
                  final list = <AssistantMessage>[];
                  var serverHasNewUser = false;
                  for (final m in server) {
                    final isNew = _awaitReveal && !_idsBeforeSend.contains(m.id);
                    if (isNew && !m.isUser) continue; // typewriter кутади
                    if (isNew && m.isUser) serverHasNewUser = true;
                    list.add(m);
                  }
                  if (_pendingUser != null && !serverHasNewUser) {
                    list.add(_pendingUser!);
                  }
                  if (snap.connectionState == ConnectionState.waiting &&
                      list.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  if (list.isEmpty && !_sending) {
                    return _EmptyState(onTap: (q) => _send(q), onPriceSearch: (_status?.priceSearchEnabled ?? false) ? _openPriceSearch : null);
                  }
                  // Фақат охирги хабар ўзгарганда пастга (аввал ҳар қайта чизишда — «Олдинги хабарлар»
                  // юклангач ҳам пастга сакрарди). Очилаётган жавоб пастда кўринмай қолмасин — сакраб
                  // ўтилади (эффект виджети шунда қурилиб, ўзи пастда ушлаб туради).
                  final endId = list.isEmpty ? null : list.last.id;
                  if (snap.hasData && endId != _scrolledEndId) {
                    _scrolledEndId = endId;
                    _scrollToEnd(animate: _revealId == null);
                  }
                  // Сарлавҳа сервер (trigger) томонидан кейинроқ келади.
                  _syncTitle(snap);
                  // Ойна тўла — эскироқ хабарлар бўлиши мумкин.
                  final head = snap.hasData && server.length >= _messagesLimit ? 1 : 0;
                  return ListView.builder(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    itemCount: head + list.length + (_sending ? 1 : 0),
                    itemBuilder: (_, index) {
                      if (index < head) {
                        return Center(
                          child: TextButton.icon(
                            key: const ValueKey('assistant_load_older'),
                            onPressed: _loadOlderMessages,
                            icon: Icon(Icons.history, color: c.subtle),
                            label: Text(
                              context.tr('chat_load_older'),
                              style: GoogleFonts.inter(fontSize: 14, color: c.subtle),
                            ),
                          ),
                        );
                      }
                      final i = index - head;
                      if (i >= list.length) return const _ThinkingDot();
                      final m = list[i];
                      if (m.isUser) return _UserBubble(text: m.text);
                      if (m.id == _revealId) {
                        return _TypewriterMessage(
                          key: ValueKey('assistant_reveal_${m.id}'),
                          full: _revealFull,
                          webSearches: m.webSearches,
                          onTick: () => _scrollToEnd(animate: false),
                          onDone: _onRevealDone,
                        );
                      }
                      return _AssistantMessageView(
                        text: m.text,
                        webSearches: m.webSearches,
                        revealing: false,
                        cards: _cardsFor(m),
                      );
                    },
                  );
                },
              ),
            ),
            _Composer(
              controller: _inputCtrl,
              focusNode: _focus,
              sending: _sending,
              onSend: _send,
            ),
          ],
        ),
      ),
    ));
  }
}

/// Фойдаланувчи хабари — ChatGPT'дек кулранг думалоқ пуфакча ўнгда.
class _UserBubble extends StatelessWidget {
  const _UserBubble({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = GptColors.of(context);
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(top: 8, bottom: 16),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.75,
        ),
        decoration: BoxDecoration(
          color: c.bubble,
          borderRadius: BorderRadius.circular(20),
        ),
        child: SelectableText(
          text,
          style: GoogleFonts.inter(fontSize: 16, height: 1.5, color: c.text),
        ),
      ),
    );
  }
}

/// Ёрдамчи жавоби — пуфакчасиз, Markdown, тўлиқ кенглик (ChatGPT каби).
class _AssistantMessageView extends StatelessWidget {
  const _AssistantMessageView({
    required this.text,
    required this.webSearches,
    required this.revealing,
    this.cards,
  });

  final String text;
  final int webSearches;
  final bool revealing;

  /// AI агент карточкалари (матн остида; жавоб «ёзилаётганда» кўрсатилмайди).
  final Widget? cards;

  @override
  Widget build(BuildContext context) {
    final c = GptColors.of(context);
    final base = GoogleFonts.inter(fontSize: 16, height: 1.55, color: c.text);
    final mono = GoogleFonts.jetBrainsMono(
      fontSize: 13.5,
      height: 1.5,
      color: const Color(0xFFECECEC),
    );
    final sheet = MarkdownStyleSheet(
      p: base,
      pPadding: const EdgeInsets.only(bottom: 10),
      h1: base.copyWith(fontSize: 22, fontWeight: FontWeight.w700),
      h2: base.copyWith(fontSize: 19, fontWeight: FontWeight.w700),
      h3: base.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
      h1Padding: const EdgeInsets.only(top: 10, bottom: 4),
      h2Padding: const EdgeInsets.only(top: 10, bottom: 4),
      h3Padding: const EdgeInsets.only(top: 8, bottom: 2),
      strong: base.copyWith(fontWeight: FontWeight.w600),
      em: base.copyWith(fontStyle: FontStyle.italic),
      a: base.copyWith(
        color: const Color(0xFF2D6CDF),
        decoration: TextDecoration.underline,
      ),
      listBullet: base,
      listIndent: 22,
      blockSpacing: 10,
      blockquote: base.copyWith(color: c.subtle),
      blockquoteDecoration: BoxDecoration(
        border: Border(left: BorderSide(color: c.border, width: 3)),
      ),
      blockquotePadding: const EdgeInsets.only(left: 12),
      code: GoogleFonts.jetBrainsMono(
        fontSize: 14,
        color: c.text,
        backgroundColor: c.bubble,
      ),
      codeblockDecoration: BoxDecoration(
        color: c.codeBg,
        borderRadius: BorderRadius.circular(12),
      ),
      codeblockPadding: const EdgeInsets.all(14),
      tableHead: base.copyWith(fontWeight: FontWeight.w600),
      tableBody: base.copyWith(fontSize: 15),
      tableBorder: TableBorder.all(color: c.border, width: 1),
      tableCellsPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      tableColumnWidth: const IntrinsicColumnWidth(),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.border)),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MarkdownBody(
            data: text,
            selectable: !revealing,
            styleSheet: sheet,
            // Код блоклари: ChatGPT каби қора фон, оқ моно шрифт.
            styleSheetTheme: MarkdownStyleSheetBaseTheme.material,
            onTapLink: (_, href, __) {
              if (href == null) return;
              launchUrl(Uri.parse(href), mode: LaunchMode.externalApplication);
            },
            builders: {'pre': _CodeBlockBuilder(mono, c)},
          ),
          if (!revealing && cards != null)
            Padding(padding: const EdgeInsets.only(top: 4, bottom: 2), child: cards),
          if (!revealing)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  _IconAction(
                    icon: Icons.copy_rounded,
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: text));
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(SnackBar(
                          content: Text(context.tr('assistant_copied')),
                          duration: const Duration(seconds: 1),
                        ));
                    },
                  ),
                  if (webSearches > 0) ...[
                    const SizedBox(width: 10),
                    Icon(Icons.public, size: 14, color: c.subtle),
                    const SizedBox(width: 4),
                    Text(
                      context.tr('assistant_web_search_used'),
                      style: GoogleFonts.inter(fontSize: 12, color: c.subtle),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Жавобни «ёзилаётгандек» очиш — ўз Timer'и ва setState'и билан (тезлик аудити 2-тўлқин, эга 2026-12-15):
/// аввал ҳар 30 мс да БУТУН экран (AppBar, рўйхат, кўринган барча Markdown'лар) қайта қуриларди, энди фақат
/// шу битта хабар. Рўйхатдан чиқиб кетса ҳам ҳолат сақланади (keep-alive) — эффект охиригача боради.
class _TypewriterMessage extends StatefulWidget {
  const _TypewriterMessage({
    super.key,
    required this.full,
    required this.webSearches,
    required this.onTick,
    required this.onDone,
  });

  final String full;
  final int webSearches;
  final VoidCallback onTick;
  final VoidCallback onDone;

  @override
  State<_TypewriterMessage> createState() => _TypewriterMessageState();
}

class _TypewriterMessageState extends State<_TypewriterMessage>
    with AutomaticKeepAliveClientMixin {
  Timer? _timer;
  int _shown = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final full = widget.full;
    // Машина босма эффекти — шошилмасдан: қисқа жавоб ~35 белги/с, узуни
    // тезроқ (1500 белги ≈ 15 с), лекин бир зумда очилмайди.
    final step = (full.length / 600).ceil().clamp(1, 4);
    _timer = Timer.periodic(const Duration(milliseconds: 30), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _shown = (_shown + step).clamp(0, full.length));
      widget.onTick();
      if (_shown >= full.length) {
        t.cancel();
        widget.onDone();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return _AssistantMessageView(
      text: widget.full.substring(0, _shown),
      webSearches: widget.webSearches,
      revealing: true,
    );
  }
}

/// Код блоки — ChatGPT'дек: устида тил ёрлиғи + «Нусхалаш», қора фон.
class _CodeBlockBuilder extends MarkdownElementBuilder {
  _CodeBlockBuilder(this.mono, this.c);

  final TextStyle mono;
  final GptColors c;

  @override
  Widget? visitElementAfter(md.Element element, TextStyle? preferredStyle) {
    var lang = '';
    final children = element.children;
    var code = element.textContent;
    if (children != null && children.isNotEmpty) {
      final first = children.first;
      if (first is md.Element) {
        final cls = first.attributes['class'] ?? '';
        if (cls.startsWith('language-')) lang = cls.substring(9);
        code = first.textContent;
      }
    }
    if (code.endsWith('\n')) code = code.substring(0, code.length - 1);
    return Builder(
      builder: (context) => Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: c.codeBg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 6, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      lang,
                      style: GoogleFonts.inter(
                          fontSize: 12, color: const Color(0xFFB4B4B4)),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: code));
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(SnackBar(
                          content: Text(context.tr('assistant_copied')),
                          duration: const Duration(seconds: 1),
                        ));
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFFB4B4B4),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 30),
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 14),
                    label: Text(
                      context.tr('assistant_copy'),
                      style: GoogleFonts.inter(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
              child: SelectableText(code, style: mono),
            ),
          ],
        ),
      ),
    );
  }
}

class _IconAction extends StatelessWidget {
  const _IconAction({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = GptColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Icon(icon, size: 16, color: c.subtle),
      ),
    );
  }
}

/// ChatGPT'нинг "ўйлаяпти" белгиси — пульсланувчи доира.
class _ThinkingDot extends StatefulWidget {
  const _ThinkingDot();

  @override
  State<_ThinkingDot> createState() => _ThinkingDotState();
}

class _ThinkingDotState extends State<_ThinkingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = GptColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ScaleTransition(
          scale: Tween(begin: 0.7, end: 1.0).animate(
            CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
          ),
          child: Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(color: c.text, shape: BoxShape.circle),
          ),
        ),
      ),
    );
  }
}

/// Pill input + доира "юқорига стрелка" тугмаси (ChatGPT композитори).
class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.sending,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final c = GptColors.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        child: Container(
          decoration: BoxDecoration(
            color: c.inputBg,
            borderRadius: BorderRadius.circular(26),
          ),
          padding: const EdgeInsets.fromLTRB(18, 6, 6, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  minLines: 1,
                  maxLines: 6,
                  enabled: !sending,
                  textInputAction: TextInputAction.newline,
                  style: GoogleFonts.inter(
                      fontSize: 16, height: 1.4, color: c.text),
                  decoration: InputDecoration(
                    hintText: context.tr('assistant_hint'),
                    hintStyle: GoogleFonts.inter(
                        fontSize: 16, color: c.subtle),
                    border: InputBorder.none,
                    isCollapsed: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Фақат юбориш тугмаси ҳар ҳарфда қайта чизилади (аввал бутун чат экрани).
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, value, _) {
                final canSend = value.text.trim().isNotEmpty && !sending;
                return AnimatedOpacity(
                duration: const Duration(milliseconds: 150),
                opacity: canSend ? 1 : 0.35,
                child: Material(
                  color: c.sendBg,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: canSend ? onSend : null,
                    child: SizedBox(
                      width: 36,
                      height: 36,
                      child: sending
                          ? Padding(
                              padding: const EdgeInsets.all(10),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: c.sendFg,
                              ),
                            )
                          : Icon(Icons.arrow_upward_rounded,
                              color: c.sendFg, size: 22),
                    ),
                  ),
                ),
              );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Бўш ҳолат — ChatGPT'дек марказда сарлавҳа + таклиф чиплари.
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onTap, this.onPriceSearch});

  final ValueChanged<String> onTap;

  /// «Нарх қидириш» чипи (босқич очиқ бўлса).
  final VoidCallback? onPriceSearch;

  @override
  Widget build(BuildContext context) {
    final c = GptColors.of(context);
    final starters = [
      context.tr('assistant_starter_1'),
      context.tr('assistant_starter_2'),
      context.tr('assistant_starter_3'),
      context.tr('assistant_starter_4'),
    ];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.tr('assistant_empty_title'),
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 24,
                fontWeight: FontWeight.w600,
                color: c.text,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              context.tr('assistant_empty_body'),
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(fontSize: 14, color: c.subtle),
            ),
            const SizedBox(height: 24),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (onPriceSearch != null)
                  ActionChip(
                    key: const ValueKey('assistant_price_search_chip'),
                    avatar: Icon(Icons.price_check_rounded, size: 18, color: c.text),
                    label: Text(context.tr('ps_title'),
                        style: GoogleFonts.inter(fontSize: 13, color: c.text, fontWeight: FontWeight.w600)),
                    onPressed: onPriceSearch,
                    backgroundColor: c.bubble,
                    side: BorderSide(color: c.border),
                    shape: const StadiumBorder(),
                  ),
                for (final q in starters)
                  ActionChip(
                    label: Text(q,
                        style: GoogleFonts.inter(fontSize: 13, color: c.text)),
                    onPressed: () => onTap(q),
                    backgroundColor: c.bg,
                    side: BorderSide(color: c.border),
                    shape: const StadiumBorder(),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
