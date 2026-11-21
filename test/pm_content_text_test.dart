import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/models/pm_models.dart';

void main() {
  for (final (source, expected) in [
    ('a&#39;b', "a'b"),
    ('a&#x27;b', "a'b"),
    ('a&apos;b', "a'b"),
    ('&amp;#39; &amp;lt; &lt;b&gt;text&lt;/b&gt;', '&#39; &lt; <b>text</b>'),
    ('<b>first</b><BR/>second&nbsp;&quot;third&quot;', 'first\nsecond "third"'),
  ]) {
    test('PM decodes entities once: $source', () {
      expect(
        PmMessage(
          name: '',
          userId: '',
          contentHtml: source,
          timeText: '',
        ).contentText,
        expected,
      );
    });
  }
}
