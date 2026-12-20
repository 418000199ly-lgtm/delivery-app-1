import Flutter
import UIKit
import Vision

enum VisionOcrChannel {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "image_text_editor/ocr", binaryMessenger: messenger)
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
          DispatchQueue.main.async {
            result(FlutterError(
              code: "ocr_failed", message: error.localizedDescription, details: nil))
          }
          return
        }
        var blocks: [[String: Any]] = []
        for observation in (request.results as? [VNRecognizedTextObservation]) ?? [] {
          guard let candidate = observation.topCandidates(1).first else { continue }
          let box = observation.boundingBox
          blocks.append([
            "text": candidate.string,
            "x": box.origin.x,
            "y": 1.0 - box.origin.y - box.size.height,
            "w": box.size.width,
            "h": box.size.height,
            "confidence": candidate.confidence,
          ])
        }
        DispatchQueue.main.async { result(blocks) }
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
            result(FlutterError(
              code: "ocr_failed", message: error.localizedDescription, details: nil))
          }
        }
      }
    }
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      VisionOcrChannel.register(messenger: controller.binaryMessenger)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
