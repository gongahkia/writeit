import CoreGraphics
import Foundation

enum PDFReviewState: String, Codable {
  case open, agentAddressed, needsClarification, verified

  var title: String {
    switch self {
    case .open: "Open"
    case .agentAddressed: "Agent addressed"
    case .needsClarification: "Needs clarification"
    case .verified: "Verified"
    }
  }
}

struct PDFReviewAgentUpdate: Codable, Equatable {
  enum Status: String, Codable { case addressed, needsClarification }

  let annotationID: UUID
  let status: Status
  let note: String?
}

struct PDFReviewAgentReport: Codable {
  let version: Int
  let reviewedPDFSHA256: String
  let resultPDFSHA256: String?
  let updates: [PDFReviewAgentUpdate]
}

struct PDFReviewAgentProposals: Decodable {
  struct Proposal: Decodable {
    let annotationID: UUID
    let page: Int
    let text: String
    let target: PDFReviewExchange.Bounds
    let strokes: [[PDFReviewAgentInkPoint]]?
  }

  let version: Int
  let pdfSHA256: String
  let proposals: [Proposal]
}

struct PDFReviewAgentInkPoint: Codable {
  let x: CGFloat
  let y: CGFloat

  var position: CGPoint { CGPoint(x: x, y: y) }
}

enum PDFReviewExchangeError: LocalizedError, Equatable {
  case noFeedback, invalidReport, wrongRevision, unknownAnnotation
  case unreadablePDF, lockedPDF, emptyPDF, missingReply, unsavedReview
  case invalidProposals, wrongProposalRevision, invalidProposal(UUID)
  case invalidSourceMap

  var errorDescription: String? {
    switch self {
    case .noFeedback: "Add feedback before exporting a review."
    case .invalidReport: "Choose a version 1 WriteIt reply with one update per annotation."
    case .wrongRevision: "Open the PDF revision that this reply belongs to."
    case .unknownAnnotation: "This reply includes feedback that is missing from the open review."
    case .unreadablePDF: "This file could not be opened as a PDF."
    case .lockedPDF: "Unlock the PDF before opening it for review."
    case .emptyPDF: "This PDF has no pages to review."
    case .missingReply: "Place response.json beside the revised PDF, then open the PDF with Open Revision & Reply."
    case .unsavedReview: "Save or reload the current review before opening another PDF."
    case .invalidProposals: "Choose a version 1 WriteIt agent marks file with 1–100 unique annotations."
    case .wrongProposalRevision: "Open the exact PDF revision that these agent marks belong to."
    case .invalidProposal(let id): "Agent mark \(id) needs text and valid coordinates on a page of this PDF."
    case .invalidSourceMap: "The source map could not be read."
    }
  }
}

struct PDFReviewExchange {
  static let version = 1

  struct Feedback: Encodable {
    let version = PDFReviewExchange.version
    let document: String
    let pdfSHA256: String
    let sourceReference: String?
    let comments: [Comment]
  }

  struct Comment: Encodable {
    let annotationID: UUID
    let instruction: String
    let author: String?
    let state: PDFReviewState
    let verifiedPDFSHA256: String?
    let agentNote: String?
    let targets: [Target]
  }

  struct Target: Encodable {
    let pdfSHA256: String
    let page: Int
    let resolved: Bool
    let quote: String
    let region: String?
    let method: PDFReviewTargetMethod?
    let arrowTipsInPDFPoints: [PDFReviewAgentInkPoint]?
    let boundsInPDFPoints: [Bounds]
    let sourceStatus: PDFReviewSourceStatus?
    let source: PDFReviewSourceMap.Location?
  }

  struct Bounds: Codable {
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat

    var rectangle: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    init(_ rect: CGRect) {
      x = rect.minX
      y = rect.minY
      width = rect.width
      height = rect.height
    }
  }

  static func export(markdown: String, feedback: Feedback, to directory: URL) throws -> URL {
    let name = "writeit-review-\(UUID().uuidString.lowercased())"
    let staging = directory.appendingPathComponent(".\(name).tmp", isDirectory: true)
    let destination = directory.appendingPathComponent(name, isDirectory: true)
    let files = FileManager.default
    try files.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: staging) }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let instructions = """

      ## Reply to WriteIt

      Address open feedback with a resolved target. Use `needsClarification` when the target or instruction is unclear. Use `addressed` once you have made the change. Leave verified items alone.

      Target pages are one-based. `boundsInPDFPoints` and `arrowTipsInPDFPoints` use PDF page space with its origin at the lower-left. Use the quoted text, linking method, and page fingerprint to confirm the target. An empty quote identifies a region by coordinates.

      `source`, when present, identifies a file relative to the project folder containing this review bundle. Use its section ID or line and confirm its `sourceSHA256` before editing. If `sourceStatus` reports a problem, use the PDF quote and coordinates to locate the editable source or request clarification.

      Save a `response.json` using this structure. Include only items you worked on and copy their exact `annotationID` values from `feedback.json`.

      ```json
      {
        "version": \(version),
        "reviewedPDFSHA256": "\(feedback.pdfSHA256)",
        "updates": [
          {"annotationID": "<annotationID from feedback.json>", "status": "addressed", "note": "What changed"}
        ]
      }
      ```

      If you return a regenerated PDF, place it beside `response.json` and include its exact SHA-256 as `resultPDFSHA256`. The reviewer selects the PDF once with **Open Revision & Reply…**. The reviewer verifies each change in WriteIt.

      To propose new handwritten feedback, use the WriteIt agent handwriting SDK to produce `agent-marks.json`. The reviewer imports it through **Import → Agent Marks…** and chooses which marks to accept.

      """
    try Data((markdown + instructions).utf8).write(to: staging.appendingPathComponent("feedback.md"))
    try encoder.encode(feedback).write(to: staging.appendingPathComponent("feedback.json"))
    try files.moveItem(at: staging, to: destination)
    return destination
  }

  static func readReport(from url: URL) throws -> PDFReviewAgentReport {
    try readJSON(from: url, failure: .invalidReport)
  }

  static func readSourceMap(from url: URL) throws -> PDFReviewSourceMap {
    try readJSON(from: url, failure: .invalidSourceMap)
  }

  static func readReplyBesidePDF(_ pdf: URL) throws -> PDFReviewAgentReport {
    let reply = pdf.deletingLastPathComponent().appendingPathComponent("response.json")
    guard FileManager.default.fileExists(atPath: reply.path) else { throw PDFReviewExchangeError.missingReply }
    return try readReport(from: reply)
  }

  static func readProposals(from url: URL) throws -> PDFReviewAgentProposals {
    try readJSON(from: url, failure: .invalidProposals)
  }

  private static func readJSON<T: Decodable>(from url: URL, failure: PDFReviewExchangeError) throws -> T {
    let limit = 2 * 1024 * 1024
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    guard let data = try file.read(upToCount: limit + 1), data.count <= limit,
      let value = try? JSONDecoder().decode(T.self, from: data) else {
      throw failure
    }
    return value
  }
}
