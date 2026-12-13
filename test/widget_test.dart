import 'package:flutter_test/flutter_test.dart';
import 'package:swipe_clean/services/similarity.dart';
import 'package:swipe_clean/utils/format.dart';

void main() {
  test('formatBytes', () {
    expect(formatBytes(500), '500 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(5 * 1024 * 1024 * 1024), '5.0 GB');
  });

  test('hamming distance', () {
    expect(hamming(0, 0), 0);
    expect(hamming(0, 7), 3);
    expect(hamming(-1, 0), 64);
  });
}
