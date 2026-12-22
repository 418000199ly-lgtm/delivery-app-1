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

  test('回归：白底黑字小字不采成黄色且字号不放大', () {
    // 灰底 + 白气泡 + 黑色小字笔画（两行，字面高约20px≈28号字）+ 黄色噪声
    final image = img.Image(width: 800, height: 300);
    img.fill(image, color: img.ColorRgb8(237, 237, 237));
    img.fillRect(image, x1: 50, y1: 50, x2: 750, y2: 170, color: img.ColorRgb8(255, 255, 255));
    for (var line = 0; line < 2; line++) {
      final y = 75 + line * 45;
      for (var i = 0; i < 12; i++) {
        final x = 80 + i * 34;
        img.fillRect(image, x1: x, y1: y, x2: x + 3, y2: y + 20, color: img.ColorRgb8(17, 17, 17));
        img.fillRect(image, x1: x, y1: y, x2: x + 24, y2: y + 3, color: img.ColorRgb8(17, 17, 17));
        img.fillRect(image, x1: x, y1: y + 17, x2: x + 24, y2: y + 20, color: img.ColorRgb8(17, 17, 17));
      }
    }
    // 黄色噪声像素（浅色低对比，必须剔除）
    for (var i = 0; i < 400; i++) {
      image.setPixelRgb(60 + (i * 37) % 680, 55 + (i * 53) % 110, 255, 235, 120);
    }
    final st = estimateTextStyle(image, const Rect.fromLTWH(70, 65, 520, 95), '在的父皇有什么要我办的');
    // 颜色接近黑色，绝不是黄色
    expect((st.colorValue >> 16) & 0xFF, lessThan(70));
    expect((st.colorValue >> 8) & 0xFF, lessThan(70));
    expect(st.colorValue & 0xFF, lessThan(70));
    // 字号接近28号小字，不放大（上限为单行框高约48）
    expect(st.fontSize, inInclusiveRange(18, 48));
    expect(st.bold, isFalse);
  });

  // 汉字笔画模拟：字面高 45px ≈ 50 号字（0.90em），四字。
  img.Image makeCjk({required img.Color bg, required img.Color fg, int gap = 50, int stroke = 5}) {
    final image = img.Image(width: 500, height: 200);
    img.fill(image, color: bg);
    for (var i = 0; i < 4; i++) {
      final x = 60 + i * gap;
      img.fillRect(image, x1: x, y1: 70, x2: x + stroke, y2: 115, color: fg);
      img.fillRect(image, x1: x, y1: 70, x2: x + 40, y2: 70 + stroke, color: fg);
      img.fillRect(image, x1: x, y1: 90, x2: x + 40, y2: 90 + stroke, color: fg);
      img.fillRect(image, x1: x, y1: 115 - stroke, x2: x + 40, y2: 115, color: fg);
      img.fillRect(image, x1: x + 40 - stroke, y1: 70, x2: x + 40, y2: 115, color: fg);
    }
    return image;
  }

  test('回归：汉字字号按0.90em校准不估大', () {
    final src = makeCjk(bg: img.ColorRgb8(255, 255, 255), fg: img.ColorRgb8(20, 20, 20));
    final st = estimateTextStyle(src, const Rect.fromLTWH(50, 60, 260, 70), '模拟海报');
    expect(st.fontSize, inInclusiveRange(42, 60));
    expect((st.colorValue >> 16) & 0xFF, lessThan(70));
  });

  test('回归：红底白字采白不采红', () {
    final src = makeCjk(bg: img.ColorRgb8(200, 30, 30), fg: img.ColorRgb8(255, 255, 255));
    final st = estimateTextStyle(src, const Rect.fromLTWH(50, 60, 260, 70), '模拟海报');
    expect((st.colorValue >> 16) & 0xFF, greaterThan(220));
    expect((st.colorValue >> 8) & 0xFF, greaterThan(220));
    expect(st.fontSize, inInclusiveRange(42, 60));
  });

  test('回归：橙字白底同亮度彩字能分离', () {
    final src = makeCjk(bg: img.ColorRgb8(255, 255, 255), fg: img.ColorRgb8(245, 130, 20));
    final st = estimateTextStyle(src, const Rect.fromLTWH(50, 60, 260, 70), '模拟海报');
    expect((st.colorValue >> 16) & 0xFF, greaterThan(200));
    expect((st.colorValue >> 8) & 0xFF, inInclusiveRange(90, 175));
    expect(st.colorValue & 0xFF, lessThan(80));
  });

  test('回归：框内彩色图标块不劫持文字颜色', () {
    final src = makeCjk(bg: img.ColorRgb8(255, 255, 255), fg: img.ColorRgb8(20, 20, 20));
    // 左侧实心绿色图标块（模拟数据）
    img.fillRect(src, x1: 8, y1: 68, x2: 48, y2: 118, color: img.ColorRgb8(0, 180, 60));
    final st = estimateTextStyle(src, const Rect.fromLTWH(0, 60, 320, 70), '模拟海报');
    expect((st.colorValue >> 8) & 0xFF, lessThan(80));
    expect(st.fontSize, inInclusiveRange(38, 62));
  });

  test('回归：海报大字距能估出', () {
    final src = makeCjk(bg: img.ColorRgb8(30, 30, 60), fg: img.ColorRgb8(255, 215, 0), gap: 95);
    final st = estimateTextStyle(src, const Rect.fromLTWH(50, 60, 400, 70), '模拟海报');
    expect(st.letterSpacing, greaterThan(8));
    expect((st.colorValue >> 16) & 0xFF, greaterThan(220));
  });
}
