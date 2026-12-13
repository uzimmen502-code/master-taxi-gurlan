import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import 'ava_bubble_controller.dart';

/// Профил → «AI ёрдамчи пуфакчаси»: «Ўчириш»дан кейин қайта ёқиш жойи (канвас BubbleDock: «Созламалардан қайта
/// ёқилади»). Фақат қурилмада сақланади. Модул туманда ёқилмаган бўлса — кўринмайди.
class AvaBubbleToggle extends StatefulWidget {
  const AvaBubbleToggle({super.key, this.controller, this.moduleOn});

  final AvaBubbleController? controller;

  /// Тест учун (сукут — `ServiceConfigHolder.isVisible('ai_bubble')`).
  final bool Function()? moduleOn;

  @override
  State<AvaBubbleToggle> createState() => _AvaBubbleToggleState();
}

class _AvaBubbleToggleState extends State<AvaBubbleToggle> {
  AvaBubbleController get _c => widget.controller ?? AvaBubbleController.instance;

  @override
  void initState() {
    super.initState();
    if (!_c.loaded) unawaited(_c.load());
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.moduleOn ?? () => ServiceConfigHolder.isVisible(kAvaBubbleModuleId);
    return ListenableBuilder(
      listenable: Listenable.merge([_c, ServiceConfigHolder.revision]),
      builder: (context, _) {
        if (!on() || !_c.loaded) return const SizedBox.shrink();
        return SwitchListTile(
          key: const ValueKey('ava_bubble_toggle'),
          value: !_c.off,
          onChanged: (v) => unawaited(_c.setOff(!v)),
          secondary: const Icon(Icons.smart_toy_outlined),
          title: Text(context.tr('ava_bubble_toggle')),
          subtitle: Text(context.tr('ava_bubble_toggle_sub')),
        );
      },
    );
  }
}
