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
    this.weight = 400,
    this.letterSpacing = 0,
  });
  final double fontSize;
  final int colorValue;
  final String fontFamily; // sans / serif / mono
  final bool bold;
  final bool italic;
  final int weight; // 400 常规 / 600 中粗 / 800 粗体
  final double letterSpacing; // 图片像素
}

double _charWidthFactor(int rune) {
  if (rune == 0x20) return 0.30;
  if (rune >= 0x4E00 && rune <= 0x9FFF) return 1.0; // 汉字
  if (rune >= 0x30 && rune <= 0x39) return 0.56; // 数字
  if (rune >= 0x41 && rune <= 0x5A) return 0.68; // 大写
  if (rune >= 0x61 && rune <= 0x7A) return 0.52; // 小写
  return 0.38; // 标点等
}

/// 从原图文字区域估算原字字号、颜色、字体近似、粗细、斜体、字距。
///
/// v1.3.2 深挖要点：
/// - 背景取框内最大色簇（16 级分桶抗 JPEG 噪声），不用框外边缘，
///   避免气泡外灰底误判（白底黑字采成黄色事故根因）。
/// - 前景掩膜用加权色距 + Otsu 自适应阈值，同亮度彩色字（红字绿底、
///   粉字白底）也能分离，不再只靠亮度差。
/// - 连通域过滤：散点噪声、图标/徽章大色块不参与颜色与字号估算。
/// - 颜色取核心笔画像素最大色簇中位色，低对比噪声簇按面积×色距打分剔除。
/// - 字号：汉字字面高约 0.90em、西文大写/数字约 0.72em、纯小写约
///   0.52em，分开校准（旧版汉字误用 0.72，字号估大两成）；
///   高宽双路加权，宽路富余量折算字距。
EstimatedTextStyle estimateTextStyle(
    img.Image image, ui.Rect rect, String text) {
  final x0 = rect.left.floor().clamp(0, image.width - 1);
  final y0 = rect.top.floor().clamp(0, image.height - 1);
  final x1 = rect.right.ceil().clamp(0, image.width - 1);
  final y1 = rect.bottom.ceil().clamp(0, image.height - 1);
  final w = x1 - x0 + 1, h = y1 - y0 + 1;

  // 全框像素缓存，避免反复 getPixel。
  final rs = List<int>.filled(w * h, 0);
  final gs = List<int>.filled(w * h, 0);
  final bs = List<int>.filled(w * h, 0);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = image.getPixel(x0 + x, y0 + y);
      final i = y * w + x;
      rs[i] = p.r.toInt();
      gs[i] = p.g.toInt();
      bs[i] = p.b.toInt();
    }
  }
  int med(List<int> v) {
    final l = List<int>.from(v)..sort();
    return l[l.length ~/ 2];
  }

  // 背景：16 级分桶最大簇中位色。
  final bgBuckets = <int, List<int>>{};
  for (var i = 0; i < w * h; i++) {
    final key = (rs[i] >> 4) << 8 | (gs[i] >> 4) << 4 | (bs[i] >> 4);
    bgBuckets.putIfAbsent(key, () => []).add(i);
  }
  final bgIdx =
      bgBuckets.values.reduce((a, b) => a.length >= b.length ? a : b);
  final bgR = med(bgIdx.map((i) => rs[i]).toList());
  final bgG = med(bgIdx.map((i) => gs[i]).toList());
  final bgB = med(bgIdx.map((i) => bs[i]).toList());

  // 加权色距（人眼权重），Otsu 自适应阈值。
  final dist = List<double>.filled(w * h, 0);
  final hist = List<int>.filled(256, 0);
  for (var i = 0; i < w * h; i++) {
    final dr = rs[i] - bgR, dg = gs[i] - bgG, db = bs[i] - bgB;
    final d = math.sqrt(0.30 * dr * dr + 0.59 * dg * dg + 0.11 * db * db);
    dist[i] = d;
    hist[d.round().clamp(0, 255)]++;
  }
  var threshold = 42.0;
  {
    final total = w * h;
    var sumAll = 0.0;
    for (var t = 0; t < 256; t++) {
      sumAll += t * hist[t];
    }
    var sumB = 0.0, wB = 0, bestVar = -1.0, bestT = 42;
    for (var t = 0; t < 256; t++) {
      wB += hist[t];
      if (wB == 0) continue;
      final wF = total - wB;
      if (wF == 0) break;
      sumB += t * hist[t];
      final mB = sumB / wB, mF = (sumAll - sumB) / wF;
      final v = wB * wF * (mB - mF) * (mB - mF);
      if (v > bestVar) {
        bestVar = v;
        bestT = t;
      }
    }
    threshold = bestT.toDouble().clamp(26, 95);
  }

  var mask = List<bool>.generate(w * h, (i) => dist[i] > threshold);

  // 连通域过滤：去散点噪声与图标/徽章大色块。
  mask = _filterComponents(mask, w, h);

  var minX = w, maxX = -1, minY = h, maxY = -1, maskCount = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (!mask[y * w + x]) continue;
      maskCount++;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
  }

  // 颜色：核心笔画（色距大）最大色簇中位色；无核心则用全部掩膜像素。
  int pickColor(List<int> idx) {
    final buckets = <int, List<int>>{};
    for (final i in idx) {
      final key = (rs[i] >> 4) << 8 | (gs[i] >> 4) << 4 | (bs[i] >> 4);
      buckets.putIfAbsent(key, () => []).add(i);
    }
    double score(List<int> b) {
      var sd = 0.0;
      for (final i in b) {
        sd += dist[i];
      }
      return b.length * (0.45 + (sd / b.length) / 160);
    }

    final main = buckets.values.reduce((a, b) => score(a) >= score(b) ? a : b);
    return 0xFF000000 |
        (med(main.map((i) => rs[i]).toList()) << 16) |
        (med(main.map((i) => gs[i]).toList()) << 8) |
        med(main.map((i) => bs[i]).toList());
  }

  final coreIdx = <int>[];
  final maskIdx = <int>[];
  for (var i = 0; i < w * h; i++) {
    if (!mask[i]) continue;
    maskIdx.add(i);
    if (dist[i] > math.max(threshold * 1.7, 70)) coreIdx.add(i);
  }
  final colorValue = maskIdx.isEmpty
      ? 0xFF111111
      : pickColor(coreIdx.length >= 8 ? coreIdx : maskIdx);

  if (maxX < 0 || maskCount < 6) {
    return EstimatedTextStyle(
      fontSize: (rect.height * 0.8).clamp(8, 600),
      colorValue: colorValue,
      fontFamily: 'sans',
      bold: false,
      italic: false,
    );
  }

  final glyphW = (maxX - minX + 1).toDouble();
  final glyphH = (maxY - minY + 1).toDouble();

  // 行带：行投影分行，行高取中位（剔除过矮的标点行/噪声行）。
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
  final sortedBands = List<int>.from(bands)..sort();
  var lineGlyphH =
      sortedBands.isEmpty ? glyphH : sortedBands[sortedBands.length ~/ 2].toDouble();
  // 多行时中位行可能含上下行粘连，取不低于中位 55% 的最小众数带高更稳：
  // 若存在明显更矮且数量不少的带，说明中位被粘连带拉高，回落到矮带。
  if (sortedBands.length >= 3) {
    final low = sortedBands[sortedBands.length ~/ 4].toDouble();
    if (low >= 8 && low < lineGlyphH * 0.72) lineGlyphH = low;
  }

  // 字号双路校准。
  final runes = text.runes.toList();
  final cjk = runes.where((r) => r >= 0x4E00 && r <= 0x9FFF).length;
  final tall = runes
      .where((r) =>
          (r >= 0x30 && r <= 0x39) || (r >= 0x41 && r <= 0x5A))
      .length;
  final double heightFactor;
  if (cjk > 0 && cjk >= runes.length * 0.3) {
    heightFactor = 0.90; // 汉字字面几乎占满 em
  } else if (cjk > 0 || tall > 0) {
    heightFactor = 0.78; // 汉字与西文/数字混排
  } else {
    heightFactor = 0.52; // 纯小写 x 高
  }
  final byHeight = lineGlyphH / heightFactor;
  final lines = text.split('\n');
  var maxFactor = 0.0;
  var maxLineChars = 0;
  for (final line in lines) {
    final f = line.runes.fold(0.0, (s, r) => s + _charWidthFactor(r));
    if (f > maxFactor) {
      maxFactor = f;
      maxLineChars = line.runes.where((r) => r != 0x20).length;
    }
  }
  final byWidth = maxFactor > 0 ? glyphW / maxFactor : byHeight;
  var fontSize = byHeight * 0.62 + byWidth * 0.38;
  fontSize = fontSize.clamp(byHeight * 0.80, byHeight * 1.08);
  final bandLines = bands.where((b) => b >= 8 && b >= lineGlyphH * 0.5).length;
  final lineCount = math.max(1, math.max(bandLines, lines.length));
  final capByBox = rect.height / lineCount * 1.04;
  if (fontSize > capByBox) fontSize = capByBox;
  fontSize = fontSize.clamp(8, 800);

  // 字距：宽路富余折算（海报大标题常加字距，不估则新字挤成一团）。
  var letterSpacing = 0.0;
  if (maxLineChars >= 3 && maxFactor > 0) {
    final excess = glyphW - fontSize * maxFactor;
    if (excess > fontSize * 0.12) {
      letterSpacing =
          (excess / (maxLineChars - 1)).clamp(0, fontSize * 0.35);
    }
  }

  // 笔画宽度：横/竖游程低分位。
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
  final strokeH = pct(hRuns, 0.35);
  final strokeV = pct(vRuns, 0.35);
  final stroke = math.min(
      strokeH == 0 ? strokeV : strokeH, strokeV == 0 ? strokeH : strokeV);
  final ratio = stroke > 0 ? stroke / fontSize : 0.0;
  // 小字号渲染笔画相对偏粗，粗体门槛随字号下调而抬高，防小字误判粗体。
  final boldBar = fontSize < 36 ? 0.17 : 0.13;
  final weight = ratio >= boldBar ? 800 : (ratio >= boldBar - 0.025 ? 600 : 400);
  final bold = weight >= 700;

  // 字体近似：等宽优先，衬线看横竖粗细差，其余黑体。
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

  // 斜体：上半部重心相对下半部右移。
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
    weight: weight,
    letterSpacing: letterSpacing,
  );
}

