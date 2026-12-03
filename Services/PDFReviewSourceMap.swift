import CoreGraphics
import CryptoKit
import Foundation
import PDFKit

struct PDFReviewSourceMap: Decodable {
  struct Location: Codable, Hashable {
    let path: String
    let sectionID: String?
    let line: Int?
    let sourceSHA256: String

    var label: String {
      let lineSuffix = line.map { ":\($0)" } ?? ""
      let sectionSuffix = sectionID.map { " [\($0)]" } ?? ""
      return path + lineSuffix + sectionSuffix
    }

    fileprivate var isValid: Bool {
      let components = path.split(separator: "/", omittingEmptySubsequences: false)
      return (1...512).contains(path.utf8.count) && !path.contains("\\") && !path.contains(":")
        && !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        && components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
        && (line != nil || sectionID != nil) && (line.map { $0 > 0 } ?? true)
        && (sectionID.map { id in
          (1...200).contains(id.utf8.count) && !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        } ?? true) && PDFReviewSourceMap.isDigest(sourceSHA256)
    }
  }

  struct Region: Decodable {
    let page: Int
    let boundsInPDFPoints: PDFReviewExchange.Bounds
    let source: Location
  }

  let version: Int
  let pdfSHA256: String
  let regions: [Region]

  fileprivate static func isDigest(_ digest: String) -> Bool {
    digest.utf8.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }

  @MainActor
  fileprivate func isValid(in document: PDFDocument) -> Bool {
    guard version == 1, Self.isDigest(pdfSHA256), (1...5_000).contains(regions.count) else { return false }
    var pageBounds: [Int: CGRect] = [:]
    for region in regions {
      guard (1...document.pageCount).contains(region.page), region.source.isValid else { return false }
      let rect = region.boundsInPDFPoints
      guard [rect.x, rect.y, rect.width, rect.height].allSatisfy(\.isFinite), rect.width > 0, rect.height > 0
      else { return false }
      let crop = pageBounds[region.page] ?? document.page(at: region.page - 1)?.bounds(for: .cropBox) ?? .null
      guard crop.contains(rect.rectangle) else { return false }
      pageBounds[region.page] = crop
    }
    return true
  }
}

enum PDFReviewSourceMapState {
  case missing, invalid, stale, ready(PDFReviewSourceMap)

  var title: String {
    switch self {
    case .missing: "No source map"
    case .invalid: "Source map is invalid"
    case .stale: "Source map belongs to another PDF revision"
    case .ready: "Source map loaded"
    }
  }

  @MainActor
  static func load(beside pdf: URL, revision: String, document: PDFDocument) -> Self {
    let url = pdf.deletingPathExtension().appendingPathExtension("writeit-map.json")
    guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
    guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
      let map = try? PDFReviewExchange.readSourceMap(from: url),
      map.version == 1, PDFReviewSourceMap.isDigest(map.pdfSHA256) else { return .invalid }
    guard map.pdfSHA256 == revision else { return .stale }
    return map.isValid(in: document) ? .ready(map) : .invalid
  }
}

enum PDFReviewSourceStatus: String, Encodable {
  case linked, unmatched, ambiguous, staleMap, invalidMap, outdatedTarget, staleSource, sourceUnavailable

  var title: String {
    switch self {
    case .linked: "Source linked"
    case .unmatched: "No mapped source overlaps the target"
    case .ambiguous: "Target overlaps multiple source locations"
    case .staleMap: "The map belongs to another PDF revision"
    case .invalidMap: "The source map could not be read"
    case .outdatedTarget: "Re-anchor the target on the current PDF"
    case .staleSource: "The source file changed since the PDF was generated"
    case .sourceUnavailable: "The source file is unavailable in this project folder"
    }
  }
}

struct PDFReviewSourceResolver {
  private enum SourceFile {
    case unavailable
    case checksum(String)
  }

  let state: PDFReviewSourceMapState
  let project: URL
  private var files: [String: SourceFile] = [:]

  init(state: PDFReviewSourceMapState, project: URL) {
    self.state = state
    self.project = project.resolvingSymlinksInPath().standardizedFileURL
  }

  mutating func resolve(_ anchor: PDFReviewAnchor) -> (PDFReviewSourceStatus?, PDFReviewSourceMap.Location?) {
    switch state {
    case .missing: return (nil, nil)
    case .invalid: return (.invalidMap, nil)
    case .stale: return (.staleMap, nil)
    case .ready(let map):
      guard anchor.revision == map.pdfSHA256 else { return (.outdatedTarget, nil) }
      let regions = map.regions.filter { $0.page == anchor.page }
      let tips = anchor.arrows?.map(\.tip) ?? []
      let bounds = anchor.region.map { [$0.bounds] } ?? anchor.rectangles
      let pointed = regions.filter { region in tips.contains { region.boundsInPDFPoints.rectangle.contains($0) } }
      let matches = pointed.isEmpty ? regions.filter { region in
        bounds.contains { !$0.intersection(region.boundsInPDFPoints.rectangle).isEmpty }
      } : pointed
      let locations = Set(matches.map(\.source))
      guard let location = locations.first else { return (.unmatched, nil) }
      guard locations.count == 1 else { return (.ambiguous, nil) }
      let file = files[location.path] ?? readSource(at: location.path)
      files[location.path] = file
      switch file {
      case .unavailable: return (.sourceUnavailable, nil)
      case .checksum(let digest):
        return digest == location.sourceSHA256 ? (.linked, location) : (.staleSource, nil)
      }
    }
  }

  private func readSource(at path: String) -> SourceFile {
    let url = project.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
    let limit = 16 * 1024 * 1024
    guard url.pathComponents.starts(with: project.pathComponents),
      let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
      values.isRegularFile == true, let count = values.fileSize, count <= limit,
      let file = try? FileHandle(forReadingFrom: url) else { return .unavailable }
    defer { try? file.close() }
    guard let data = try? file.read(upToCount: limit + 1) ?? Data(), data.count <= limit else { return .unavailable }
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    return .checksum(digest)
  }
}
