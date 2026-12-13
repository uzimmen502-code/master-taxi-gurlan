import 'package:flutter/material.dart';

import '../../core/widgets/zone_gate.dart';
import '../../features/assistant/floating/ava_bubble_controller.dart' show AvaBubbleScope, AvaBubbleModules;
import '../../features/home/home_screen.dart';

/// Barcha Home kirishlari shu route orqali — ZoneGate majburiy.
/// AI пуфакча фақат шу илдизда ишлайди ([AvaBubbleScope.root]; ҳудуд танланмаган бўлса — йўқ).
Route<void> appHomeRoute() => MaterialPageRoute<void>(
      builder: (_) => const ZoneGate(child: AvaBubbleScope(root: true, module: AvaBubbleModules.home, child: HomeScreen())),
    );

void pushAppHome(BuildContext context) {
  Navigator.of(context).pushReplacement(appHomeRoute());
}
