import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

/// 背景修复三档。
enum RepairMode { solid, diffusion, texture }

extension RepairModeLabel on RepairMode {
  String get label => switch (this) {
        RepairMode.solid => '纯色填充',
        RepairMode.diffusion => '邻域扩散',
        RepairMode.texture => '纹理修补',
      };
}

img.Image decodeOrThrow(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('无法解码图片');
  return img.bakeOrientation(decoded);
}

Uint8List encodePng(img.Image image) =>
    Uint8List.fromList(img.encodePng(image));

/// 采样区域边缘主色（中位色），返回 ARGB。
int sampleBorderColor(img.Image image, ui.Rect rect) {
  final x0 = rect.left.floor().clamp(0, image.width - 1);
  final y0 = rect.top.floor().clamp(0, image.height - 1);
  final x1 = rect.right.ceil().clamp(0, image.width - 1);
  final y1 = rect.bottom.ceil().clamp(0, image.height - 1);
  final rs = <int>[], gs = <int>[], bs = <int>[];
  void add(int x, int y) {
    final p = image.getPixel(x, y);
    rs.add(p.r.toInt());
    gs.add(p.g.toInt());
    bs.add(p.b.toInt());
  }

  final stepX = math.max(1, (x1 - x0) ~/ 40);
  final stepY = math.max(1, (y1 - y0) ~/ 40);
  for (var x = x0; x <= x1; x += stepX) {
    if (y0 > 0) add(x, y0 - 1);
    if (y1 < image.height - 1) add(x, y1 + 1);
  }
  for (var y = y0; y <= y1; y += stepY) {
    if (x0 > 0) add(x0 - 1, y);
    if (x1 < image.width - 1) add(x1 + 1, y);
  }
  if (rs.isEmpty) return 0xFFFFFFFF;
  int median(List<int> v) {
    v.sort();
    return v[v.length ~/ 2];
  }

  return 0xFF000000 | (median(rs) << 16) | (median(gs) << 8) | median(bs);
}

/// 采样区域内与背景差异最大的主色（估算原字颜色）。
int sampleTextColor(img.Image image, ui.Rect rect, int bgArgb) {
  final bgR = (bgArgb >> 16) & 0xFF;
  final bgG = (bgArgb >> 8) & 0xFF;
  final bgB = bgArgb & 0xFF;
  final x0 = rect.left.floor().clamp(0, image.width - 1);
  final y0 = rect.top.floor().clamp(0, image.height - 1);
  final x1 = rect.right.ceil().clamp(0, image.width - 1);
  final y1 = rect.bottom.ceil().clamp(0, image.height - 1);
  var best = 0xFF111111;
  var bestDist = 0;
  final step = math.max(1, ((x1 - x0) * (y1 - y0)) ~/ 4000);
  var i = 0;
  for (var y = y0; y <= y1; y++) {
    for (var x = x0; x <= x1; x++, i++) {
      if (i % step != 0) continue;
      final p = image.getPixel(x, y);
      final d = (p.r.toInt() - bgR).abs() +
          (p.g.toInt() - bgG).abs() +
          (p.b.toInt() - bgB).abs();
      if (d > bestDist) {
        bestDist = d;
        best = 0xFF000000 |
            (p.r.toInt() << 16) |
            (p.g.toInt() << 8) |
            p.b.toInt();
      }
    }
  }
  return bestDist < 60 ? 0xFF111111 : best;
}

