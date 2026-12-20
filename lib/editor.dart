import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:image/image.dart' as img;

import 'bill_fields.dart';
import 'image_ops.dart';
import 'models.dart';
import 'ocr_service.dart';
import 'project_store.dart';

enum ToolMode { select, brush, crop, compare }

class _Snapshot {
  _Snapshot(this.layersJson, this.background, this.width, this.height);
  final String layersJson;
  final img.Image background;
  final int width;
  final int height;
}

class EditorPage extends StatefulWidget {
  const EditorPage({super.key, required this.meta, this.autoOcr = false});
  final ProjectMeta meta;

  /// 上传新图片后自动识别，不需手动点按钮；识别失败才提示手动处理。
  final bool autoOcr;
  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  final _store = ProjectStore();
  final _ocr = OcrService();
  late ProjectMeta _meta;
  img.Image? _bg;
  ui.Image? _bgUi;
  ui.Image? _originalUi;
  List<TextLayer> _layers = [];
  String? _selectedId;
  bool _loading = true;
  bool _busy = false;
  String _status = '';
  ToolMode _mode = ToolMode.select;
  RepairMode _repairMode = RepairMode.diffusion;
  double _repairExpand = 3;
  double _brushRadius = 40;
  double _compare = 0.5;
  // 视口变换
  double _zoom = 1;
  Offset _pan = Offset.zero;
  double _zoomStart = 1;
  Offset _panStart = Offset.zero;
  Offset _focalStart = Offset.zero;
  bool _draggingLayer = false;
  Offset _layerDragStart = Offset.zero;
  Rect _layerRectStart = Rect.zero;
  // 裁剪（比例 0..1）
  double _cropL = 0, _cropT = 0, _cropR = 1, _cropB = 1;
  // 账单字段（识别为支付账单时非空）：只查看/定位/脱敏，不改证明信息。
  List<BillField> _billFields = [];
  String? _billSelectedKey;
  MaskMode _maskMode = MaskMode.mosaic;
  final Set<String> _maskedKeys = {};

  final List<_Snapshot> _undo = [];
  final List<_Snapshot> _redo = [];
  Timer? _saveTimer;

  TextLayer? get _selected {
    for (final l in _layers) {
      if (l.id == _selectedId) return l;
    }
    return null;
  }

  int get _w => _bg?.width ?? _meta.width;
  int get _h => _bg?.height ?? _meta.height;

  @override
  void initState() {
    super.initState();
    _meta = widget.meta;
    _load();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }

  Future<ui.Image> _toUi(img.Image image) async {
    final bytes = encodePng(image);
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return frame.image;
  }

  Future<void> _load() async {
    try {
      final bgFile = await _store.backgroundFile(_meta.id);
      final origFile = await _store.originalFile(_meta.id);
      final bgBytes = await bgFile.readAsBytes();
      _bg = decodeOrThrow(bgBytes);
      _bgUi = await _toUi(_bg!);
      if (await origFile.exists()) {
        try {
          _originalUi = await _toUi(decodeOrThrow(await origFile.readAsBytes()));
        } catch (_) {}
      }
      _layers = await _store.loadLayers(_meta.id);
    } catch (e) {
      _status = '打开工程失败：$e';
    }
    if (mounted) setState(() => _loading = false);
    if (widget.autoOcr && _bg != null) {
      // 上传后自动识别；失败在 _runOcr 内提示手动处理。
      WidgetsBinding.instance.addPostFrameCallback((_) => _runOcr());
    }
  }

  Future<void> _refreshBgUi() async {
    if (_bg != null) _bgUi = await _toUi(_bg!);
    if (mounted) setState(() {});
  }

  void _pushHistory() {
    if (_bg == null) return;
    _undo.add(_Snapshot(
      jsonEncode(_layers.map((e) => e.toJson()).toList()),
      img.Image.from(_bg!),
      _w,
      _h,
    ));
    final cap = (_w * _h > 12000000) ? 10 : 30;
    while (_undo.length > cap) {
      _undo.removeAt(0);
    }
    _redo.clear();
  }

