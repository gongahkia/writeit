import CryptoKit
import Foundation
import Testing

@testable import WriteIt

struct ScratchpadStoreTests {
  @Test("scratchpad storage encrypts pages and rejects stale writers")
  func encryptsAndRejectsStaleWriters() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = root.appendingPathComponent("Scratchpad")
    let key = SymmetricKey(size: .bits256)
    let store = ScratchpadStore(directory: directory, key: key)
    let other = ScratchpadStore(directory: directory, key: key)
    let review = ScratchpadInkResolution(
      id: UUID(), selection: CGRect(x: 10, y: 10, width: 40, height: 40),
      bounds: CGRect(x: 14, y: 14, width: 25, height: 25), strokeIDs: [],
      content: .text("private handwritten note"))
    let first = ScratchpadPage(resolutions: [review])
    let saved = try store.save(first, replacing: nil)
    let pageURL = directory.appendingPathComponent(first.id.uuidString).appendingPathExtension("sealed")
    let ciphertext = try Data(contentsOf: pageURL)
    #expect(ciphertext.range(of: Data("private handwritten note".utf8)) == nil)
    let archive = try other.load()
    let loaded = try #require(archive)
    #expect(loaded.active.page == first)

    var edited = first
    edited.canvasSize = CGSize(width: 640, height: 480)
    let latest = try other.save(edited, replacing: loaded.active.generation)
    #expect(throws: ScratchpadStorageError.changedElsewhere) {
      try store.save(first, replacing: saved.generation)
    }
    #expect(try store.load()?.active.page == edited)

    try other.erase()
    #expect(try store.load() == nil)
    #expect(throws: ScratchpadStorageError.changedElsewhere) {
      try store.save(edited, replacing: latest.generation)
    }
  }
}
