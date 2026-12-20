import 'dart:math' as math;
import 'dart:ui';

/// 改字流水线（自研实现，借鉴 manga-image-translator 的方法划分，
/// 不含其 GPL 代码）：检测 → OCR → 掩膜擦字修复 → 按原样式重写。
enum PipelineStep { detect, recognize, eraseRepair, rewrite, export }

extension PipelineStepLabel on PipelineStep {
  String get label => switch (this) {
        PipelineStep.detect => '检测文字区域',
        PipelineStep.recognize => 'OCR识别',
        PipelineStep.eraseRepair => '擦除原字修复背景',
        PipelineStep.rewrite => '按原样式重写',
        PipelineStep.export => '导出相册',
      };
}

/// 新文本重写时字号自适应：文本变长则缩小字号适配原框宽，
/// 变短保持原字号（不放大，避免与原图风格不一致）。
double fitFontSize({
  required double originalFontSize,
  required double boxWidth,
  required String newText,
}) {
  if (newText.isEmpty || boxWidth <= 0) return originalFontSize;
  double widthFactor = 0;
  for (final r in newText.runes) {
    if (r == 0x20) {
      widthFactor += 0.30;
    } else if (r >= 0x4E00 && r <= 0x9FFF) {
      widthFactor += 1.0;
    } else if (r >= 0x30 && r <= 0x39) {
      widthFactor += 0.56;
    } else if (r >= 0x41 && r <= 0x5A) {
      widthFactor += 0.68;
    } else if (r >= 0x61 && r <= 0x7A) {
      widthFactor += 0.52;
    } else {
      widthFactor += 0.38;
    }
  }
  final needed = originalFontSize * widthFactor;
  if (needed <= boxWidth) return originalFontSize;
  return math.max(8, originalFontSize * boxWidth / needed);
}

/// 图层吸附结果（借鉴 pro_image_editor 交互思路，自研实现）。
class SnapResult {
  const SnapResult(this.rect, this.guideX, this.guideY);
  final Rect rect;
  final double? guideX; // 竖直辅助线 x（图片坐标）
  final double? guideY; // 水平辅助线 y
}

/// 拖动图层时吸附到画布中心/边缘与其他图层中心/边缘，
/// 阈值 [threshold]（图片坐标像素）。
SnapResult snapRect(Rect moving, Size canvas, List<Rect> others,
    {double threshold = 12}) {
  final xTargets = <double>[0, canvas.width / 2, canvas.width];
  final yTargets = <double>[0, canvas.height / 2, canvas.height];
  for (final o in others) {
    xTargets.addAll([o.left, o.center.dx, o.right]);
    yTargets.addAll([o.top, o.center.dy, o.bottom]);
  }
  double? guideX, guideY;
  var dx = 0.0, dy = 0.0;
  var bestX = threshold, bestY = threshold;
  for (final edge in [moving.left, moving.center.dx, moving.right]) {
    for (final t in xTargets) {
      final d = (t - edge).abs();
      if (d < bestX) {
        bestX = d;
        dx = t - edge;
        guideX = t;
      }
    }
  }
  for (final edge in [moving.top, moving.center.dy, moving.bottom]) {
    for (final t in yTargets) {
      final d = (t - edge).abs();
      if (d < bestY) {
        bestY = d;
        dy = t - edge;
        guideY = t;
      }
    }
  }
  return SnapResult(moving.shift(Offset(dx, dy)), guideX, guideY);
}