  Future<void> _restore(_Snapshot s) async {
    _layers = (jsonDecode(s.layersJson) as List)
        .map((e) => TextLayer.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    _bg = img.Image.from(s.background);
    _selectedId = null;
    await _refreshBgUi();
    _scheduleSave();
  }

  Future<void> _undoAction() async {
    if (_undo.isEmpty || _bg == null) return;
    _redo.add(_Snapshot(jsonEncode(_layers.map((e) => e.toJson()).toList()),
        img.Image.from(_bg!), _w, _h));
    await _restore(_undo.removeLast());
    setState(() {});
  }

  Future<void> _redoAction() async {
    if (_redo.isEmpty || _bg == null) return;
    _undo.add(_Snapshot(jsonEncode(_layers.map((e) => e.toJson()).toList()),
        img.Image.from(_bg!), _w, _h));
    await _restore(_redo.removeLast());
    setState(() {});
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), _saveNow);
  }

  Future<void> _saveNow() async {
    if (_bg == null) return;
    _meta
      ..width = _w
      ..height = _h
      ..updatedAt = DateTime.now();
    await _store.saveMeta(_meta);
    await _store.saveLayers(_meta.id, _layers);
    await _store.saveBackground(_meta.id, encodePng(_bg!));
    final thumb = img.copyResize(_bg!,
        width: _bg!.width >= _bg!.height ? 320 : null,
        height: _bg!.height > _bg!.width ? 320 : null);
    await _store.saveThumb(_meta.id, encodePng(thumb));
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 3)));
    setState(() => _status = msg);
  }

  // ---------- OCR ----------
  Future<void> _runOcr() async {
    if (_bg == null || _busy) return;
    setState(() => _busy = true);
    try {
      await _saveNow();
      final bgFile = await _store.backgroundFile(_meta.id);
      final result = await _ocr.recognize(bgFile.path,
          imageWidth: _w, imageHeight: _h);
      if (result.blocks.isEmpty) {
        _toast('未识别到文字，可手动添加文字编辑。');
        return;
      }
      _pushHistory();
      // 移除旧的未修复 OCR 图层，避免重复。
      _layers.removeWhere((l) => l.source == 'ocr' && !l.repaired);
      for (final b in result.blocks) {
        final rect = b.rect;
        // 默认沿用原字样式：字号/颜色/字体/粗细/斜体自动估算填入。
        final style = estimateTextStyle(_bg!, rect, b.text);
        _layers.add(TextLayer(
          id: newId(),
          text: b.text,
          rect: rect,
          fontSize: style.fontSize,
          colorValue: style.colorValue,
          bold: style.bold,
          italic: style.italic,
          fontFamily: style.fontFamily,
          source: 'ocr',
          confidence: b.confidence,
          originalRect: rect,
        ));
      }
      _billFields = extractBillFields(result.blocks);
      _billSelectedKey = null;
      _maskedKeys.clear();
      if (_billFields.isNotEmpty) {
        _toast('已识别为支付账单，提取 ${_billFields.length} 个字段。点字段可定位，可打码脱敏；证明信息不可修改。');
      } else {
        _toast('${result.engine}：识别到 ${result.blocks.length} 处文字，点选即可修改。');
      }
      _scheduleSave();
    } on OcrUnavailable catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast('识别失败：$e，可手动添加文字编辑。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------- 文字编辑 ----------
  Future<void> _ensureRepaired(TextLayer layer) async {
    if (_bg == null || layer.repaired) return;
    final rect = layer.originalRect ?? layer.rect;
    _bg = repairRegion(_bg!, rect, _repairMode, _repairExpand.round());
    layer.repaired = true;
    await _refreshBgUi();
  }

  bool _isProofLayer(TextLayer layer) {
    if (_billFields.isEmpty) return false;
    final r = layer.originalRect ?? layer.rect;
    return _billFields.any((f) => f.valueRect.overlaps(r));
  }

  Future<void> _editText(TextLayer layer) async {
    if (_isProofLayer(layer)) {
      _toast('这是账单证明信息，不能修改；可打码、模糊或遮挡脱敏。');
      return;
    }
    final controller = TextEditingController(text: layer.text);
    final fontLabel = switch (layer.fontFamily) {
      'serif' => '宋体',
      'mono' => '等宽',
      _ => '黑体',
    };
    final hex =
        '#${(layer.colorValue & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
        title: const Text('修改文字'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: controller,
            autofocus: true,
            maxLines: 4,
            onChanged: (_) => setLocal(() {}),
            decoration: const InputDecoration(border: OutlineInputBorder()),
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            color: layer.color.computeLuminance() > 0.6
                ? const Color(0xFF333333)
                : const Color(0xFFF5F5F5),
            child: Text(
              controller.text.isEmpty ? '预览' : controller.text,
              style: _styleFor(layer, (28 / layer.fontSize).clamp(0.05, 2)),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '默认沿用原字：字号 ${layer.fontSize.round()} · 颜色 $hex · $fontLabel${layer.bold ? ' · 粗体' : ''}${layer.italic ? ' · 斜体' : ''}',
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('确定')),
        ],
        ),
      ),
    );
    if (result == null) return;
    _pushHistory();
    await _ensureRepaired(layer);
    layer.text = result;
    // 按新文本长度微调框宽，避免溢出裁切。
    final estWidth = layer.fontSize * 0.62 * math.max(1, result.length);
    if (estWidth > layer.rect.width) {
      layer.rect = Rect.fromLTWH(layer.rect.left, layer.rect.top,
          math.min(estWidth, _w - layer.rect.left), layer.rect.height);
    }
    setState(() {});
    _scheduleSave();
  }

  Future<void> _addText() async {
    final controller = TextEditingController(text: '新文字');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加文字'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('添加')),
        ],
      ),
    );
    if (result == null || result.trim().isEmpty) return;
    _pushHistory();
    final fs = (_w / 14).clamp(24, 160).toDouble();
    final layer = TextLayer(
      id: newId(),
      text: result,
      rect: Rect.fromCenter(
          center: Offset(_w / 2, _h / 2),
          width: math.min(_w * 0.8, fs * 0.62 * result.length + fs),
          height: fs * 1.35),
      fontSize: fs,
      repaired: true,
    );
    _layers.add(layer);
    _selectedId = layer.id;
    setState(() {});
    _scheduleSave();
  }

  Future<void> _deleteLayer(TextLayer layer, {required bool repair}) async {
    if (_isProofLayer(layer)) {
      _toast('账单证明信息不能删除改值，请用字段打码脱敏。');
      return;
    }
    _pushHistory();
    if (repair) await _ensureRepaired(layer);
    _layers.removeWhere((l) => l.id == layer.id);
    if (_selectedId == layer.id) _selectedId = null;
    setState(() {});
    _scheduleSave();
  }

  Future<void> _repairSelected() async {
    final layer = _selected;
    if (layer == null) {
      _toast('先点选一处文字再修复背景。');
      return;
    }
    _pushHistory();
    layer.repaired = false;
    await _ensureRepaired(layer);
    _toast('已用${_repairMode.label}修复该文字区域背景。');
    _scheduleSave();
  }

  // ---------- 账单字段脱敏 ----------
  Future<void> _maskField(BillField field) async {
    if (_bg == null) return;
    _pushHistory();
    _bg = maskRegion(_bg!, field.valueRect, _maskMode);
    _maskedKeys.add(field.key);
    _billSelectedKey = field.key;
    _ensureDesensitizedMark();
    await _refreshBgUi();
    _scheduleSave();
    _toast('已对「${field.label}」${_maskMode.label}，原图保留，导出为脱敏处理版本。');
  }

  Future<void> _maskSensitive() async {
    if (_bg == null) return;
    _pushHistory();
    for (final f in _billFields.where((f) => f.sensitive)) {
      _bg = maskRegion(_bg!, f.valueRect, _maskMode);
      _maskedKeys.add(f.key);
    }
    _ensureDesensitizedMark();
    await _refreshBgUi();
    _scheduleSave();
    _toast('已隐藏交易单号、商户单号等隐私字段，导出为脱敏处理版本。');
  }

  /// 脱敏版明确标记：顶部加「脱敏处理版本」文字层，导出保留。
  void _ensureDesensitizedMark() {
    if (_layers.any((l) => l.source == 'mark')) return;
    final fs = (_w / 22).clamp(24, 90).toDouble();
    _layers.add(TextLayer(
      id: newId(),
      text: '脱敏处理版本',
      rect: Rect.fromLTWH(_w * 0.04, _h * 0.015, fs * 6.2, fs * 1.4),
      fontSize: fs,
      colorValue: 0xFFD32F2F,
      bold: true,
      source: 'mark',
      repaired: true,
    ));
  }

  Future<void> _addWatermark() async {
    _pushHistory();
    final fs = (_w / 18).clamp(28, 120).toDouble();
    final layer = TextLayer(
      id: newId(),
      text: '说明水印',
      rect: Rect.fromCenter(
          center: Offset(_w / 2, _h * 0.92),
          width: fs * 4.4,
          height: fs * 1.4),
      fontSize: fs,
      colorValue: 0xFF757575,
      bold: true,
      align: TextAlign.center,
      repaired: true,
    );
    _layers.add(layer);
    _selectedId = layer.id;
    setState(() {});
    _scheduleSave();
    _toast('已添加说明水印，双击可改文字，拖动可移动。');
  }

  // ---------- 画布变换 ----------
  ({double scale, Offset origin}) _fit(Size size) {
    final s = math.min(size.width / _w, size.height / _h) * _zoom;
    final origin = Offset(
          (size.width - _w * s) / 2,
          (size.height - _h * s) / 2,
        ) +
        _pan;
    return (scale: s, origin: origin);
  }

  Offset _toImage(Offset local, Size size) {
    final f = _fit(size);
    return (local - f.origin) / f.scale;
  }

  TextLayer? _hitTest(Offset imagePoint) {
    for (final layer in _layers.reversed) {
      if (!layer.visible) continue;
      final inflated = layer.rect.inflate(math.max(12, layer.fontSize * 0.25));
      if (inflated.contains(imagePoint)) return layer;
    }
    return null;
  }

  // ---------- 裁剪/旋转 ----------
  Future<void> _applyCrop() async {
    if (_bg == null) return;
    final rect = Rect.fromLTRB(_cropL * _w, _cropT * _h, _cropR * _w, _cropB * _h);
    if (rect.width < 20 || rect.height < 20) {
      _toast('裁剪区域太小。');
      return;
    }
    _pushHistory();
    _bg = cropImage(_bg!, rect);
    for (final l in _layers) {
      l.rect = l.rect.shift(-rect.topLeft);
      if (l.originalRect != null) {
        l.originalRect = l.originalRect!.shift(-rect.topLeft);
      }
    }
    _layers.removeWhere((l) => l.rect.right < 0 || l.rect.bottom < 0 ||
        l.rect.left > _w || l.rect.top > _h);
    _cropL = 0;
    _cropT = 0;
    _cropR = 1;
    _cropB = 1;
    _zoom = 1;
    _pan = Offset.zero;
    await _refreshBgUi();
    _scheduleSave();
    _toast('裁剪完成，尺寸 ${_w}×${_h}。');
  }

  Future<void> _rotate(bool clockwise) async {
    if (_bg == null) return;
    _pushHistory();
    final oldW = _w, oldH = _h;
    _bg = rotate90(_bg!, clockwise: clockwise);
    Rect mapRect(Rect r) => clockwise
        ? Rect.fromLTWH(oldH - r.bottom, r.left, r.height, r.width)
        : Rect.fromLTWH(r.top, oldW - r.right, r.height, r.width);
    for (final l in _layers) {
      l.rect = mapRect(l.rect);
      if (l.originalRect != null) l.originalRect = mapRect(l.originalRect!);
      l.rotation += clockwise ? math.pi / 2 : -math.pi / 2;
    }
    _zoom = 1;
    _pan = Offset.zero;
    await _refreshBgUi();
    _scheduleSave();
  }

  Future<void> _flip() async {
    if (_bg == null) return;
    _pushHistory();
    _bg = flipHorizontal(_bg!);
    for (final l in _layers) {
      l.rect = Rect.fromLTWH(_w - l.rect.right, l.rect.top, l.rect.width, l.rect.height);
      if (l.originalRect != null) {
        final r = l.originalRect!;
        l.originalRect =
            Rect.fromLTWH(_w - r.right, r.top, r.width, r.height);
      }
    }
    await _refreshBgUi();
    _scheduleSave();
  }

  // ---------- 导出 ----------
  TextStyle _styleFor(TextLayer l, double scale) {
    return TextStyle(
      fontSize: l.fontSize * scale,
      color: l.color,
      fontWeight: l.bold ? FontWeight.bold : FontWeight.normal,
      fontStyle: l.italic ? FontStyle.italic : FontStyle.normal,
      fontFamily: switch (l.fontFamily) {
        'serif' => 'serif',
        'mono' => 'monospace',
        _ => null,
      },
      height: 1.15,
    );
  }

  Future<Uint8List> _renderExport({required bool jpg, int quality = 92}) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final bgUi = await _toUi(_bg!);
    canvas.drawImage(bgUi, Offset.zero, Paint());
    for (final layer in _layers) {
      if (!layer.visible || layer.text.isEmpty) continue;
      // 未修复的 OCR 图层与原图文字重合，导出时跳过避免重影；
      // 但用户改过文字的图层已修复，会正常绘制。
      if (layer.source == 'ocr' && !layer.repaired) continue;
      final painter = TextPainter(
        text: TextSpan(text: layer.text, style: _styleFor(layer, 1)),
        textAlign: layer.align,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: layer.rect.width);
      canvas.save();
      canvas.translate(layer.rect.center.dx, layer.rect.center.dy);
      canvas.rotate(layer.rotation);
      painter.paint(canvas,
          Offset(-layer.rect.width / 2, -painter.height / 2));
      canvas.restore();
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(_w, _h);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    final png = byteData!.buffer.asUint8List();
    if (!jpg) return png;
    final decoded = img.decodePng(png)!;
    return Uint8List.fromList(img.encodeJpg(decoded, quality: quality));
  }

  Future<void> _export() async {
    if (_bg == null || _busy) return;
    var jpg = false;
    var quality = 92;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('高清导出'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('原图尺寸导出：${_w}×${_h}'),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('PNG 无损')),
                ButtonSegment(value: true, label: Text('JPG')),
              ],
              selected: {jpg},
              onSelectionChanged: (s) => setLocal(() => jpg = s.first),
            ),
            if (jpg) ...[
              const SizedBox(height: 8),
              Row(children: [
                const Text('质量'),
                Expanded(
                  child: Slider(
                    value: quality.toDouble(),
                    min: 50,
                    max: 100,
                    divisions: 50,
                    label: '$quality',
                    onChanged: (v) => setLocal(() => quality = v.round()),
                  ),
                ),
                Text('$quality'),
              ]),
            ],
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('导出到相册')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await _saveNow();
      final bytes = await _renderExport(jpg: jpg, quality: quality);
      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (!hasAccess) await Gal.requestAccess(toAlbum: true);
      await Gal.putImageBytes(bytes,
          name: '图片文字编辑_${DateTime.now().millisecondsSinceEpoch}');
      _toast('已导出 ${jpg ? 'JPG' : 'PNG'}（${_w}×${_h}）到相册，原图未改动。');
    } catch (e) {
      _toast('导出失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------- 界面 ----------
  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    return Scaffold(
      appBar: AppBar(
        title: Text(_meta.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: '撤销',
            onPressed: _undo.isEmpty ? null : _undoAction,
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: '恢复',
            onPressed: _redo.isEmpty ? null : _redoAction,
            icon: const Icon(Icons.redo),
          ),
          IconButton(
            tooltip: '原图对比',
            onPressed: () => setState(() =>
                _mode = _mode == ToolMode.compare ? ToolMode.select : ToolMode.compare),
            icon: const Icon(Icons.compare),
          ),
          IconButton(
            tooltip: '保存工程',
            onPressed: () async {
              await _saveNow();
              _toast('工程已保存，关闭 App 后可继续编辑。');
            },
            icon: const Icon(Icons.save),
          ),
          FilledButton.icon(
            onPressed: _busy ? null : _export,
            icon: const Icon(Icons.download),
            label: const Text('导出'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              if (_busy) const LinearProgressIndicator(),
              Expanded(child: _buildCanvas()),
              if (_status.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Text(_status,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall),
                ),
              if (_billFields.isNotEmpty) _buildBillPanel(),
              _buildModePanel(),
              if (selected != null && _mode == ToolMode.select)
                _buildPropertyPanel(selected),
              _buildToolbar(),
            ]),
    );
  }

  Widget _buildCanvas() {
    if (_bgUi == null) return const Center(child: Text('图片加载失败'));
    return LayoutBuilder(builder: (context, constraints) {
      final size = Size(constraints.maxWidth, constraints.maxHeight);
      return GestureDetector(
        onTapDown: (d) {
          if (_mode != ToolMode.select) return;
          final hit = _hitTest(_toImage(d.localPosition, size));
          setState(() => _selectedId = hit?.id);
        },
        onDoubleTapDown: (d) {
          if (_mode != ToolMode.select) return;
          final hit = _hitTest(_toImage(d.localPosition, size));
          if (hit != null) {
            setState(() => _selectedId = hit.id);
            _editText(hit);
          }
        },
        onScaleStart: (d) {
          _zoomStart = _zoom;
          _panStart = _pan;
          _focalStart = d.localFocalPoint;
          _draggingLayer = false;
          if (_mode == ToolMode.select && d.pointerCount == 1) {
            final hit = _hitTest(_toImage(d.localFocalPoint, size));
            if (hit != null && !hit.locked) {
              _draggingLayer = true;
              _selectedId = hit.id;
              _layerDragStart = _toImage(d.localFocalPoint, size);
              _layerRectStart = hit.rect;
              _pushHistory();
            }
          }
          if (_mode == ToolMode.brush) _pushHistory();
        },
        onScaleUpdate: (d) async {
          if (_mode == ToolMode.brush && _bg != null) {
            final p = _toImage(d.localFocalPoint, size);
            _bg = manualBrush(_bg!, p, _brushRadius);
            await _refreshBgUi();
            return;
          }
          if (_draggingLayer && _selected != null && d.pointerCount == 1) {
            final p = _toImage(d.localFocalPoint, size);
            final delta = p - _layerDragStart;
            setState(() {
              _selected!.rect = _layerRectStart.shift(delta);
            });
            return;
          }
          setState(() {
            _zoom = (_zoomStart * d.scale).clamp(0.3, 8);
            _pan = _panStart + (d.localFocalPoint - _focalStart);
          });
        },
        onScaleEnd: (_) {
          if (_draggingLayer || _mode == ToolMode.brush) _scheduleSave();
          _draggingLayer = false;
          setState(() {});
        },
        child: CustomPaint(
          size: size,
          painter: _CanvasPainter(
            bg: _bgUi!,
            original: _originalUi,
            layers: _layers,
            selectedId: _selectedId,
            fit: _fit(size),
            imageSize: Size(_w.toDouble(), _h.toDouble()),
            mode: _mode,
            compare: _compare,
            crop: Rect.fromLTRB(_cropL, _cropT, _cropR, _cropB),
            styleFor: _styleFor,
            highlightRect: () {
              for (final f in _billFields) {
                if (f.key == _billSelectedKey) return f.valueRect;
              }
              return null;
            }(),
          ),
        ),
      );
    });
  }

  Widget _buildModePanel() {
    switch (_mode) {
      case ToolMode.brush:
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            const Text('手动修补画笔'),
            Expanded(
              child: Slider(
                value: _brushRadius,
                min: 8,
                max: 160,
                label: '半径 ${_brushRadius.round()}',
                onChanged: (v) => setState(() => _brushRadius = v),
              ),
            ),
            Text('${_brushRadius.round()}'),
          ]),
        );
      case ToolMode.crop:
        Widget slider(String label, double v, ValueChanged<double> on) => Row(
              children: [
                SizedBox(width: 36, child: Text(label)),
                Expanded(
                    child: Slider(value: v, min: 0, max: 1, onChanged: on)),
              ],
            );
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: 8, children: [
              for (final (label, ratio) in [
                ('自由', null),
                ('1:1', 1.0),
                ('4:3', 4 / 3),
                ('3:4', 3 / 4),
                ('16:9', 16 / 9),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: false,
                  onSelected: (_) {
                    if (ratio == null) {
                      setState(() {
                        _cropL = 0; _cropT = 0; _cropR = 1; _cropB = 1;
                      });
                      return;
                    }
                    final imgRatio = _w / _h;
                    setState(() {
                      if (imgRatio > ratio) {
                        final frac = ratio / imgRatio;
                        _cropL = (1 - frac) / 2;
                        _cropR = 1 - _cropL;
                        _cropT = 0;
                        _cropB = 1;
                      } else {
                        final frac = imgRatio / ratio;
                        _cropT = (1 - frac) / 2;
                        _cropB = 1 - _cropT;
                        _cropL = 0;
                        _cropR = 1;
                      }
                    });
                  },
                ),
              FilledButton(onPressed: _applyCrop, child: const Text('应用裁剪')),
            ]),
            slider('左', _cropL, (v) => setState(() => _cropL = v.clamp(0, _cropR - 0.05))),
            slider('上', _cropT, (v) => setState(() => _cropT = v.clamp(0, _cropB - 0.05))),
            slider('右', _cropR, (v) => setState(() => _cropR = v.clamp(_cropL + 0.05, 1))),
            slider('下', _cropB, (v) => setState(() => _cropB = v.clamp(_cropT + 0.05, 1))),
          ]),
        );
      case ToolMode.compare:
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            const Text('原图'),
            Expanded(
              child: Slider(
                value: _compare,
                onChanged: (v) => setState(() => _compare = v),
              ),
            ),
            const Text('编辑图'),
          ]),
        );
      case ToolMode.select:
        return const SizedBox.shrink();
    }
  }

  Widget _buildPropertyPanel(TextLayer layer) {
    final palette = <int>{
      layer.colorValue,
      0xFF111111, 0xFFFFFFFF, 0xFFE53935, 0xFFFB8C00, 0xFFFDD835,
      0xFF43A047, 0xFF1E88E5, 0xFF8E24AA, 0xFF6D4C41, 0xFF757575,
      0xFFFF7D00, 0xFF00897B,
    }.toList();
    return Container(
      constraints: const BoxConstraints(maxHeight: 250),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(
                layer.source == 'ocr'
                    ? '识别文字${layer.confidence != null ? '（置信度 ${(layer.confidence! * 100).round()}%）' : ''}：${layer.text}'
                    : '文字：${layer.text}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
                tooltip: '修改文字',
                onPressed: () => _editText(layer),
                icon: const Icon(Icons.edit)),
            IconButton(
                tooltip: '修复背景',
                onPressed: _repairSelected,
                icon: const Icon(Icons.auto_fix_high)),
            IconButton(
                tooltip: '复制图层',
                onPressed: () {
                  _pushHistory();
                  final c = layer.copy()
                    ..id = newId()
                    ..rect = layer.rect.shift(const Offset(24, 24))
                    ..repaired = true;
                  _layers.add(c);
                  _selectedId = c.id;
                  setState(() {});
                  _scheduleSave();
                },
                icon: const Icon(Icons.copy)),
            IconButton(
                tooltip: layer.visible ? '隐藏' : '显示',
                onPressed: () {
                  setState(() => layer.visible = !layer.visible);
                  _scheduleSave();
                },
                icon: Icon(layer.visible ? Icons.visibility : Icons.visibility_off)),
            IconButton(
                tooltip: layer.locked ? '解锁' : '锁定',
                onPressed: () {
                  setState(() => layer.locked = !layer.locked);
                  _scheduleSave();
                },
                icon: Icon(layer.locked ? Icons.lock : Icons.lock_open)),
            IconButton(
                tooltip: '删除并修复背景',
                onPressed: () => _deleteLayer(layer, repair: true),
                icon: const Icon(Icons.delete)),
          ]),
          Row(children: [
            const Text('字号'),
            Expanded(
              child: Slider(
                value: layer.fontSize.clamp(8, math.max(300, layer.fontSize * 1.5)),
                min: 8,
                max: math.max(300, layer.fontSize * 1.5),
                onChangeStart: (_) => _pushHistory(),
                onChanged: (v) => setState(() {
                  layer.fontSize = v;
                  layer.rect = Rect.fromLTWH(layer.rect.left, layer.rect.top,
                      layer.rect.width, v * 1.35);
                }),
                onChangeEnd: (_) => _scheduleSave(),
              ),
            ),
            Text('${layer.fontSize.round()}'),
          ]),
          Row(children: [
            const Text('旋转'),
            Expanded(
              child: Slider(
                value: (layer.rotation * 180 / math.pi).clamp(-180, 180),
                min: -180,
                max: 180,
                onChangeStart: (_) => _pushHistory(),
                onChanged: (v) =>
                    setState(() => layer.rotation = v * math.pi / 180),
                onChangeEnd: (_) => _scheduleSave(),
              ),
            ),
            Text('${(layer.rotation * 180 / math.pi).round()}°'),
          ]),
          Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            FilterChip(
              label: const Text('粗体'),
              selected: layer.bold,
              onSelected: (v) {
                _pushHistory();
                setState(() => layer.bold = v);
                _scheduleSave();
              },
            ),
            FilterChip(
              label: const Text('斜体'),
              selected: layer.italic,
              onSelected: (v) {
                _pushHistory();
                setState(() => layer.italic = v);
                _scheduleSave();
              },
            ),
            for (final (label, align) in [
              ('左对齐', TextAlign.left),
              ('居中', TextAlign.center),
              ('右对齐', TextAlign.right),
            ])
              ChoiceChip(
                label: Text(label),
                selected: layer.align == align,
                onSelected: (_) {
                  _pushHistory();
                  setState(() => layer.align = align);
                  _scheduleSave();
                },
              ),
            for (final (label, font) in [
              ('黑体', 'sans'),
              ('宋体', 'serif'),
              ('等宽', 'mono'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: layer.fontFamily == font,
                onSelected: (_) {
                  _pushHistory();
                  setState(() => layer.fontFamily = font);
                  _scheduleSave();
                },
              ),
          ]),
          const SizedBox(height: 6),
          Wrap(spacing: 8, children: [
            for (final c in palette)
              GestureDetector(
                onTap: () {
                  _pushHistory();
                  setState(() => layer.colorValue = c);
                  _scheduleSave();
                },
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: layer.colorValue == c
                          ? Colors.blue
                          : Colors.grey.shade400,
                      width: layer.colorValue == c ? 3 : 1,
                    ),
                  ),
                ),
              ),
          ]),
          Row(children: [
            const Text('修复方式'),
            const SizedBox(width: 8),
            for (final m in RepairMode.values)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(m.label),
                  selected: _repairMode == m,
                  onSelected: (_) => setState(() => _repairMode = m),
                ),
              ),
          ]),
          Row(children: [
            const Text('修复膨胀'),
            Expanded(
              child: Slider(
                value: _repairExpand,
                min: 0,
                max: 12,
                divisions: 12,
                label: '${_repairExpand.round()}px',
                onChanged: (v) => setState(() => _repairExpand = v),
              ),
            ),
            Text('${_repairExpand.round()}px'),
          ]),
        ]),
      ),
    );
  }

  void _showLayers() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const ListTile(title: Text('图层（上层遮挡下层）')),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (var i = _layers.length - 1; i >= 0; i--)
                    ListTile(
                      leading: Icon(_layers[i].source == 'ocr'
                          ? Icons.text_fields
                          : Icons.title),
                      title: Text(_layers[i].text,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                          '${_layers[i].source == 'ocr' ? '识别文字' : '手动文字'}${_layers[i].locked ? ' · 已锁定' : ''}'),
                      selected: _layers[i].id == _selectedId,
                      onTap: () {
                        setState(() => _selectedId = _layers[i].id);
                        Navigator.pop(ctx);
                      },
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          tooltip: '上移一层',
                          icon: const Icon(Icons.arrow_upward),
                          onPressed: i >= _layers.length - 1
                              ? null
                              : () {
                                  _pushHistory();
                                  final t = _layers[i];
                                  _layers[i] = _layers[i + 1];
                                  _layers[i + 1] = t;
                                  setLocal(() {});
                                  setState(() {});
                                  _scheduleSave();
                                },
                        ),
                        IconButton(
                          tooltip: '下移一层',
                          icon: const Icon(Icons.arrow_downward),
                          onPressed: i <= 0
                              ? null
                              : () {
                                  _pushHistory();
                                  final t = _layers[i];
                                  _layers[i] = _layers[i - 1];
                                  _layers[i - 1] = t;
                                  setLocal(() {});
                                  setState(() {});
                                  _scheduleSave();
                                },
                        ),
                        IconButton(
                          tooltip: _layers[i].visible ? '隐藏' : '显示',
                          icon: Icon(_layers[i].visible
                              ? Icons.visibility
                              : Icons.visibility_off),
                          onPressed: () {
                            setState(
                                () => _layers[i].visible = !_layers[i].visible);
                            setLocal(() {});
                            _scheduleSave();
                          },
                        ),
                      ]),
                    ),
                  const ListTile(
                    leading: Icon(Icons.image),
                    title: Text('背景图片（原图只读，不被覆盖）'),
                  ),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _buildBillPanel() {
    return Container(
      constraints: const BoxConstraints(maxHeight: 196),
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Row(children: [
            const Icon(Icons.receipt_long, size: 18),
            const SizedBox(width: 6),
            const Expanded(
              child: Text('账单字段（点选定位，证明信息不可修改，可脱敏）',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            ),
            for (final m in MaskMode.values)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: ChoiceChip(
                  label: Text(m.label, style: const TextStyle(fontSize: 12)),
                  selected: _maskMode == m,
                  onSelected: (_) => setState(() => _maskMode = m),
                ),
              ),
          ]),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final f in _billFields)
                ListTile(
                  dense: true,
                  selected: f.key == _billSelectedKey,
                  title: Text(f.label, style: const TextStyle(fontSize: 13)),
                  subtitle: Text(
                    _maskedKeys.contains(f.key) ? '已脱敏' : f.value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: FilledButton.tonal(
                    onPressed: _busy ? null : () => _maskField(f),
                    child: Text(_maskMode.label),
                  ),
                  onTap: () => setState(() => _billSelectedKey = f.key),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Row(children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _busy ? null : _maskSensitive,
                icon: const Icon(Icons.visibility_off),
                label: const Text('一键隐藏隐私字段'),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: _addWatermark,
              icon: const Icon(Icons.water_drop_outlined),
              label: const Text('加说明水印'),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _buildToolbar() {
    Widget btn(IconData icon, String label, VoidCallback? onTap,
            {bool active = false}) =>
        Expanded(
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon,
                    color: active
                        ? Theme.of(context).colorScheme.primary
                        : null),
                Text(label,
                    style: TextStyle(
                        fontSize: 12,
                        color: active
                            ? Theme.of(context).colorScheme.primary
                            : null)),
              ]),
            ),
          ),
        );
    return SafeArea(
      top: false,
      child: Row(children: [
        btn(Icons.document_scanner, '识别文字', _busy ? null : _runOcr),
        btn(Icons.text_fields, '添加文字', _addText),
        btn(Icons.layers, '图层', _showLayers),
        btn(Icons.brush, '手动修复', () {
          setState(() =>
              _mode = _mode == ToolMode.brush ? ToolMode.select : ToolMode.brush);
          if (_mode == ToolMode.brush) _toast('在图片上涂抹即可仿制修复背景。');
        }, active: _mode == ToolMode.brush),
        btn(Icons.crop, '裁剪', () {
          setState(() =>
              _mode = _mode == ToolMode.crop ? ToolMode.select : ToolMode.crop);
        }, active: _mode == ToolMode.crop),
        btn(Icons.rotate_90_degrees_cw, '旋转', () => _rotate(true)),
        btn(Icons.flip, '翻转', _flip),
        btn(Icons.fit_screen, '复位', () {
          setState(() {
            _zoom = 1;
            _pan = Offset.zero;
          });
        }),
      ]),
    );
  }
}

