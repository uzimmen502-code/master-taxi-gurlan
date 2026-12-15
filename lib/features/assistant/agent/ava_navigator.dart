import 'package:flutter/widgets.dart';

import 'ava_agent_runtime.dart';
import 'ava_ai_contract.dart';

/// Ягона навигатор (шартнома v1 §3). Ҳозир бўш — `feat/ai-agent-app-nav`
/// тўлдиради.
class AvaNavigator implements AvaNavigatorApi {
  @override
  bool canHandle(AvaTarget target) => false;

  @override
  Future<bool> open(BuildContext context, AvaTarget target) async => false;
}
