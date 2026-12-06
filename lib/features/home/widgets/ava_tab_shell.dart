import 'package:flutter/material.dart';

import '../../../core/navigation/tab_visibility.dart';
import 'ava_bottom_nav.dart';

/// Пастки менюнинг ҲАҚИҚИЙ таб навигацияси (аудит 2026-10-19, №13).
///
/// Аввал таб босилганда экран алоҳида route сифатида очиларди ва пастки
/// меню йўқолар эди (Кабинетда меню йўқ); энди «Бош» ҳамиша тирик,
/// қолган таблар (AVAGram · Хабарлар · Кабинет) унинг ўрнида кўрсатилади
/// ва меню кўриниб туради.
///
/// Қоидалар:
///  • «Бош» ИККИНЧИ таб танланганда ҲАМ ўчирилмайди ([Offstage]) — скролл
///    ҳолати, бўлимлар ва қидирув сақланади. Тикерлар тўхтатилади
///    ([TickerMode]).
///  • Қолган таблар БИРИНЧИ танланганда яратилади ва чиқиб кетилганда
///    ЎЧИРИЛМАЙДИ — яширилади (аудит H9, 2026-12-07: аввал ҳар ташрифда
///    нолдан қурилиб, лента/хабарлар/профил маълумоти қайта ўқиларди).
///    Яширин таб: [Offstage] + [TickerMode] ўчиқ + [TabVisibility] `false`
///    + фокус олинади ([ExcludeFocus]). Муҳими: AVAGram видеоси яширинда
///    ЎЙНАМАЙДИ — `TvScreenPlayback` [TabVisibility] бўйича плеерларни
///    бўшатади, таб қайтганда давом этади.
///  • Орқага (система тугмаси) — «Бош»дан бошқа табда аввал «Бош»га
///    қайтаради, «Бош»да эса иловадан чиқади.
///  • «＋» таб эмас ([AvaNavTab.create]) — у варақа очади, шу сабабли бу
///    виджетга келмайди.
class AvaTabShell extends StatefulWidget {
  const AvaTabShell({
    super.key,
    required this.current,
    required this.home,
    required this.tabBuilder,
    required this.onBackToHome,
  });

  /// Танланган таб (`create` бўлмайди).
  final AvaNavTab current;

  /// «Бош» таб мазмуни — ҳамиша тирик.
  final Widget home;

  /// «Бош»дан бошқа таб мазмуни.
  final Widget Function(BuildContext context, AvaNavTab tab) tabBuilder;

  /// «Бош»дан бошқа табда «орқага» босилганда.
  final VoidCallback onBackToHome;

  @override
  State<AvaTabShell> createState() => _AvaTabShellState();
}

class _AvaTabShellState extends State<AvaTabShell> {
  /// Ташриф буюрилган таблар (қўшилиш тартибида — Stack болалари тартиби ўзгармасин).
  final Set<AvaNavTab> _visited = <AvaNavTab>{};

  @override
  Widget build(BuildContext context) {
    final current = widget.current;
    final onHome = current == AvaNavTab.home;
    if (!onHome) _visited.add(current);
    return PopScope(
      canPop: onHome,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.onBackToHome();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: !onHome,
            child: TickerMode(enabled: onHome, child: widget.home),
          ),
          for (final t in _visited)
            // Калит: ҳар таб ўз элементини сақлайди (таб алмашганда ҳолат аралашмайди).
            Offstage(
              key: ValueKey(t),
              offstage: t != current,
              child: TickerMode(
                enabled: t == current,
                child: ExcludeFocus(
                  excluding: t != current,
                  child: TabVisibility(
                    visible: t == current,
                    child: widget.tabBuilder(context, t),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Клавиатура очиқ вақтида пастки меню яширилади: чат/қидирувда у
/// клавиатура устида туриб, жой еб қўяр эди.
bool avaNavHiddenByKeyboard(BuildContext context) =>
    MediaQuery.viewInsetsOf(context).bottom > 0;
