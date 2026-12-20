import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// 工程目录：
/// projects/<id>/project.json, layers.json,
/// assets/original.bin, assets/background.png, assets/thumb.png
class ProjectStore {
  Future<Directory> _root() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/projects');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> projectDir(String id) async {
    final root = await _root();
    final dir = Directory('${root.path}/$id');
    await Directory('${dir.path}/assets').create(recursive: true);
    return dir;
  }

  Future<List<ProjectMeta>> list() async {
    final root = await _root();
    final metas = <ProjectMeta>[];
    await for (final e in root.list()) {
      if (e is! Directory) continue;
      final f = File('${e.path}/project.json');
      if (!await f.exists()) continue;
      try {
        metas.add(ProjectMeta.fromJson(
            jsonDecode(await f.readAsString()) as Map<String, dynamic>));
      } catch (_) {
        // 损坏工程跳过，不崩溃。
      }
    }
    metas.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return metas;
  }

  Future<void> _atomicWrite(File file, List<int> bytes) async {
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(file.path);
  }

  Future<void> saveMeta(ProjectMeta meta) async {
    final dir = await projectDir(meta.id);
    await _atomicWrite(
        File('${dir.path}/project.json'), utf8.encode(meta.encode()));
  }

  Future<void> saveLayers(String id, List<TextLayer> layers) async {
    final dir = await projectDir(id);
    await _atomicWrite(File('${dir.path}/layers.json'),
        utf8.encode(jsonEncode(layers.map((e) => e.toJson()).toList())));
  }

  Future<List<TextLayer>> loadLayers(String id) async {
    final dir = await projectDir(id);
    final f = File('${dir.path}/layers.json');
    if (!await f.exists()) return [];
    final raw = jsonDecode(await f.readAsString()) as List;
    return raw
        .map((e) => TextLayer.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<File> originalFile(String id) async =>
      File('${(await projectDir(id)).path}/assets/original.bin');
  Future<File> backgroundFile(String id) async =>
      File('${(await projectDir(id)).path}/assets/background.png');
  Future<File> thumbFile(String id) async =>
      File('${(await projectDir(id)).path}/assets/thumb.png');

  Future<void> saveOriginal(String id, Uint8List bytes) async =>
      _atomicWrite(await originalFile(id), bytes);
  Future<void> saveBackground(String id, Uint8List png) async =>
      _atomicWrite(await backgroundFile(id), png);
  Future<void> saveThumb(String id, Uint8List png) async =>
      _atomicWrite(await thumbFile(id), png);

  Future<void> delete(String id) async {
    final dir = await projectDir(id);
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
