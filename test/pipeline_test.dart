import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_text_editor/pipeline.dart';

void main() {
  test('改字自适应字号：变长缩小、变短保持原字号', () {
    expect(fitFontSize(originalFontSize: 100, boxWidth: 300, newText: '256'),
        100);
    final shrunk =
        fitFontSize(originalFontSize: 100, boxWidth: 300, newText: '1234567890');
    expect(shrunk, lessThan(100));
    expect(shrunk, greaterThan(40));
  });
  test('图层吸附到画布中心并给出辅助线', () {
    final r2 = snapRect(const Rect.fromLTWH(345, 10, 100, 40),
        const Size(800, 600), const []);
    expect(r2.rect.center.dx, 400);
    expect(r2.guideX, 400);
  });
  test('流水线步骤齐全', () {
    expect(PipelineStep.values.length, 5);
  });
}
