import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct RenderManifest: Encodable {
  struct Page: Encodable {
    let page: Int
    let image: String
    let width: Int
    let height: Int
    let cropBox: [CGFloat]
    let renderToPDF: [CGFloat]
  }

  let version = 1
  let pdfSHA256: String
  let pages: [Page]
}

struct RenderError: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

func render(_ pdf: URL, to directory: URL) throws {
  let data = try Data(contentsOf: pdf)
  guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
    document.isUnlocked, document.numberOfPages > 0 else {
    throw RenderError("Choose a readable, unlocked PDF with at least one page.")
  }
  guard !FileManager.default.fileExists(atPath: directory.path) else {
    throw RenderError("Choose a new output directory for these renders.")
  }
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
  var pages: [RenderManifest.Page] = []
  for number in 1...document.numberOfPages {
    let metadata = try autoreleasepool {
      guard let page = document.page(at: number) else { throw RenderError("Could not render page \(number).") }
      let box = page.getBoxRect(.cropBox)
      guard !box.isEmpty, !box.isInfinite else { throw RenderError("Page \(number) has an invalid crop box.") }
      let sideways = page.rotationAngle % 180 != 0
      let pageWidth = sideways ? box.height : box.width
      let pageHeight = sideways ? box.width : box.height
      let scale = min(2, 3_600 / max(pageWidth, pageHeight))
      let width = Int(ceil(pageWidth * scale))
      let height = Int(ceil(pageHeight * scale))
      let bounds = CGRect(x: 0, y: 0, width: width, height: height)
      guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw RenderError("Could not allocate the bitmap for page \(number).")
      }
      let transform = page.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true)
      context.setFillColor(gray: 1, alpha: 1)
      context.fill(bounds)
      context.concatenate(transform)
      context.clip(to: box)
      context.drawPDFPage(page)
      let fileName = String(format: "page-%04d.png", number)
      let file = directory.appendingPathComponent(fileName)
      guard let image = context.makeImage(), let writer = CGImageDestinationCreateWithURL(
        file as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw RenderError("Could not write the image for page \(number).")
      }
      CGImageDestinationAddImage(writer, image, nil)
      guard CGImageDestinationFinalize(writer) else { throw RenderError("Could not save page \(number).") }
      let inverse = transform.inverted()
      return RenderManifest.Page(page: number, image: fileName, width: width, height: height,
        cropBox: [box.minX, box.minY, box.width, box.height],
        renderToPDF: [inverse.a, inverse.b, inverse.c, inverse.d, inverse.tx, inverse.ty])
    }
    pages.append(metadata)
  }
  let fingerprint = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
  let manifest = directory.appendingPathComponent("manifest.json")
  try encoder.encode(RenderManifest(pdfSHA256: fingerprint, pages: pages)).write(to: manifest, options: .atomic)
  print(manifest.path)
}

do {
  guard CommandLine.arguments.count == 3 else {
    throw RenderError("Usage: swift sdk/render_pdf_for_qa.swift <pdf> <new-output-directory>")
  }
  try render(URL(fileURLWithPath: CommandLine.arguments[1]),
             to: URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
} catch {
  FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
  exit(1)
}
