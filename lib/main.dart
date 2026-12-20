import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'editor.dart';
import 'image_ops.dart';
import 'models.dart';
import 'project_store.dart';
import 'simulated_bill.dart';

void main() => runApp(const ImageTextEditorApp());

class ImageTextEditorApp extends StatelessWidget {
  const ImageTextEditorApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '图片文字编辑器',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFFFF7D00),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _store = ProjectStore();
  final _picker = ImagePicker();
  List<ProjectMeta> _projects = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final list = await _store.list();
    if (mounted) setState(() => _projects = list);
  }

  Future<ProjectMeta> _createProject(
      Uint8List originalBytes, String name) async {
    final decoded = decodeOrThrow(originalBytes);
    final now = DateTime.now();
    final meta = ProjectMeta(
      id: newId(),
      name: name,
      createdAt: now,
      updatedAt: now,
      width: decoded.width,
      height: decoded.height,
    );
    await _store.saveOriginal(meta.id, originalBytes);
    await _store.saveBackground(meta.id, encodePng(decoded));
    final thumb = img.copyResize(decoded,
        width: decoded.width >= decoded.height ? 320 : null,
        height: decoded.height > decoded.width ? 320 : null);
    await _store.saveThumb(meta.id, encodePng(thumb));
    await _store.saveLayers(meta.id, []);
    await _store.saveMeta(meta);
    return meta;
  }

  Future<void> _open(ProjectMeta meta, {bool autoOcr = false}) async {
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => EditorPage(meta: meta, autoOcr: autoOcr)));
    _refresh();
  }

  Future<void> _pick(ImageSource source) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await _picker.pickImage(source: source);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final meta = await _createProject(
          bytes, file.name.isEmpty ? '图片工程' : file.name);
      await _open(meta, autoOcr: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导入失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 生成标注模拟数据的示例海报，用于体验与测试识别/改字流程。
  Future<void> _sample() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      const w = 1080, h = 1350;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(const Rect.fromLTWH(0, 0, w * 1.0, h * 1.0),
          Paint()..color = const Color(0xFFFFF3E0));
      canvas.drawRect(const Rect.fromLTWH(0, 0, w * 1.0, 300),
          Paint()..color = const Color(0xFFFF7D00));
      void drawText(String text, double y, double size, Color color,
          {bool bold = false}) {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: TextStyle(
              fontSize: size,
              color: color,
              fontWeight: bold ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: w - 120);
        painter.paint(canvas, Offset((w - painter.width) / 2, y));
      }

      drawText('模拟海报（测试数据）', 90, 72, Colors.white, bold: true);
      drawText('周末特惠活动', 430, 96, const Color(0xFF222222), bold: true);
      drawText('全场商品 8 折', 600, 64, const Color(0xFFE53935), bold: true);
      drawText('活动时间：周六至周日', 760, 48, const Color(0xFF555555));
      drawText('地址：示例路 100 号', 860, 48, const Color(0xFF555555));
      drawText('电话：13800000000', 960, 48, const Color(0xFF555555));
      drawText('本图为模拟数据，仅供功能测试', 1180, 36, const Color(0xFF999999));
      final image = await recorder.endRecording().toImage(w, h);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final meta = await _createProject(
          data!.buffer.asUint8List(), '模拟海报（测试数据）');
      await _open(meta, autoOcr: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('图片文字编辑器')),
      body: Column(children: [
        if (_busy) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            Row(children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _busy ? null : () => _pick(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library),
                  label: const Text('从相册导入'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : () => _pick(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt),
                  label: const Text('拍照导入'),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _busy ? null : _sample,
              icon: const Icon(Icons.science),
              label: const Text('打开模拟海报（测试数据）'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SimulatedBillPage()),
              ),
              icon: const Icon(Icons.receipt_long),
              label: const Text('模拟账单模板（非真实交易凭证）'),
            ),
            const SizedBox(height: 8),
            const Text(
              '上传后自动识别文字。普通照片、海报可改字；支付账单自动提取字段，可打码脱敏，证明信息不可修改。原图只读不被覆盖。',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: _projects.isEmpty
              ? const Center(child: Text('暂无工程，导入一张图片开始编辑'))
              : ListView.builder(
                  itemCount: _projects.length,
                  itemBuilder: (context, i) {
                    final p = _projects[i];
                    return ListTile(
                      leading: FutureBuilder<File>(
                        future: _store.thumbFile(p.id),
                        builder: (context, snap) {
                          if (!snap.hasData) {
                            return const SizedBox(
                                width: 56, height: 56, child: Icon(Icons.image));
                          }
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.file(snap.data!,
                                width: 56, height: 56, fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) =>
                                    const Icon(Icons.broken_image)),
                          );
                        },
                      ),
                      title: Text(p.name,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                          '${p.width}×${p.height} · ${p.updatedAt.month}月${p.updatedAt.day}日 ${p.updatedAt.hour.toString().padLeft(2, '0')}:${p.updatedAt.minute.toString().padLeft(2, '0')}'),
                      trailing: IconButton(
                        tooltip: '删除工程',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('删除工程？'),
                              content: const Text('工程文件将被删除，相册原图不受影响。'),
                              actions: [
                                TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: const Text('取消')),
                                FilledButton(
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const Text('删除')),
                              ],
                            ),
                          );
                          if (ok == true) {
                            await _store.delete(p.id);
                            _refresh();
                          }
                        },
                      ),
                      onTap: () => _open(p),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
