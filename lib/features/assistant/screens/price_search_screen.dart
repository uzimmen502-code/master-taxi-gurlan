import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../supermarket/screens/sm_food_city_screen.dart' show openFoodCity;
import '../../supermarket/screens/supermarket_home_screen.dart' show openSupermarketWith;
import '../floating/ava_bubble_controller.dart' show AvaBubbleScope;

/// «Қаердан олсам арзон?» (эга 2026-11-17, номи 2026-12-18). Эга 2026-12-20 (релиз 154): «қидирув майдони ва унга
/// алоқадорларини ўчириб ташла» — қидирув майдони, «Қидириш» тугмаси, натижалар/бўш/хато ҳолатлари, изоҳ матни ва
/// сервер нарх қидируви чақируви (`assistantPriceSearch`) БУ ЭКРАНДАН олиб ташланди (сервер коди ўзгармаган). Қолди:
/// эга матни (AVA Супермаркет ва FOOD City нега арзон) ва иккита тугма — мавжуд очиш оқимлари
/// ([openSupermarketWith], [openFoodCity]). Дарвоза — `supermarket` модули (FOOD City — Супермаркет ичидаги
/// «Озиқ-овқат» йўналиши); ёпиқ ҳудудда изоҳ ўрнига «мавжуд эмас» хабари. Робот варағидаги «Қаердан олсам арзон?»
/// тугмаси шу экранни очади.
class PriceSearchScreen extends StatelessWidget {
  const PriceSearchScreen({
    super.key,
    this.supermarketOpen,
    this.openSupermarket,
    this.openFoodCityFn,
  });

  /// Тест учун: `supermarket` модул дарвозаси (сукут — [ServiceConfigHolder.isOpenable]).
  final bool Function()? supermarketOpen;

  /// Тест учун: [Супермаркетга ўтиш] (сукут — [openSupermarketWith], мавжуд очиш оқими).
  final Future<void> Function(NavigatorState nav)? openSupermarket;

  /// Тест учун: [FOOD City'га ўтиш] (сукут — [openFoodCity], бош саҳифа FOOD City карточкасининг ўша оқими).
  final Future<void> Function(NavigatorState nav)? openFoodCityFn;

  @override
  Widget build(BuildContext context) {
    final open = (supermarketOpen ?? () => ServiceConfigHolder.isOpenable('supermarket'))();
    return AvaBubbleScope(
      hidden: true,
      child: Scaffold(
        appBar: AppBar(title: Text(context.tr('ps_title'))),
        body: open
            ? ListView(children: [_smNote(context)])
            : Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    context.tr('home_not_available'),
                    key: const ValueKey('ps_closed'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.ava.ink2),
                  ),
                ),
              ),
      ),
    );
  }

  /// Эга матни (тўлиқ, доим) ва иккита тугма бир қаторда, тенг энда (матн катталашса — тугма ичида 2 қатор). Экранда
  /// бошқа нарса йўқ — баландлик чекланмайди, катта шрифтда рўйхат айланади.
  Widget _smNote(BuildContext context) {
    final c = context.ava;
    final style = TextButton.styleFrom(
      backgroundColor: c.surface,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      minimumSize: const Size(0, 40),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
    );
    Widget go(String key, String label, Future<void> Function(NavigatorState nav) openFn) => Expanded(
          child: TextButton(
            key: ValueKey(key),
            style: style,
            onPressed: () => openFn(Navigator.of(context)),
            child: Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        );
    return Container(
      key: const ValueKey('ps_sm_note'),
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(14)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('ps_sm_note'),
            key: const ValueKey('ps_sm_text'),
            style: TextStyle(fontSize: 13, height: 1.35, color: c.ink),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              go('ps_sm_go', context.tr('ps_sm_go'), openSupermarket ?? (n) => openSupermarketWith(n)),
              const SizedBox(width: 8),
              go('ps_fc_go', context.tr('ps_fc_go'), openFoodCityFn ?? (n) => openFoodCity(n)),
            ],
          ),
        ],
      ),
    );
  }
}
