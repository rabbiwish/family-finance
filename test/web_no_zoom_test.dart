import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // Flutter swaps the page's viewport tag at startup for one that allows zoom,
  // so the tag alone is not enough (#32).
  test('web page keeps putting the no-zoom rule back', () {
    final String html = File('web/index.html').readAsStringSync();
    expect('maximum-scale=1.0, user-scalable=no'.allMatches(html).length, 2);
    expect(html, contains('new MutationObserver(keep)'));
    expect(html, contains("'gesturestart'"));
    expect(html, contains('font-size: 16px !important'));
  });
}
