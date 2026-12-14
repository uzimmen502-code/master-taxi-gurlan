import 'dart:io';
import 'dart:typed_data';

import 'package:ava_gurlan/features/wholesale/widgets/wholesale_xfile_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

/// 1×1 шаффоф PNG.
final _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class _CountingXFile extends XFile {
  _CountingXFile(super.path);

  int reads = 0;

  @override
  Future<Uint8List> readAsBytes() async {
    reads++;
    return _png;
  }
}

/// Тезлик аудити 2026-12-15 (B): Улгуржи формасидаги расм превьюси `build` ичида ҳар қайта қуришда файлни қайта
/// ўқирди (`_XFileImage`). Энди файл БИР марта ўқилади ва катак ўлчамида декод қилинади.
void main() {
  testWidgets('қайта қуришда файл қайта ўқилмайди; бошқа файлга ўтса — фақат янгиси бир марта', (tester) async {
    final a = _CountingXFile('a.jpg');
    final b = _CountingXFile('b.jpg');
    var file = a;
    late StateSetter rebuild;
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(builder: (context, setState) {
        rebuild = setState;
        return SizedBox(width: 84, height: 84, child: WholesaleXFileImage(file, size: 84));
      }),
    ));
    for (var i = 0; i < 5; i++) {
      rebuild(() {});
      await tester.pump();
    }
    expect(a.reads, 1, reason: 'аввал ҳар қайта қуришда ўқиларди (6 марта)');

    rebuild(() => file = b);
    await tester.pump();
    rebuild(() {});
    await tester.pump();
    expect((a.reads, b.reads), (1, 1));
    expect(find.byType(Image), findsOneWidget);
    final img = tester.widget<Image>(find.byType(Image));
    expect(img.image, isA<ResizeImage>(), reason: 'cacheWidth — катак ўлчамида декод');
  });

  test('Улгуржи формаси ва қадоқ картаси шу превьюни ишлатади (build ичида readAsBytes йўқ)', () {
    for (final f in [
      'lib/features/wholesale/screens/wholesale_product_form_screen.dart',
      'lib/features/wholesale/widgets/wholesale_pack_editor.dart',
    ]) {
      final src = File(f).readAsStringSync();
      expect(src.contains('WholesaleXFileImage('), isTrue, reason: f);
      expect(src.contains('readAsBytes()'), isFalse, reason: f);
    }
  });
}
