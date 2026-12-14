// 2-тўлқин (эга 2026-12-15; тезлик аудити 12.2): 100 МБ гача ZIP алоҳида isolate'да очилади — натижа UI thread'дагидек.
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:ava_gurlan/features/bulk_images/bulk_images_service.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _bytes(int n) => Uint8List.fromList(List.filled(n, 7));

Uint8List _zip(Map<String, int> entries) {
  final a = Archive();
  entries.forEach((name, n) => a.addFile(ArchiveFile.bytes(name, _bytes(n))));
  return ZipEncoder().encodeBytes(a);
}

String _sig(({List<BulkImageFile> files, List<BulkSkipped> skipped}) r) => [
      for (final f in r.files) '${f.name}/${f.contentType}/${f.bytes.length}/${f.bytes.isEmpty ? '' : f.bytes.first}',
      '|',
      for (final s in r.skipped) '${s.name}:${s.code}',
    ].join(',');

void main() {
  test('ZIP isolate\'да: натижа UI thread\'дагидек (расмлар, ўтказилганлар, байтлар)', () async {
    final picked = <BulkPickedFile>[
      (name: 'all.zip', bytes: _zip({'A-1.jpg': 10, 'dir/B-2.png': 20, '__MACOSX/._A-1.jpg': 5, 'notes.txt': 3, '.hidden.jpg': 4})),
      (name: 'C.webp', bytes: _bytes(8)),
      (name: 'broken.zip', bytes: Uint8List.fromList([1, 2, 3])),
    ];
    final viaIsolate = await prepareBulkImageFilesAsync(picked);
    expect(_sig(viaIsolate), _sig(prepareBulkImageFiles(picked)));
    expect([for (final f in viaIsolate.files) f.name], ['A-1.jpg', 'B-2.png', 'C.webp']);
    expect([for (final s in viaIsolate.skipped) s.code], containsAll(['FILE_TYPE_INVALID', 'ZIP_INVALID']));
  });

  test('ZIP йўқ — оғир иш йўқ, шу ерда (натижа бир хил)', () async {
    final picked = <BulkPickedFile>[(name: 'A-1.jpg', bytes: _bytes(3)), (name: 'x.gif', bytes: _bytes(3))];
    expect(_sig(await prepareBulkImageFilesAsync(picked)), _sig(prepareBulkImageFiles(picked)));
  });
}