/// 对 [rect] 区域做背景修复，返回新图（不改入参）。
/// [expand] 为掩膜膨胀像素。
img.Image repairRegion(
    img.Image src, ui.Rect rect, RepairMode mode, int expand) {
  final image = img.Image.from(src);
  final x0 = (rect.left.floor() - expand).clamp(0, image.width - 1);
  final y0 = (rect.top.floor() - expand).clamp(0, image.height - 1);
  final x1 = (rect.right.ceil() + expand).clamp(0, image.width - 1);
  final y1 = (rect.bottom.ceil() + expand).clamp(0, image.height - 1);
  final w = x1 - x0 + 1;
  final h = y1 - y0 + 1;
  if (w <= 0 || h <= 0) return image;
  final bg = sampleBorderColor(src, rect);
  final bgR = (bg >> 16) & 0xFF, bgG = (bg >> 8) & 0xFF, bgB = bg & 0xFF;

  // 文字掩膜：与背景色差大的像素；膨胀一圈覆盖抗锯齿边缘。
  var mask = List<bool>.filled(w * h, false);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = src.getPixel(x0 + x, y0 + y);
      final d = (p.r.toInt() - bgR).abs() +
          (p.g.toInt() - bgG).abs() +
          (p.b.toInt() - bgB).abs();
      mask[y * w + x] = d > 70;
    }
  }
  // 若掩膜几乎为空（背景复杂/色差小），整框修复。
  final covered = mask.where((e) => e).length;
  if (covered < w * h * 0.01) {
    mask = List<bool>.filled(w * h, true);
  } else {
    final dilate = math.max(1, expand);
    final m2 = List<bool>.from(mask);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (!mask[y * w + x]) continue;
        for (var dy = -dilate; dy <= dilate; dy++) {
          for (var dx = -dilate; dx <= dilate; dx++) {
            final nx = x + dx, ny = y + dy;
            if (nx >= 0 && nx < w && ny >= 0 && ny < h) m2[ny * w + nx] = true;
          }
        }
      }
    }
    mask = m2;
  }

  switch (mode) {
    case RepairMode.solid:
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          if (mask[y * w + x]) {
            image.setPixelRgb(x0 + x, y0 + y, bgR, bgG, bgB);
          }
        }
      }
    case RepairMode.diffusion:
      _diffusionFill(image, src, mask, x0, y0, w, h);
    case RepairMode.texture:
      _textureFill(image, src, mask, x0, y0, w, h, bgR, bgG, bgB);
  }
  return image;
}

/// 邻域扩散（Telea 思想的简化多轮扩散）：从掩膜边缘向内逐层平均填充。
void _diffusionFill(img.Image image, img.Image src, List<bool> mask, int x0,
    int y0, int w, int h) {
  final known = List<bool>.generate(w * h, (i) => !mask[i]);
  // 区域外像素视为已知来源，通过边界采样参与。
  var remaining = mask.where((e) => e).length;
  var guard = 0;
  while (remaining > 0 && guard++ < w + h + 50) {
    final filledNow = <int>[];
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = y * w + x;
        if (known[i]) continue;
        var r = 0, g = 0, b = 0, n = 0;
        for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
          final nx = x + dx, ny = y + dy;
          if (nx < 0 || nx >= w || ny < 0 || ny >= h) {
            final px = (x0 + nx).clamp(0, src.width - 1);
            final py = (y0 + ny).clamp(0, src.height - 1);
            final p = src.getPixel(px, py);
            r += p.r.toInt();
            g += p.g.toInt();
            b += p.b.toInt();
            n++;
          } else if (known[ny * w + nx]) {
            final p = image.getPixel(x0 + nx, y0 + ny);
            r += p.r.toInt();
            g += p.g.toInt();
            b += p.b.toInt();
            n++;
          }
        }
        if (n > 0) {
          image.setPixelRgb(x0 + x, y0 + y, r ~/ n, g ~/ n, b ~/ n);
          filledNow.add(i);
        }
      }
    }
    if (filledNow.isEmpty) break;
    for (final i in filledNow) {
      known[i] = true;
      remaining--;
    }
  }
}

