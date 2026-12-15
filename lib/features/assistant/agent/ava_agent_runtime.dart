import 'package:flutter/widgets.dart';

import 'ava_action_executor.dart';
import 'ava_ai_contract.dart';
import 'ava_navigator.dart';

/// Карточка тугмаларини бажарувчилар учун интерфейслар (шартнома v1).
/// Чат ва робот виджетлари фақат шуларга таянади.
abstract class AvaNavigatorApi {
  /// Нишонни очади: модул гейти, телефон ва тестчи рухсати шу ерда
  /// текширилади. Очилмаса — `false` (фойдаланувчига сабаб кўрсатилган).
  Future<bool> open(BuildContext context, AvaTarget target);

  bool canHandle(AvaTarget target);
}

abstract class AvaActionExecutorApi {
  /// prefill — мавжуд checkout'ни тўлдириб очади; call — мавжуд callable'ни
  /// карточка калити билан чақиради. Пул ҳеч қачон тасдиқсиз ечилмайди.
  Future<AvaActionResult> run(
    BuildContext context,
    AvaCardRef ref,
    AvaCardAction action,
  );

  bool canHandle(AvaCardAction action);
}

/// Ягона кириш нуқтаси; тестда алмаштирилади.
class AvaAgentRuntime {
  AvaAgentRuntime._();

  static AvaNavigatorApi navigator = AvaNavigator();
  static AvaActionExecutorApi executor = AvaActionExecutor();
}
