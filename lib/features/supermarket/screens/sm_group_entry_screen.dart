import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../supermarket_controller.dart';
import '../widgets/sm_widgets.dart';
import 'sm_group_screen.dart';
import 'supermarket_home_screen.dart' show SupermarketHomeScreen, smOpenCart;

/// Аралашдаги «AVA Супермаркет» маҳсулотидан Супермаркет гуруҳини ТЎҒРИДАН-ТЎҒРИ очиш (аудит 12-07): аввал
/// Супермаркет бош саҳифаси очилиб, гуруҳ унинг устига қўйиларди — «Орқага» Аралашга эмас, Супермаркет бош
/// саҳифасига қайтарарди (иккинчи «Орқага» керак эди).
///
/// Илдиз маршрут [kSmHomeRouteName] ([openFoodCity] / [openSmBasket] каби): пастки «Асосий» таби ва
/// расмийлаштиришдан кейинги «Давом этиш» шу экранга қайтади, «Орқага» — Аралаш. Юклаш, сават ва
/// расмийлаштириш — Супермаркетники ([SupermarketController.load]).
Future<void> openSmGroupDirect(
  NavigatorState nav, {
  required String groupId,
  SupermarketController? controller,
  bool bazaar = false,
}) =>
    nav.push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: kSmHomeRouteName),
      builder: (_) => SmGroupEntryScreen(groupId: groupId, controller: controller, bazaar: bazaar),
    ));

/// Юкланаётганда/хатода — ўз қобиғи; юклангач — мавжуд [SmGroupScreen]. Гуруҳ каталогда йўқ бўлса (олиб
/// ташланган) — одатдаги [SupermarketHomeScreen] (шу контроллер билан).
class SmGroupEntryScreen extends StatefulWidget {
  const SmGroupEntryScreen({super.key, required this.groupId, this.controller, this.bazaar = false});

  /// Бозор кўриниши ([SmGroupScreen.bazaar]; эга 2026-12-23: «AVA ёрдамчиси» → FOOD City / Супермаркет гуруҳи).
  final bool bazaar;

  final String groupId;

  /// Тест учун; бўлмаса — янги контроллер (Firebase), экран ўзи юклайди ва ёпади.
  final SupermarketController? controller;

  @override
  State<SmGroupEntryScreen> createState() => _SmGroupEntryScreenState();
}

class _SmGroupEntryScreenState extends State<SmGroupEntryScreen> {
  late final SupermarketController _c = widget.controller ?? SupermarketController();

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) unawaited(_c.load());
  }

  @override
  void dispose() {
    if (widget.controller == null) _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final group = _c.taxonomy.group(widget.groupId);
        if (group != null) return SmGroupScreen(controller: _c, group: group, bazaar: widget.bazaar);
        final loaded = !_c.loading && _c.loadErrorKey == null && _c.taxonomy.categories.isNotEmpty;
        if (loaded) return SupermarketHomeScreen(controller: _c);
        return _shell(context);
      },
    );
  }

  Widget _shell(BuildContext context) {
    final t = context.ava;
    final Widget body;
    if (_c.loadErrorKey != null && _c.taxonomy.categories.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(context.tr(_c.loadErrorKey!), textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('sm_group_entry_retry'),
              onPressed: _c.load,
              child: Text(context.tr('err_retry')),
            ),
          ]),
        ),
      );
    } else {
      body = const Center(key: ValueKey('sm_group_entry_loading'), child: CircularProgressIndicator());
    }
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        title: Text(context.tr('sm_title')),
        actions: [SmCartAction(controller: _c, onTap: () => smOpenCart(context, _c))],
      ),
      bottomNavigationBar: SmBottomBar(controller: _c, onCart: () => smOpenCart(context, _c)),
      body: body,
    );
  }
}