class _CanvasPainter extends CustomPainter {
  _CanvasPainter({
    required this.bg,
    required this.original,
    required this.layers,
    required this.selectedId,
    required this.fit,
    required this.imageSize,
    required this.mode,
    required this.compare,
    required this.crop,
    required this.styleFor,
    this.highlightRect,
  });
  final ui.Image bg;
  final ui.Image? original;
  final List<TextLayer> layers;
  final String? selectedId;
  final ({double scale, Offset origin}) fit;
  final Size imageSize;
  final ToolMode mode;
  final double compare;
  final Rect crop;
  final TextStyle Function(TextLayer, double) styleFor;
  final Rect? highlightRect;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF202124));
    canvas.save();
    canvas.translate(fit.origin.dx, fit.origin.dy);
    canvas.scale(fit.scale);
    canvas.drawImage(bg, Offset.zero, Paint()..filterQuality = FilterQuality.medium);
    // 文字图层
    for (final layer in layers) {
      if (!layer.visible) continue;
      final isOcrUnrepaired = layer.source == 'ocr' && !layer.repaired;
      if (!isOcrUnrepaired && layer.text.isNotEmpty) {
        final painter = TextPainter(
          text: TextSpan(text: layer.text, style: styleFor(layer, 1)),
          textAlign: layer.align,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: layer.rect.width);
        canvas.save();
        canvas.translate(layer.rect.center.dx, layer.rect.center.dy);
        canvas.rotate(layer.rotation);
        painter.paint(
            canvas, Offset(-layer.rect.width / 2, -painter.height / 2));
        canvas.restore();
      }
      // 识别框/选中框
      final selected = layer.id == selectedId;
      if (isOcrUnrepaired || selected) {
        final paint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = (selected ? 3 : 1.5) / fit.scale
          ..color = selected
              ? Colors.blue
              : Colors.orange.withValues(alpha: 0.85);
        canvas.save();
        canvas.translate(layer.rect.center.dx, layer.rect.center.dy);
        canvas.rotate(layer.rotation);
        canvas.drawRect(
            Rect.fromCenter(
                center: Offset.zero,
                width: layer.rect.width,
                height: layer.rect.height),
            paint);
        canvas.restore();
      }
    }
    // 账单字段定位高亮
    if (highlightRect != null) {
      final r = highlightRect!.inflate(8 / fit.scale);
      canvas.drawRect(
          r, Paint()..color = Colors.red.withValues(alpha: 0.14));
      canvas.drawRect(
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4 / fit.scale
            ..color = Colors.red);
    }
    // 原图对比：左侧显示原图
    if (mode == ToolMode.compare && original != null) {
      canvas.save();
      canvas.clipRect(
          Rect.fromLTWH(0, 0, imageSize.width * compare, imageSize.height));
      canvas.drawImageRect(
        original!,
        Rect.fromLTWH(0, 0, original!.width.toDouble(), original!.height.toDouble()),
        Rect.fromLTWH(0, 0, imageSize.width, imageSize.height),
        Paint(),
      );
      canvas.restore();
      final x = imageSize.width * compare;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, imageSize.height),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 3 / fit.scale,
      );
    }
    // 裁剪框
    if (mode == ToolMode.crop) {
      final r = Rect.fromLTRB(crop.left * imageSize.width,
          crop.top * imageSize.height, crop.right * imageSize.width,
          crop.bottom * imageSize.height);
      final dim = Paint()..color = Colors.black.withValues(alpha: 0.55);
      canvas.drawRect(Rect.fromLTWH(0, 0, imageSize.width, r.top), dim);
      canvas.drawRect(
          Rect.fromLTWH(0, r.bottom, imageSize.width, imageSize.height - r.bottom),
          dim);
      canvas.drawRect(Rect.fromLTWH(0, r.top, r.left, r.height), dim);
      canvas.drawRect(
          Rect.fromLTWH(r.right, r.top, imageSize.width - r.right, r.height),
          dim);
      canvas.drawRect(
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3 / fit.scale
            ..color = Colors.white);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CanvasPainter old) => true;
}