/// 连通域过滤：去掉散点噪声（面积过小）与图标/徽章（实心大块、
/// 高度远超文字行）。过滤后若几乎为空则回退原掩膜。
List<bool> _filterComponents(List<bool> mask, int w, int h) {
  final label = List<int>.filled(w * h, -1);
  final comps = <({int area, int minX, int maxX, int minY, int maxY})>[];
  final stack = <int>[];
  for (var s = 0; s < w * h; s++) {
    if (!mask[s] || label[s] >= 0) continue;
    final id = comps.length;
    var area = 0, minX = w, maxX = -1, minY = h, maxY = -1;
    stack
      ..clear()
      ..add(s);
    label[s] = id;
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      area++;
      final x = i % w, y = i ~/ w;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      for (final j in [i - 1, i + 1, i - w, i + w]) {
        if (j < 0 || j >= w * h || label[j] >= 0 || !mask[j]) continue;
        // 防止跨行串联
        if ((j - i).abs() == 1 && j ~/ w != y) continue;
        label[j] = id;
        stack.add(j);
      }
    }
    comps.add((area: area, minX: minX, maxX: maxX, minY: minY, maxY: maxY));
  }
  if (comps.isEmpty) return mask;

  final heights = comps
      .where((c) => c.area >= 4)
      .map((c) => c.maxY - c.minY + 1)
      .toList()
    ..sort();
  final medH = heights.isEmpty ? h : heights[heights.length ~/ 2];
  final minArea = math.max(3, (w * h * 0.0004).round());

  final keep = List<bool>.filled(comps.length, false);
  for (var id = 0; id < comps.length; id++) {
    final c = comps[id];
    final cw = c.maxX - c.minX + 1, ch = c.maxY - c.minY + 1;
    if (c.area < minArea) continue; // 散点噪声
    final fill = c.area / (cw * ch);
    // 实心大块（图标/徽章/色条）：填充率极高且尺寸接近或超过字高
    if (fill > 0.82 && math.min(cw, ch) > medH * 0.75) continue;
    // 高度远超典型字高的大块（整图装饰）
    if (ch > medH * 2.2 && c.area > w * h * 0.08) continue;
    keep[id] = true;
  }
  var kept = 0;
  final out = List<bool>.filled(w * h, false);
  for (var i = 0; i < w * h; i++) {
    if (mask[i] && label[i] >= 0 && keep[label[i]]) {
      out[i] = true;
      kept++;
    }
  }
  // 过滤过头（真字被误删）则回退，避免无笔画可用。
  final total = mask.where((e) => e).length;
  if (kept < total * 0.25) return mask;
  return out;
}