/// 纹理修补：把掩膜区上方/下方同宽纹理块平移覆盖，再扩散羽化边缘。
void _textureFill(img.Image image, img.Image src, List<bool> mask, int x0,
    int y0, int w, int h, int bgR, int bgG, int bgB) {
  // 优先取区域正上方同尺寸块，不够则取下方，再不够纯色。
  int? srcY;
  if (y0 - h >= 0) {
    srcY = y0 - h;
  } else if (y0 + 2 * h <= src.height) {
    srcY = y0 + h;
  }
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (!mask[y * w + x]) continue;
      if (srcY != null) {
        final p = src.getPixel(x0 + x, srcY + y);
        image.setPixelRgb(
            x0 + x, y0 + y, p.r.toInt(), p.g.toInt(), p.b.toInt());
      } else {
        image.setPixelRgb(x0 + x, y0 + y, bgR, bgG, bgB);
      }
    }
  }
  // 边缘羽化：掩膜边界像素与邻域平均一次。
  final copy = img.Image.from(image);
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      if (!mask[y * w + x]) continue;
      var r = 0, g = 0, b = 0;
      for (final (dx, dy) in const [(0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)]) {
        final p = copy.getPixel(x0 + x + dx, y0 + y + dy);
        r += p.r.toInt();
        g += p.g.toInt();
        b += p.b.toInt();
      }
      image.setPixelRgb(x0 + x, y0 + y, r ~/ 5, g ~/ 5, b ~/ 5);
    }
  }
}

/// 手动修补画笔：在 [center]（图片坐标）画半径 [radius] 的圆，
/// 颜色取圆环邻域平均色，模拟仿制修复。
img.Image manualBrush(img.Image src, ui.Offset center, double radius) {
  final image = img.Image.from(src);
  final cx = center.dx.round(), cy = center.dy.round();
  final r = radius.round().clamp(2, 400);
  final rs = <int>[], gs = <int>[], bs = <int>[];
  for (var a = 0; a < 36; a++) {
    final ang = a * math.pi / 18;
    final x = (cx + math.cos(ang) * (r + 4)).round();
    final y = (cy + math.sin(ang) * (r + 4)).round();
    if (x < 0 || y < 0 || x >= src.width || y >= src.height) continue;
    final p = src.getPixel(x, y);
    rs.add(p.r.toInt());
    gs.add(p.g.toInt());
    bs.add(p.b.toInt());
  }
  if (rs.isEmpty) return image;
  int median(List<int> v) {
    v.sort();
    return v[v.length ~/ 2];
  }

  final fr = median(rs), fg = median(gs), fb = median(bs);
  for (var y = cy - r; y <= cy + r; y++) {
    for (var x = cx - r; x <= cx + r; x++) {
      if (x < 0 || y < 0 || x >= image.width || y >= image.height) continue;
      final d = math.sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy));
      if (d > r) continue;
      if (d > r - 2) {
        // 边缘羽化
        final p = src.getPixel(x, y);
        image.setPixelRgb(x, y, (fr + p.r.toInt()) ~/ 2,
            (fg + p.g.toInt()) ~/ 2, (fb + p.b.toInt()) ~/ 2);
      } else {
        image.setPixelRgb(x, y, fr, fg, fb);
      }
    }
  }
  return image;
}

img.Image cropImage(img.Image src, ui.Rect rect) {
  final x = rect.left.floor().clamp(0, src.width - 1);
  final y = rect.top.floor().clamp(0, src.height - 1);
  final w = rect.width.floor().clamp(1, src.width - x);
  final h = rect.height.floor().clamp(1, src.height - y);
  return img.copyCrop(src, x: x, y: y, width: w, height: h);
}

img.Image rotate90(img.Image src, {required bool clockwise}) =>
    img.copyRotate(src, angle: clockwise ? 90 : -90);

img.Image flipHorizontal(img.Image src) => img.flipHorizontal(src);

/// OCR 原字样式估算结果：改字时默认沿用。
class EstimatedTextStyle {
  const EstimatedTextStyle({
    required this.fontSize,
    required this.colorValue,
    required this.fontFamily,
    required this.bold,
    required this.italic,
  });
  final double fontSize;
  final int colorValue;
  final String fontFamily; // sans / serif / mono
  final bool bold;
  final bool italic;
}

