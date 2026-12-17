import 'package:flutter/services.dart';

/// Туғилган сана майдони: фақат рақам, `КК.ОО.ЙЙЙЙ` (нуқталар ўзи қўйилади, 8 рақамгача).
/// Умумий (онбординг ва бошқа сана майдонлари бир хил ёзилиши учун).
class BirthDateInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    final capped = digits.length > 8 ? digits.substring(0, 8) : digits;
    final buf = StringBuffer();
    for (var i = 0; i < capped.length; i++) {
      if (i == 2 || i == 4) buf.write('.');
      buf.write(capped[i]);
    }
    final text = buf.toString();
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
