import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_text_editor/image_ops.dart';
import 'package:image_text_editor/models.dart';

img.Image makePoster() {
  final image = img.Image(width: 400, height: 300);
  img.fill(image, color: img.ColorRgb8(255, 243, 224));
  // 模拟文字笔画：深色矩形条（模拟数据）
  img.fillRect(image,
      x1: 100, y1: 120, x2: 300, y2: 150, color: img.ColorRgb8(20, 20, 20));
  return image;
}

void main() {
  const rect = Rect.fromLTWH(100, 120, 200, 30);

  test('纯色修复抹掉模拟文字且不改原图', () {
    final src = makePoster();
    final out = repairRegion(src, rect, RepairMode.solid, 3);
    final p = out.getPixel(200, 135);
    expect(p.r, greaterThan(240));
    // 原图未被改动
    expect(src.getPixel(200, 135).r, lessThan(60));
  });

  test('邻域扩散修复抹掉模拟文字', () {
    final out = repairRegion(makePoster(), rect, RepairMode.diffusion, 3);
    expect(out.getPixel(200, 135).r, greaterThan(230));
  });

  test('纹理修补不崩溃且改变文字区', () {
    final out = repairRegion(makePoster(), rect, RepairMode.texture, 3);
    expect(out.width, 400);
    expect(out.getPixel(200, 135).r, greaterThan(200));
  });

  test('手动画笔改变涂抹区', () {
    final out = manualBrush(makePoster(), const Offset(200, 135), 30);
    expect(out.getPixel(200, 135).r, greaterThan(200));
  });

  test('裁剪与旋转尺寸正确', () {
    final cropped = cropImage(makePoster(), const Rect.fromLTWH(50, 50, 200, 100));
    expect(cropped.width, 200);
    expect(cropped.height, 100);
    final rotated = rotate90(makePoster(), clockwise: true);
    expect(rotated.width, 300);
    expect(rotated.height, 400);
  });

  test('采样背景色与文字色', () {
    final src = makePoster();
    final bg = sampleBorderColor(src, rect);
    expect((bg >> 16) & 0xFF, greaterThan(240));
    final fg = sampleTextColor(src, rect, bg);
    expect((fg >> 16) & 0xFF, lessThan(80));
  });

  test('文字图层 JSON 往返', () {
    final layer = TextLayer(
      id: 'a',
      text: '模拟文字',
      rect: rect,
      fontSize: 40,
      source: 'ocr',
      originalRect: rect,
    );
    final back = TextLayer.fromJson(layer.toJson());
    expect(back.text, '模拟文字');
    expect(back.rect, rect);
    expect(back.source, 'ocr');
  });

  // 模拟数字笔画：字面高 72px（约 100 号字），三位数字。
  img.Image makeDigits({required int stroke, required img.Color color}) {
    final image = img.Image(width: 400, height: 300);
    img.fill(image, color: img.ColorRgb8(255, 255, 255));
    for (var i = 0; i < 3; i++) {
      final x = 60 + i * 62;
      // 竖笔画 + 横笔画，模拟数字骨架（模拟数据）
      img.fillRect(image, x1: x, y1: 100, x2: x + stroke, y2: 172, color: color);
      img.fillRect(image, x1: x, y1: 100, x2: x + 44, y2: 100 + stroke, color: color);
      img.fillRect(image, x1: x, y1: 172 - stroke, x2: x + 44, y2: 172, color: color);
    }
    return image;
  }

  test('估算原字样式：红色粗体数字字号颜色粗细', () {
    final src = makeDigits(stroke: 15, color: img.ColorRgb8(220, 30, 30));
    final st = estimateTextStyle(
        src, const Rect.fromLTWH(55, 95, 200, 82), '128');
    // 颜色接近原红色
    expect((st.colorValue >> 16) & 0xFF, greaterThan(190));
    expect((st.colorValue >> 8) & 0xFF, lessThan(70));
    // 字号接近 100（72/0.72），容差 25%
    expect(st.fontSize, inInclusiveRange(75, 125));
    expect(st.bold, isTrue);
  });

  test('估算原字样式：黑色细体不误判粗体', () {
    final src = makeDigits(stroke: 6, color: img.ColorRgb8(15, 15, 15));
    final st = estimateTextStyle(
        src, const Rect.fromLTWH(55, 95, 200, 82), '128');
    expect((st.colorValue >> 16) & 0xFF, lessThan(60));
    expect(st.fontSize, inInclusiveRange(75, 125));
    expect(st.bold, isFalse);
  });
}