double _charWidthFactor(int rune) {
  if (rune == 0x20) return 0.30;
  if (rune >= 0x4E00 && rune <= 0x9FFF) return 1.0; // 汉字
  if (rune >= 0x30 && rune <= 0x39) return 0.56; // 数字
  if (rune >= 0x41 && rune <= 0x5A) return 0.68; // 大写
  if (rune >= 0x61 && rune <= 0x7A) return 0.52; // 小写
  return 0.38; // 标点等
}

/// 从原图文字区域估算原字字号、颜色、字体近似、粗细、斜体。
/// 字号按笔画包围盒高与文本宽度双路校准；颜色取笔画像素主色簇中位色；
/// 粗细按笔画宽度与字号比；衬线按横竖笔画粗细差；等宽按字符列带规整度。
EstimatedTextStyle estimateTextStyle(
    img.Image image, ui.Rect rect, String text) {
  final bg = sampleBorderColor(image, rect);
  final bgR = (bg >> 16) & 0xFF, bgG = (bg >> 8) & 0xFF, bgB = bg & 0xFF;
  final x0 = rect.left.floor().clamp(0, image.width - 1);
  final y0 = rect.top.floor().clamp(0, image.height - 1);
  final x1 = rect.right.ceil().clamp(0, image.width - 1);
  final y1 = rect.bottom.ceil().clamp(0, image.height - 1);
  final w = x1 - x0 + 1, h = y1 - y0 + 1;

  // 笔画掩膜与核心笔画像素（色差大，排除抗锯齿边缘）。
  final mask = List<bool>.filled(w * h, false);
  final core = <(int, int, int)>[];
  var minX = w, maxX = -1, minY = h, maxY = -1;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = image.getPixel(x0 + x, y0 + y);
      final d = (p.r.toInt() - bgR).abs() +
          (p.g.toInt() - bgG).abs() +
          (p.b.toInt() - bgB).abs();
      if (d > 80) {
        mask[y * w + x] = true;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
        if (d > 160) core.add((p.r.toInt(), p.g.toInt(), p.b.toInt()));
      }
    }
  }

  // 颜色：核心笔画像素按 32 级分桶，取最大桶的中位色。
  var colorValue = sampleTextColor(image, rect, bg);
  if (core.isNotEmpty) {
    final buckets = <int, List<(int, int, int)>>{};
    for (final c in core) {
      final key = (c.$1 >> 5) << 6 | (c.$2 >> 5) << 3 | (c.$3 >> 5);
      buckets.putIfAbsent(key, () => []).add(c);
    }
    final main = buckets.values.reduce((a, b) => a.length >= b.length ? a : b);
    int med(List<int> v) {
      v.sort();
      return v[v.length ~/ 2];
    }

    colorValue = 0xFF000000 |
        (med(main.map((c) => c.$1).toList()) << 16) |
        (med(main.map((c) => c.$2).toList()) << 8) |
        med(main.map((c) => c.$3).toList());
  }

  if (maxX < 0) {
    // 无笔画证据：按框高兜底。
    return EstimatedTextStyle(
      fontSize: (rect.height * 0.85).clamp(8, 600),
      colorValue: colorValue,
      fontFamily: 'sans',
      bold: false,
      italic: false,
    );
  }

  final glyphW = (maxX - minX + 1).toDouble();
  final glyphH = (maxY - minY + 1).toDouble();

  // 行带：按行投影找文字行，行高取中位。
  final rowHas = List<bool>.generate(
      h, (y) => mask.sublist(y * w, y * w + w).any((e) => e));
  final bands = <int>[];
  var bandStart = -1;
  for (var y = 0; y <= h; y++) {
    final has = y < h && rowHas[y];
    if (has && bandStart < 0) bandStart = y;
    if (!has && bandStart >= 0) {
      bands.add(y - bandStart);
      bandStart = -1;
    }
  }
  bands.sort();
  final lineGlyphH =
      bands.isEmpty ? glyphH : bands[bands.length ~/ 2].toDouble();

  // 字号双路校准：高路（字面高约 0.72em，纯小写约 0.52em）+ 宽路（字符宽系数和）。
  final runes = text.runes.toList();
  final hasTall = runes.any((r) =>
      (r >= 0x4E00 && r <= 0x9FFF) ||
      (r >= 0x30 && r <= 0x39) ||
      (r >= 0x41 && r <= 0x5A));
  final byHeight = lineGlyphH / (hasTall ? 0.72 : 0.52);
  final lines = text.split('\n');
  var maxFactor = 0.0;
  for (final line in lines) {
    final f = line.runes.fold(0.0, (s, r) => s + _charWidthFactor(r));
    if (f > maxFactor) maxFactor = f;
  }
  final byWidth = maxFactor > 0 ? glyphW / maxFactor : byHeight;
  var fontSize = byHeight * 0.65 + byWidth * 0.35;
  fontSize = fontSize.clamp(byHeight * 0.72, byHeight * 1.18).clamp(8, 800);

  // 笔画宽度：横/竖游程长度的低分位（细笔画方向）。
  List<int> runs({required bool horizontal}) {
    final out = <int>[];
    final outer = horizontal ? h : w;
    final inner = horizontal ? w : h;
    for (var o = 0; o < outer; o++) {
      var run = 0;
      for (var i = 0; i <= inner; i++) {
        final on = i < inner &&
            (horizontal ? mask[o * w + i] : mask[i * w + o]);
        if (on) {
          run++;
        } else {
          if (run > 0 && run <= lineGlyphH * 0.6) out.add(run);
          run = 0;
        }
      }
    }
    out.sort();
    return out;
  }

  double pct(List<int> v, double q) =>
      v.isEmpty ? 0 : v[(v.length * q).floor().clamp(0, v.length - 1)].toDouble();
  final hRuns = runs(horizontal: true);
  final vRuns = runs(horizontal: false);
  final strokeH = pct(hRuns, 0.35); // 横向游程 ≈ 竖笔画粗
  final strokeV = pct(vRuns, 0.35); // 纵向游程 ≈ 横笔画粗
  final stroke = math.min(
      strokeH == 0 ? strokeV : strokeH, strokeV == 0 ? strokeH : strokeV);
  final bold = stroke > 0 && stroke / fontSize > 0.115;

  // 字体近似：等宽（纯 ASCII/数字且列带数与字符数吻合）优先；
  // 衬线（横竖笔画粗细差大）；其余黑体。
  var fontFamily = 'sans';
  final asciiOnly = runes.every((r) => r < 0x3000);
  if (asciiOnly && runes.where((r) => r != 0x20).length >= 3) {
    final colHas = List<bool>.generate(
        w, (x) => List.generate(h, (y) => mask[y * w + x]).any((e) => e));
    var colBands = 0;
    var inBand = false;
    for (final has in colHas) {
      if (has && !inBand) colBands++;
      inBand = has;
    }
    final chars = runes.where((r) => r != 0x20).length;
    // 等宽数字每字一列带；比例字体亦然，故再看字宽系数：等宽时单字宽≈0.6em。
    final perChar = glyphW / math.max(1, chars);
    if (colBands >= chars && (perChar / fontSize - 0.6).abs() < 0.07) {
      fontFamily = 'mono';
    }
  }
  if (fontFamily == 'sans' &&
      strokeH > 0 &&
      strokeV > 0 &&
      (math.max(strokeH, strokeV) / math.min(strokeH, strokeV)) > 1.7) {
    fontFamily = 'serif';
  }

  // 斜体：上半部笔画重心相对下半部右移明显。
  double centroidX(int ya, int yb) {
    var sum = 0, n = 0;
    for (var y = ya; y < yb; y++) {
      for (var x = 0; x < w; x++) {
        if (mask[y * w + x]) {
          sum += x;
          n++;
        }
      }
    }
    return n == 0 ? 0 : sum / n;
  }

  final midY = minY + (glyphH ~/ 2);
  final shear = centroidX(minY, midY) - centroidX(midY, maxY + 1);
  final italic = glyphH > 0 && shear / glyphH > 0.14;

  return EstimatedTextStyle(
    fontSize: fontSize,
    colorValue: colorValue,
    fontFamily: fontFamily,
    bold: bold,
    italic: italic,
  );
}

