/// Мой setup / онбординг учун умумий автотўлдирув рўйхатлари.
class OilCarOptions {
  OilCarOptions._();

  static const brands = ['Chevrolet', 'Daewoo', 'Kia', 'Hyundai'];
  static const models = [
    'Damas',
    'Matiz',
    'Nexia',
    'Nexia 3',
    'Spark',
    'Cobalt',
    'Gentra',
    'Lacetti',
    'Malibu',
    'Tracker',
  ];
  static const years = [2024, 2023, 2022, 2021, 2020, 2019, 2018];
  static const engines = ['1.2', '1.5', '1.6', '1.8'];

  // Kalitlar (label'lar l10n orqali: oil_fuel_${key} / oil_usage_${key}).
  static const fuels = <String>['petrol', 'cng', 'lpg'];

  /// Mashina kartasida ko'rsatiladigan barcha yoqilg'i kalitlari: [fuels] + `ev` (EV safar yordamchisidagi
  /// «Менинг автомобилларим» elektromobil yozadi, `OilVehicle.isElectric`).
  static const labeledFuels = <String>['petrol', 'cng', 'lpg', 'ev'];

  /// Yoqilg'i yorlig'i: ma'lum kalit → `oil_fuel_<key>` matni; noma'lum/bo'sh → '' (xom kalit ekranga chiqmaydi —
  /// audit 12-07: «oil_fuel_ev» ko'rinardi).
  static String fuelLabel(String fuelType, String Function(String key) tr) {
    final k = fuelType.trim().toLowerCase();
    return labeledFuels.contains(k) ? tr('oil_fuel_$k') : '';
  }
  static const usages = <String>['personal', 'taxi', 'corp', 'dust', 'long'];
}
