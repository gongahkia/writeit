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

enum PDFReviewExchangeError: LocalizedError, Equatable {
  case noFeedback, invalidReport, wrongRevision, unknownAnnotation

  var errorDescription: String? {
    switch self {
    case .noFeedback: "Add feedback before exporting a review."
    case .invalidReport: "Choose a version 1 WriteIt reply with one update per annotation."
    case .wrongRevision: "Open the PDF revision that this reply belongs to."
    case .unknownAnnotation: "This reply includes feedback that is missing from the open review."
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
    let state: PDFReviewState
    let agentNote: String?
    let targets: [Target]
  }

  struct Target: Encodable {
    let pdfSHA256: String
    let page: Int
    let resolved: Bool
    let quote: String
    let region: String?
    let boundsInPDFPoints: [Bounds]
  }

  struct Bounds: Encodable {
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat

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

      Target pages are one-based. `boundsInPDFPoints` uses PDF page space with its origin at the lower-left. Use the quoted text and page fingerprint to confirm the target.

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

      If you return a regenerated PDF, you can include its exact SHA-256 as `resultPDFSHA256`. The reviewer opens that PDF using **Open Revision and Carry Feedback**, then imports this reply. The reviewer verifies each change in WriteIt.
      """
    try Data((markdown + instructions).utf8).write(to: staging.appendingPathComponent("feedback.md"))
    try encoder.encode(feedback).write(to: staging.appendingPathComponent("feedback.json"))
    try files.moveItem(at: staging, to: destination)
    return destination
  }

  static func readReport(from url: URL) throws -> PDFReviewAgentReport {
    let limit = 2 * 1024 * 1024
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    guard let data = try file.read(upToCount: limit + 1), data.count <= limit,
      let report = try? JSONDecoder().decode(PDFReviewAgentReport.self, from: data) else {
      throw PDFReviewExchangeError.invalidReport
    }
    return report
  }
}