/// 脱敏遮挡方式（真实账单字段处理用）。
enum MaskMode { mosaic, blur, solid }

extension MaskModeLabel on MaskMode {
  String get label => switch (this) {
        MaskMode.mosaic => '打码',
        MaskMode.blur => '模糊',
        MaskMode.solid => '遮挡',
      };
}

/// 对 [rect] 区域做脱敏处理，返回新图（不改入参）。
/// mosaic=像素块打码，blur=多次盒式模糊，solid=深色实心遮挡。
img.Image maskRegion(img.Image src, ui.Rect rect, MaskMode mode,
    {int pad = 6}) {
  final image = img.Image.from(src);
  final x0 = (rect.left.floor() - pad).clamp(0, image.width - 1);
  final y0 = (rect.top.floor() - pad).clamp(0, image.height - 1);
  final x1 = (rect.right.ceil() + pad).clamp(0, image.width - 1);
  final y1 = (rect.bottom.ceil() + pad).clamp(0, image.height - 1);
  if (x1 <= x0 || y1 <= y0) return image;
  switch (mode) {
    case MaskMode.solid:
      for (var y = y0; y <= y1; y++) {
        for (var x = x0; x <= x1; x++) {
          image.setPixelRgb(x, y, 38, 38, 38);
        }
      }
    case MaskMode.mosaic:
      final block = math.max(10, ((y1 - y0) / 2.2).round());
      for (var by = y0; by <= y1; by += block) {
        for (var bx = x0; bx <= x1; bx += block) {
          var r = 0, g = 0, b = 0, n = 0;
          for (var y = by; y < math.min(by + block, y1 + 1); y++) {
            for (var x = bx; x < math.min(bx + block, x1 + 1); x++) {
              final p = src.getPixel(x, y);
              r += p.r.toInt();
              g += p.g.toInt();
              b += p.b.toInt();
              n++;
            }
          }
          if (n == 0) continue;
          for (var y = by; y < math.min(by + block, y1 + 1); y++) {
            for (var x = bx; x < math.min(bx + block, x1 + 1); x++) {
              image.setPixelRgb(x, y, r ~/ n, g ~/ n, b ~/ n);
            }
          }
        }
      }
    case MaskMode.blur:
      final radius = math.max(6, ((y1 - y0) / 2.5).round());
      var current = img.Image.from(src);
      for (var pass = 0; pass < 3; pass++) {
        final next = img.Image.from(current);
        for (var y = y0; y <= y1; y++) {
          for (var x = x0; x <= x1; x++) {
            var r = 0, g = 0, b = 0, n = 0;
            for (var dy = -radius; dy <= radius; dy += 3) {
              for (var dx = -radius; dx <= radius; dx += 3) {
                final px = (x + dx).clamp(x0, x1);
                final py = (y + dy).clamp(y0, y1);
                final p = current.getPixel(px, py);
                r += p.r.toInt();
                g += p.g.toInt();
                b += p.b.toInt();
                n++;
              }
            }
            next.setPixelRgb(x, y, r ~/ n, g ~/ n, b ~/ n);
          }
        }
        current = next;
      }
      for (var y = y0; y <= y1; y++) {
        for (var x = x0; x <= x1; x++) {
          final p = current.getPixel(x, y);
          image.setPixelRgb(x, y, p.r.toInt(), p.g.toInt(), p.b.toInt());
        }
      }
  }
  return image;
}
