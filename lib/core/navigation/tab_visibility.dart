import 'package:flutter/widgets.dart';

/// Пастки менюнинг ТИРИК САҚЛАНАДИГАН таби ҳозир кўринадими (аудит H9, 2026-12-07).
///
/// `AvaTabShell` AVAGram · Хабарлар · Кабинет табларини биринчи ташрифда яратади ва яширганда ўчирмайди
/// (аввал ҳар ташрифда нолдан қурилиб, ҳамма маълумот қайта ўқиларди). Яширин табдаги экран шу белги орқали
/// билади: видео ижроси тўхтайди (`TvScreenPlayback`), «Хабарлар» қайта танланганда «кўрилди» белгиланади ва ҳ.к.
///
/// [TickerMode]дан фарқи: устига бошқа саҳифа очилганда ЎЗГАРМАЙДИ — фақат таб алмашганда.
/// Ташқарида (оддий route, тест) — доим `true`.
class TabVisibility extends InheritedWidget {
  const TabVisibility({super.key, required this.visible, required super.child});

  final bool visible;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TabVisibility>()?.visible ?? true;

  @override
  bool updateShouldNotify(TabVisibility oldWidget) => oldWidget.visible != visible;
}
