import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

public enum Images {
  public static func size(_ data: Data) -> (width: Int, height: Int)? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = info[kCGImagePropertyPixelWidth] as? Int,
          let height = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
    return (width, height)
  }

  /// PNG no larger than `side` on its long edge. Decodes at the target size, not full size.
  public static func png(_ data: Data, maxSide side: Int) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
          ] as CFDictionary) else { return nil }
    let out = NSMutableData()
    guard let target = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(target, image, nil)
    return CGImageDestinationFinalize(target) ? out as Data : nil
  }

  /// Stores as PNG, because apps often copy uncompressed TIFF.
  public static func capture(_ data: Data, app: String, bundleID: String) -> Capture? {
    guard let size = size(data) else { return nil }
    let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
    guard let png = isPNG ? data : png(data, maxSide: max(size.width, size.height)), png.count < 30_000_000 else { return nil }
    return Capture(kind: .image, text: "", preview: "\(size.width) × \(size.height)", contents: [("public.png", png)],
                   thumb: self.png(png, maxSide: 320), app: app, bundleID: bundleID)
  }

  public static func recognizeText(_ data: Data) throws -> String {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.automaticallyDetectsLanguage = true
    try VNImageRequestHandler(data: data).perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
  }
}
