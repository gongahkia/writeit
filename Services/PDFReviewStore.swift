import CryptoKit
import Darwin
import Foundation
import PDFKit

struct PDFReviewExcerpt: Codable {
  let text: String
  let before: String
  let after: String

  init?(selection: PDFSelection, page: PDFPage) {
    guard let text = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
      let pageText = page.string as NSString?, selection.numberOfTextRanges(on: page) == 1 else { return nil }
    let range = selection.range(at: 0, on: page)
    guard range.location <= pageText.length, range.length <= pageText.length - range.location else { return nil }
    let context = Self.context(in: pageText, around: range)
    self.text = text
    before = context.before
    after = context.after
  }

  @MainActor
  func locate(in document: PDFDocument) -> (page: Int, selection: PDFSelection)? {
    let words = text.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
    let leading = text.first.map { $0.isLetter || $0.isNumber } == true ? "(?<![\\p{L}\\p{N}])" : ""
    let trailing = text.last.map { $0.isLetter || $0.isNumber } == true ? "(?![\\p{L}\\p{N}])" : ""
    // A regenerated PDF can move a line break without changing the quoted text.
    guard !words.isEmpty, let pattern = try? NSRegularExpression(
      pattern: "(?=\(leading)(\(words.joined(separator: "\\s+")))\(trailing))"
    ) else { return nil }
    var best: (page: Int, range: NSRange, score: Int)?
    var tied = false
    for index in 0..<document.pageCount {
      guard let pageText = document.page(at: index)?.string as NSString? else { continue }
      let matches = pattern.matches(in: pageText as String, range: NSRange(location: 0, length: pageText.length))
      for match in matches {
        let range = match.range(at: 1)
        let context = Self.context(in: pageText, around: range)
        let score = (before.isEmpty || !context.before.hasSuffix(before) ? 0 : 1)
          + (after.isEmpty || !context.after.hasPrefix(after) ? 0 : 1)
        if let best, best.score >= score {
          if best.score == score { tied = true }
          continue
        }
        best = (index, range, score)
        tied = false
      }
    }
    guard !tied, let best, let selection = document.page(at: best.page)?.selection(for: best.range) else { return nil }
    return (best.page + 1, selection)
  }

  private static func context(in text: NSString, around range: NSRange) -> (before: String, after: String) {
    let start = max(0, range.location - 64)
    let end = NSMaxRange(range)
    return (
      normalized(text.substring(with: NSRange(location: start, length: range.location - start))),
      normalized(text.substring(with: NSRange(location: end, length: min(64, text.length - end))))
    )
  }

  private static func normalized(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }
}

struct PDFReviewSnapshot: Codable {
  var draft: PDFReviewComment?
  var comments: [PDFReviewComment] = []
  var anchorTool: PDFReviewTool = .circle
  var tool: PDFReviewTool = .circle
  var sourceReference = ""
  var projectFolder: URL?
  var pendingAgentMarks: [PDFReviewComment]?
  var importedAgentMarkIDs: Set<UUID>?
  var tutorSession: PDFTutorSession?
}

struct PDFReviewArchive: Codable {
  let version: Int
  let revision: String
  let generation: UUID
  let snapshot: PDFReviewSnapshot
}

enum PDFReviewStorageError: LocalizedError {
  case unreadable, superseded, unavailable

  var errorDescription: String? {
    switch self {
    case .unreadable: "This PDF’s saved review could not be read."
    case .superseded: "Another WriteIt window saved this review. Reopen the PDF before changing the saved copy."
    case .unavailable: "WriteIt could not save the review locally."
    }
  }
}

struct PDFReviewStore {
  static let keychainAccount = "pdf-review-key"
  let directory: URL
  var key: SymmetricKey?

  init(directory: URL? = nil, key: SymmetricKey? = nil) {
    self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("WriteIt/PDFReviews", isDirectory: true)
    self.key = key
  }

  func load(revision: String) throws -> PDFReviewArchive? {
    try withLock { try read(revision: revision) }
  }

  func save(_ snapshot: PDFReviewSnapshot, revision: String, replacing generation: UUID?) throws -> UUID {
    try withLock {
      guard try read(revision: revision)?.generation == generation else { throw PDFReviewStorageError.superseded }
      let archive = PDFReviewArchive(version: 1, revision: revision, generation: UUID(), snapshot: snapshot)
      let encrypted = try AES.GCM.seal(JSONEncoder().encode(archive), using: encryptionKey()).combined
      guard let encrypted else { throw PDFReviewStorageError.unavailable }
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try encrypted.write(to: archiveURL(revision), options: .atomic)
      return archive.generation
    }
  }

  func erase() throws {
    try withLock {
      if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
      if key == nil { try KeychainStore.delete(Self.keychainAccount) }
    }
  }

  private func archiveURL(_ revision: String) -> URL {
    directory.appendingPathComponent(revision).appendingPathExtension("sealed")
  }

  private func read(revision: String) throws -> PDFReviewArchive? {
    let url = archiveURL(revision)
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    do {
      let data = try Data(contentsOf: url)
      let box = try AES.GCM.SealedBox(combined: data)
      let archive = try JSONDecoder().decode(PDFReviewArchive.self, from: AES.GCM.open(box, using: encryptionKey()))
      guard archive.version == 1, archive.revision == revision else { throw PDFReviewStorageError.unreadable }
      return archive
    } catch {
      throw PDFReviewStorageError.unreadable
    }
  }

  private func encryptionKey() throws -> SymmetricKey {
    if let key { return key }
    if let data = try KeychainStore.data(for: Self.keychainAccount) { return SymmetricKey(data: data) }
    let key = SymmetricKey(size: .bits256)
    try KeychainStore.set(key.withUnsafeBytes { Data($0) }, for: Self.keychainAccount)
    return key
  }

  private func withLock<T>(_ action: () throws -> T) throws -> T {
    let parent = directory.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    let lock = parent.appendingPathComponent(".\(directory.lastPathComponent).lock")
    let descriptor = Darwin.open(lock.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else { throw PDFReviewStorageError.unavailable }
    defer { close(descriptor) }
    guard flock(descriptor, LOCK_EX) == 0 else { throw PDFReviewStorageError.unavailable }
    return try action()
  }
}
