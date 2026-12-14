import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import 'ava_bubble_controller.dart';
import 'ava_quick_sheet.dart';
import 'ava_robot.dart';

/// Пуфакча ўлчами (эга 2026-12-13: 60 px катта → 48 px; бармоқ учун энг кам ўлчам).
const kAvaBubbleSize = 48.0;

/// Четда кўринадиган қисми: қулоқ ва бошнинг чети (канвас BubbleDock «2. Четда — қулоғи кўринади»).
const kAvaBubbleDockVisible = 18.0;

/// Ҳит-майдон (бармоқ): робот атрофида [_pad] — четда ҳам камида 24 px кенглик қолади.
const _pad = 6.0;
const _boxW = kAvaBubbleSize + 2 * _pad;
const _boxH = kAvaBubbleSize + 8;
const _margin = 12.0;

/// Илова устидаги AI пуфакча ([MaterialApp.builder] орқали бир марта уланади; ҳар экранга код ёзилмайди).
/// Кўриниш шартлари — [AvaBubbleController.visible] ва очиқ клавиатура.
///
/// Ҳаракат (канвас BubbleDock):
/// * 4 сония тегилмаса ёки экран айлантирилса — четга киради (қулоғи кўриниб туради); қулоққа тегилса — чиқади;
/// * бармоқ билан сурилади, қўйиб юборилганда яқин четга ёпишади, жойи эсда қолади; тепа қатор ва пастки менюни
///   (ва «Буюртма бериш» тугмасини) ёпмайди;
/// * босилса — мини-варақа ([openAvaBubbleAssistant]); узоқ босилса — «Бугунга яшириш» / «Ўчириш».
class AvaBubbleOverlay extends StatefulWidget {
  const AvaBubbleOverlay({
    super.key,
    required this.child,
    required this.navigator,
    this.controller,
    this.open,
    this.dockAfter = const Duration(seconds: 4),
    this.animateRobot = true,
  });

  final Widget child;

  /// Илдиз навигатор (варақа ва чат шу орқали очилади).
  final NavigatorState? Function() navigator;
  final AvaBubbleController? controller;

  /// Тест учун (сукут — [openAvaBubbleAssistant]). Босилган пайтдаги экран ҳолатини ([AvaBubbleTarget]) overlay ўзи
  /// узатади — тест фақат очувчини алмаштиради, узатиш қатори текширувдан четда қолмайди (review bubble-nav-2).
  final AvaBubbleAssistantOpen? open;
  final Duration dockAfter;
  final bool animateRobot;

  @override
  State<AvaBubbleOverlay> createState() => _AvaBubbleOverlayState();
}

class _AvaBubbleOverlayState extends State<AvaBubbleOverlay> {
  AvaBubbleController get _c => widget.controller ?? AvaBubbleController.instance;

  bool _docked = false;
  bool _happy = false;
  bool _wasVisible = false;

  /// Суриш пайтида роботнинг чап-юқори нуқтаси (экранда).
  Offset? _drag;
  Timer? _dockTimer;
  Timer? _happyTimer;

  @override
  void initState() {
    super.initState();
    _c.addListener(_onController);
    ServiceConfigHolder.revision.addListener(_c.refresh);
    if (!_c.loaded) unawaited(_c.load());
  }

