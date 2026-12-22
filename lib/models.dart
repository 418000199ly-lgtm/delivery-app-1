import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

/// 文字图层。坐标系：以当前背景图左上角为原点的像素坐标。
class TextLayer {
  TextLayer({
    required this.id,
    required this.text,
    required this.rect,
    this.fontSize = 48,
    this.colorValue = 0xFF111111,
    this.bold = false,
    this.italic = false,
    this.align = TextAlign.left,
    this.rotation = 0,
    this.fontFamily = 'sans',
    this.weight = 400,
    this.letterSpacing = 0,
    this.visible = true,
    this.locked = false,
    this.source = 'manual',
    this.confidence,
    this.originalRect,
    this.repaired = false,
  });

  String id;
  String text;
  Rect rect;
  double fontSize;
  int colorValue;
  bool bold;
  bool italic;
  TextAlign align;
  double rotation; // 弧度
  String fontFamily;
  int weight; // 400/600/800
  double letterSpacing;
  bool visible;
  bool locked;
  String source; // ocr / manual
  double? confidence;
  Rect? originalRect; // OCR 原始框，背景修复定位用
  bool repaired; // 旧字是否已做背景修复

  Color get color => Color(colorValue);
  Offset get center => rect.center;

  TextLayer copy() => TextLayer(
        id: id,
        text: text,
        rect: rect,
        fontSize: fontSize,
        colorValue: colorValue,
        bold: bold,
        italic: italic,
        align: align,
        rotation: rotation,
        fontFamily: fontFamily,
        weight: weight,
        letterSpacing: letterSpacing,
        visible: visible,
        locked: locked,
        source: source,
        confidence: confidence,
        originalRect: originalRect,
        repaired: repaired,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'rect': [rect.left, rect.top, rect.width, rect.height],
        'fontSize': fontSize,
        'color': colorValue,
        'bold': bold,
        'italic': italic,
        'align': align.index,
        'rotation': rotation,
        'fontFamily': fontFamily,
        'weight': weight,
        'letterSpacing': letterSpacing,
        'visible': visible,
        'locked': locked,
        'source': source,
        'confidence': confidence,
        'originalRect': originalRect == null
            ? null
            : [
                originalRect!.left,
                originalRect!.top,
                originalRect!.width,
                originalRect!.height
              ],
        'repaired': repaired,
      };

  static Rect _rect(dynamic v) {
    final l = (v as List).cast<num>();
    return Rect.fromLTWH(
        l[0].toDouble(), l[1].toDouble(), l[2].toDouble(), l[3].toDouble());
  }

  factory TextLayer.fromJson(Map<String, dynamic> j) => TextLayer(
        id: j['id'] as String,
        text: j['text'] as String,
        rect: _rect(j['rect']),
        fontSize: (j['fontSize'] as num).toDouble(),
        colorValue: j['color'] as int,
        bold: j['bold'] as bool? ?? false,
        italic: j['italic'] as bool? ?? false,
        align: TextAlign.values[(j['align'] as int? ?? 0)
            .clamp(0, TextAlign.values.length - 1)],
        rotation: (j['rotation'] as num? ?? 0).toDouble(),
        fontFamily: j['fontFamily'] as String? ?? 'sans',
        weight: j['weight'] as int? ?? ((j['bold'] as bool? ?? false) ? 800 : 400),
        letterSpacing: (j['letterSpacing'] as num? ?? 0).toDouble(),
        visible: j['visible'] as bool? ?? true,
        locked: j['locked'] as bool? ?? false,
        source: j['source'] as String? ?? 'manual',
        confidence: (j['confidence'] as num?)?.toDouble(),
        originalRect:
            j['originalRect'] == null ? null : _rect(j['originalRect']),
        repaired: j['repaired'] as bool? ?? false,
      );
}

String newId() =>
    DateTime.now().microsecondsSinceEpoch.toRadixString(36) +
    math.Random().nextInt(1 << 20).toRadixString(36);

/// 工程元数据（不含图片字节，图片单独存文件）。
class ProjectMeta {
  ProjectMeta({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    required this.width,
    required this.height,
  });
  String id;
  String name;
  DateTime createdAt;
  DateTime updatedAt;
  int width;
  int height;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'width': width,
        'height': height,
        'version': 1,
      };

  factory ProjectMeta.fromJson(Map<String, dynamic> j) => ProjectMeta(
        id: j['id'] as String,
        name: j['name'] as String? ?? '未命名工程',
        createdAt: DateTime.parse(j['createdAt'] as String),
        updatedAt: DateTime.parse(j['updatedAt'] as String),
        width: j['width'] as int,
        height: j['height'] as int,
      );

  String encode() => jsonEncode(toJson());
}
