import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../utils/locale_utils.dart';
import 'ops_cost_report_api.dart';
import 'screens/ops_cost_report_screen.dart';

/// Админ панел бўлими «Харажатлар ҳисоботи». Админ иловасида (`main_admin.dart`) `AppLocalizations`
/// уланмаган: умумий кўриниш матнлари учун ўзбекча (кирилл) таржима берилади, лекин ЖОРИЙ ЛОКАЛ
/// ЎЗГАРТИРИЛМАЙДИ — `Localizations.override(locale: uz)` админдаги ягона (en) MaterialLocalizations'ни
/// йўқотади ва AppBar/RefreshIndicator йиқилади (виджет тести билан текширилган).
class OpsCostReportAdminSection extends StatelessWidget {
  const OpsCostReportAdminSection({super.key, this.api});

  /// Тестда алмаштирилади; сукут — `getOpsCostReport` callable.
  final OpsCostReportApi? api;

  @override
  Widget build(BuildContext context) {
    return Localizations.override(
      context: context,
      delegates: const [UzCyrlAppLocalizationsDelegate()],
      child: OpsCostReportScreen(api: api),
    );
  }
}

/// Ҳар қандай локалда `AppLocalizations`ни uz_Cyrl матнлари билан беради (админ панел учун).
class UzCyrlAppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const UzCyrlAppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async {
    final l10n = AppLocalizations(LocaleUtils.uzCyrl);
    await l10n.load();
    return l10n;
  }

  @override
  bool shouldReload(covariant LocalizationsDelegate<AppLocalizations> old) => false;
}