  @override
  void didUpdateWidget(AvaBubbleOverlay old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      (old.controller ?? AvaBubbleController.instance).removeListener(_onController);
      _c.addListener(_onController);
    }
  }

  @override
  void dispose() {
    _dockTimer?.cancel();
    _happyTimer?.cancel();
    _c.removeListener(_onController);
    ServiceConfigHolder.revision.removeListener(_c.refresh);
    super.dispose();
  }

  void _onController() {
    if (!mounted) return;
    final v = _c.visible;
    if (v && !_wasVisible) {
      // Кўринди (масалан, чатдан қайтилди) — очиқ ҳолда, 4 с дан кейин яна четга.
      _docked = false;
      _restartDockTimer();
    } else if (!v) {
      _dockTimer?.cancel();
      _drag = null;
    }
    _wasVisible = v;
    setState(() {});
  }

  void _restartDockTimer() {
    _dockTimer?.cancel();
    _dockTimer = Timer(widget.dockAfter, () {
      if (mounted && _drag == null) setState(() => _docked = true);
    });
  }

  void _dockNow() {
    if (_docked || _drag != null || !_wasVisible) return;
    _dockTimer?.cancel();
    setState(() => _docked = true);
  }

  void _undock() {
    _happyTimer?.cancel();
    setState(() {
      _docked = false;
      _happy = true;
    });
    _happyTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _happy = false);
    });
    _restartDockTimer();
  }

  Future<void> _open() async {
    final nav = widget.navigator();
    if (nav == null) return;
    _dockTimer?.cancel();
    // Ҳолат ҲОЗИР олинади (варақа очилгач юқори route — варақа).
    final target = _c.target;
    final AvaBubbleAssistantOpen open = widget.open ?? openAvaBubbleAssistant;
    await open(
      nav,
      module: target.module,
      scoped: target.scoped,
      subject: target.subject,
      openGroup: target.openGroup,
    );
  }

  Future<void> _menu() async {
    final nav = widget.navigator();
    final ctx = nav?.overlay?.context;
    if (ctx == null) return;
    _dockTimer?.cancel();
    final r = await showModalBottomSheet<String>(
      context: ctx,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(key: const ValueKey('ava_bubble_menu'), mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            key: const ValueKey('ava_bubble_hide_today'),
            leading: const Icon(Icons.visibility_off_outlined),
            title: Text(c.tr('ava_bubble_hide_today')),
            onTap: () => Navigator.pop(c, 'today'),
          ),
          ListTile(
            key: const ValueKey('ava_bubble_turn_off'),
            leading: const Icon(Icons.block),
            title: Text(c.tr('ava_bubble_turn_off')),
            subtitle: Text(c.tr('ava_bubble_off_note')),
            onTap: () => Navigator.pop(c, 'off'),
          ),
        ]),
      ),
    );
    debugPrint('[AvaBubble] menu=${r ?? 'closed'}');
    if (r == 'today') {
      await _c.hideForToday();
    } else if (r == 'off') {
      await _c.setOff(true);
    } else {
      _restartDockTimer();
    }
  }

  ({double top, double bottom}) _band(Size size, EdgeInsets pad) {
    // Тепа қатор (AppBar) ва пастки меню / «Буюртма бериш» тугмаси оралиғи.
    final top = pad.top + kToolbarHeight + 8;
    final bottom = size.height - pad.bottom - 150 - kAvaBubbleSize;
    return (top: top, bottom: bottom < top ? top : bottom);
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final show = _c.visible && !keyboard;
    return NotificationListener<ScrollUpdateNotification>(
      // Экран айлантирилса — пуфакча четга кириб, мазмунни ёпмайди.
      onNotification: (n) {
        if (show && n.dragDetails != null) _dockNow();
        return false;
      },
      child: Stack(children: [
        Positioned.fill(child: widget.child),
        if (show) _bubble(context),
      ]),
    );
  }

  Widget _bubble(BuildContext context) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final band = _band(size, mq.padding);
    final right = _c.onRight;
    final drag = _drag;
    late final double left, top;
    if (drag != null) {
      left = drag.dx - _pad;
      top = drag.dy - 4;
    } else {
      final robotLeft = _docked
          ? (right ? size.width - kAvaBubbleDockVisible : kAvaBubbleDockVisible - kAvaBubbleSize)
          : (right ? size.width - _margin - kAvaBubbleSize : _margin);
      left = robotLeft - _pad;
      top = band.top + _c.dy * (band.bottom - band.top) - 4;
    }
    return AnimatedPositioned(
      key: const ValueKey('ava_bubble'),
      duration: drag != null ? Duration.zero : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      left: left,
      top: top,
      width: _boxW,
      height: _boxH,
      child: Semantics(
        button: true,
        label: context.tr('ava_bubble_title'),
        child: GestureDetector(
          key: ValueKey(_docked ? 'ava_bubble_docked' : 'ava_bubble_open'),
          behavior: HitTestBehavior.opaque,
          onTap: _docked ? _undock : _open,
          onLongPress: _menu,
          onPanStart: (d) {
            _dockTimer?.cancel();
            setState(() {
              _docked = false;
              _drag = Offset(left + _pad, top + 4);
            });
          },
          onPanUpdate: (d) => setState(() => _drag = (_drag ?? Offset.zero) + d.delta),
          onPanEnd: (_) {
            final d = _drag;
            if (d == null) return;
            final toRight = d.dx + kAvaBubbleSize / 2 > size.width / 2;
            final span = band.bottom - band.top;
            final dy = span <= 0 ? 1.0 : ((d.dy - band.top) / span).clamp(0.0, 1.0);
            setState(() => _drag = null);
            debugPrint('[AvaBubble] moved side=${toRight ? 'r' : 'l'} dy=${dy.toStringAsFixed(2)}');
            unawaited(_c.savePosition(right: toRight, dy: dy));
            _restartDockTimer();
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(_pad, 4, _pad, 4),
            child: AvaRobot(
              size: kAvaBubbleSize,
              mood: _happy ? AvaRobotMood.happy : AvaRobotMood.idle,
              // Четда — қимирламайди (ҳар кадр чизилмайди, батарея).
              animate: widget.animateRobot && !_docked,
            ),
          ),
        ),
      ),
    );
  }
}
