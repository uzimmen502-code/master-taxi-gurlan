import 'package:flutter/widgets.dart';

import 'ava_agent_runtime.dart';
import 'ava_ai_contract.dart';

/// Карточка амалларини бажарувчи (шартнома v1 §4). Ҳозир бўш —
/// `feat/ai-agent-app-exec` тўлдиради.
class AvaActionExecutor implements AvaActionExecutorApi {
  @override
  bool canHandle(AvaCardAction action) => false;

  @override
  Future<AvaActionResult> run(
    BuildContext context,
    AvaCardRef ref,
    AvaCardAction action,
  ) async =>
      const AvaActionResult(ok: false, errorCode: 'not_implemented');
}
