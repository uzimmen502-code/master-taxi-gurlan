import 'package:flutter/foundation.dart';

import '../../../models/service_module_config.dart';
import '../../home/home_directions.dart';

/// «Ҳудудлар ва хизматлар» матрицасининг битта қатори (битта модул дарвозаси).
@immutable
class ModuleMatrixRow {
  const ModuleMatrixRow({required this.moduleId, required this.label, this.homeFaces = const []});

  final String moduleId;

  /// Бош экрандаги ном — модул биринчи учраган жой (uz_Cyrl).
  final String label;

  /// Бош экранда шу дарвозадаги БАРЧА карточка/плиткалар: «Бўлим — ном» (қатор устидаги изоҳ учун).
  final List<String> homeFaces;
}

/// Матрица гуруҳи: бош экран бўлими ёки «Бошқа модуллар».
@immutable
class ModuleMatrixGroup {
  const ModuleMatrixGroup({required this.id, required this.title, required this.rows, this.isOther = false});

  /// Бош экран бўлими ID (`markets`, `ads_services`, `transport`, `all_services`) ёки [kOtherModulesGroupId].
  final String id;
  final String title;
  final List<ModuleMatrixRow> rows;

  /// Бош экранда йўқ модуллар — сукут йиғиқ.
  final bool isOther;
}

const kOtherModulesGroupId = 'other';
const kOtherModulesGroupTitle = 'Бошқа модуллар (бош экранда йўқ)';

/// Бош экранда ёрлиғи йўқ модуллар номи (фақат админ). `courier` — `buildHomeServices` плиткаси ёрлиғидан.
const Map<String, String> kAdminOnlyModuleLabels = {
  'demand_intent': 'Уста чақириш (қидирувдан сўров)',
  'ai_bubble': 'AI пуфакча (робот ёрдамчи)',
};

/// Бош экранда йўқ модул номи: хизмат плиткаси ёрлиғи (яширин плитка, масалан `courier`) → админ номи → ID.
String adminOtherModuleLabel(String moduleId, String Function(String key) tr) {
  final key = kHomeServiceLabelKeys[moduleId];
  if (key != null) return tr(key);
  return kAdminOnlyModuleLabels[moduleId] ?? moduleId;
}

/// Матрица қаторлари — бош экран йўналишлари ТАРТИБИДА ва НОМИДА (эга 2026-12-06; 2026-12-04 даги алфавит ўрнига).
///
/// Ҳар модул бир марта — бош экранда биринчи учраган бўлимда ва ўша ном билан; кейинги учрашлари [ModuleMatrixRow.homeFaces]
/// га қўшилади. [knownIds] да бўлиб бош экранда учрамаган модуллар созламаси йўқолмасин — охирги «Бошқа модуллар»
/// гуруҳида ([knownIds] тартибида). Бош экран карточкаси [knownIds] да йўқ модулга боғланган бўлса — қатор очилмайди.
List<ModuleMatrixGroup> buildModuleMatrixGroups({
  required String Function(String key) tr,
  List<String> knownIds = kKnownModuleIds,
  List<HomeDirectionSection>? sections,
}) {
  final known = knownIds.toSet();
  final labels = <String, String>{};
  final faces = <String, List<String>>{};
  final groups = <ModuleMatrixGroup>[];
  final pending = <({String id, String title, List<String> ids})>[];
  for (final s in sections ?? homeDirectionSections()) {
    final title = tr(s.titleKey);
    final ids = <String>[];
    for (final f in s.faces) {
      if (!known.contains(f.moduleId)) continue;
      final label = f.label(tr);
      final face = '$title — $label';
      if (!labels.containsKey(f.moduleId)) {
        labels[f.moduleId] = label;
        faces[f.moduleId] = [face];
        ids.add(f.moduleId);
      } else if (!faces[f.moduleId]!.contains(face)) {
        faces[f.moduleId]!.add(face);
      }
    }
    if (ids.isNotEmpty) pending.add((id: s.id, title: title, ids: ids));
  }
  for (final p in pending) {
    groups.add(ModuleMatrixGroup(
      id: p.id,
      title: p.title,
      rows: [
        for (final id in p.ids) ModuleMatrixRow(moduleId: id, label: labels[id]!, homeFaces: faces[id]!),
      ],
    ));
  }
  final other = [
    for (final id in knownIds)
      if (!labels.containsKey(id)) ModuleMatrixRow(moduleId: id, label: adminOtherModuleLabel(id, tr)),
  ];
  if (other.isNotEmpty) {
    groups.add(ModuleMatrixGroup(id: kOtherModulesGroupId, title: kOtherModulesGroupTitle, rows: other, isOther: true));
  }
  return groups;
}
