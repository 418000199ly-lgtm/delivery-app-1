package com.example.image_text_editor

import android.graphics.BitmapFactory
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "image_text_editor/ocr")
            .setMethodCallHandler { call, result ->
                if (call.method != "recognize") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val path = call.argument<String>("path")
                if (path == null) {
                    result.error("bad_args", "缺少图片路径", null)
                    return@setMethodCallHandler
                }
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(path, bounds)
                val width = bounds.outWidth.toDouble()
                val height = bounds.outHeight.toDouble()
                if (width <= 0 || height <= 0) {
                    result.error("bad_image", "无法读取图片", null)
                    return@setMethodCallHandler
                }
                val recognizer = TextRecognition.getClient(
                    ChineseTextRecognizerOptions.Builder().build()
                )
                val image = InputImage.fromFilePath(this, android.net.Uri.fromFile(File(path)))
                recognizer.process(image)
                    .addOnSuccessListener { text ->
                        val blocks = mutableListOf<Map<String, Any?>>()
                        for (block in text.textBlocks) {
                            for (line in block.lines) {
                                val box = line.boundingBox ?: continue
                                if (line.text.isBlank()) continue
                                blocks.add(
                                    mapOf(
                                        "text" to line.text,
                                        "x" to box.left / width,
                                        "y" to box.top / height,
                                        "w" to box.width() / width,
                                        "h" to box.height() / height,
                                        "confidence" to null
                                    )
                                )
                            }
                        }
                        recognizer.close()
                        result.success(blocks)
                    }
                    .addOnFailureListener { e ->
                        recognizer.close()
                        result.error("ocr_failed", e.message ?: "识别失败", null)
                    }
            }
    }
}
