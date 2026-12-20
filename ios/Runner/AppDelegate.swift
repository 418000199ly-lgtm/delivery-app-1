import Flutter
import UIKit
import Vision

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "image_text_editor/ocr",
        binaryMessenger: controller.binaryMessenger)
      channel.setMethodCallHandler { call, result in
        guard call.method == "recognize" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let args = call.arguments as? [String: Any],
              let path = args["path"] as? String,
              let image = UIImage(contentsOfFile: path),
              let cgImage = image.cgImage else {
          result(FlutterError(code: "bad_image", message: "无法读取图片", details: nil))
          return
        }
        let request = VNRecognizeTextRequest { request, error in
          if let error = error {
            result(FlutterError(code: "ocr_failed", message: error.localizedDescription, details: nil))
            return
          }
          var blocks: [[String: Any]] = []
          for observation in (request.results as? [VNRecognizedTextObservation]) ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let box = observation.boundingBox
            // Vision 归一化坐标原点在左下，转为左上。
            blocks.append([
              "text": candidate.string,
              "x": box.origin.x,
              "y": 1.0 - box.origin.y - box.size.height,
              "w": box.size.width,
              "h": box.size.height,
              "confidence": candidate.confidence,
            ])
          }
          result(blocks)
        }
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            try handler.perform([request])
          } catch {
            DispatchQueue.main.async {
              result(FlutterError(code: "ocr_failed", message: error.localizedDescription, details: nil))
            }
          }
        }
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
