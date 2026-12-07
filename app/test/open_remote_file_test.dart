// Files opened from a link are saved under a name every file system accepts,
// and never outside the temporary folder.
import 'package:flutter_test/flutter_test.dart';
import 'package:warrantra/core/utils/open_remote_file.dart';

void main() {
  test('keeps ordinary names', () {
    expect(safeFileName('warrantra-inventory-2026-12-07.pdf'), 'warrantra-inventory-2026-12-07.pdf');
    expect(safeFileName('Warrantra claim pack - Bosch Serie 6 Waschmaschine.pdf'), 'Warrantra claim pack - Bosch Serie 6 Waschmaschine.pdf');
  });

  test('replaces path separators and reserved characters', () {
    expect(safeFileName('../../etc/passwd'), '.._.._etc_passwd');
    expect(safeFileName('Claim pack - TV 55" 4K: Sony/LG?.pdf'), 'Claim pack - TV 55_ 4K_ Sony_LG_.pdf');
    expect(safeFileName('a\\b\nc.pdf'), 'a_b_c.pdf');
  });

  test('never empty or a folder name', () {
    expect(safeFileName(''), 'document');
    expect(safeFileName('  '), 'document');
    expect(safeFileName('..'), 'document');
  });
}
