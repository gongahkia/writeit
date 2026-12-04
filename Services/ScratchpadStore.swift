import CryptoKit
import Darwin
import Foundation

struct ScratchpadPage: Codable, Equatable, Identifiable {
  var id = UUID()
  var canvasSize = CGSize(width: 400, height: 320)
  var strokes: [InkStroke] = []
  var resolutions: [ScratchpadInkResolution] = []
  var flowchartCorrections: [String: FlowchartNodeCorrection]?
}

struct FlowchartNodeCorrection: Codable, Equatable {
  let strokeIDs: [UUID]
  var shape: FlowchartNodeShape?
  var label: String?
}

struct ScratchpadInkResolution: Codable, Equatable {
  enum Content: Codable, Equatable {
    case text(String)
    case image(Data)
  }

  let id: UUID
  let selection: CGRect
  let bounds: CGRect
  let strokeIDs: [UUID]
  let content: Content
}

enum ScratchpadStorageError: LocalizedError {
  case unreadable, changedElsewhere, unavailable

  var errorDescription: String? {
    switch self {
    case .unreadable: "The saved Scratchpad could not be opened."
    case .changedElsewhere: "Another WriteIt instance changed the saved Scratchpad. Export any unsaved work before reopening WriteIt."
    case .unavailable: "WriteIt couldn’t save the Scratchpad on this Mac."
    }
  }
}

final class ScratchpadStore {
  static let keychainAccount = "scratchpad-key"

  struct OpenNotebook {
    let pages: [UUID]
    let active: SavedPage
  }

  struct SavedPage: Codable {
    let page: ScratchpadPage
    let generation: UUID
  }

  private struct Index: Codable {
    let version: Int
    var pages: [UUID]
    var activePage: UUID
  }

  let directory: URL
  private var key: SymmetricKey?

  init(directory: URL? = nil, key: SymmetricKey? = nil) {
    self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("WriteIt/Scratchpad", isDirectory: true)
    self.key = key
  }

  func load() throws -> OpenNotebook? {
    try withLock {
      guard let index = try readIndex() else { return nil }
      return OpenNotebook(pages: index.pages, active: try readPage(index.activePage))
    }
  }

  func openPage(_ id: UUID) throws -> OpenNotebook {
    try withLock {
      guard var index = try readIndex(), index.pages.contains(id) else {
        throw ScratchpadStorageError.changedElsewhere
      }
      let page = try readPage(id)
      if index.activePage != id {
        index.activePage = id
        try write(index, to: indexURL)
      }
      return OpenNotebook(pages: index.pages, active: page)
    }
  }

  func addPage(_ page: ScratchpadPage) throws -> OpenNotebook {
    try withLock {
      guard let index = try readIndex(), !index.pages.contains(page.id) else {
        throw ScratchpadStorageError.changedElsewhere
      }
      return try append(page, to: index)
    }
  }

  func save(_ page: ScratchpadPage, replacing generation: UUID?) throws -> SavedPage {
    try withLock {
      guard let index = try readIndex() else {
        guard generation == nil else { throw ScratchpadStorageError.changedElsewhere }
        return try append(page, to: Index(version: 1, pages: [], activePage: page.id)).active
      }
      guard index.pages.contains(page.id), try readPage(page.id).generation == generation else {
        throw ScratchpadStorageError.changedElsewhere
      }
      let saved = SavedPage(page: page, generation: UUID())
      try write(saved, to: pageURL(page.id))
      return saved
    }
  }

  func erase() throws {
    try withLock {
      if FileManager.default.fileExists(atPath: directory.path) {
        try FileManager.default.removeItem(at: directory)
      }
    }
  }

  private var indexURL: URL { directory.appendingPathComponent("notebook.sealed") }

  private func pageURL(_ id: UUID) -> URL {
    directory.appendingPathComponent(id.uuidString).appendingPathExtension("sealed")
  }

  private func readIndex() throws -> Index? {
    guard FileManager.default.fileExists(atPath: indexURL.path) else { return nil }
    let index = try read(Index.self, at: indexURL)
    guard index.version == 1, Set(index.pages).count == index.pages.count,
      index.pages.contains(index.activePage)
    else { throw ScratchpadStorageError.unreadable }
    return index
  }

  private func readPage(_ id: UUID) throws -> SavedPage {
    let saved = try read(SavedPage.self, at: pageURL(id))
    let size = saved.page.canvasSize
    guard saved.page.id == id, size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0
    else { throw ScratchpadStorageError.unreadable }
    return saved
  }

  private func append(_ page: ScratchpadPage, to currentIndex: Index) throws -> OpenNotebook {
    let saved = SavedPage(page: page, generation: UUID())
    let url = pageURL(page.id)
    var index = currentIndex
    index.pages.append(page.id)
    index.activePage = page.id
    try write(saved, to: url)
    do {
      try write(index, to: indexURL)
    } catch {
      try? FileManager.default.removeItem(at: url)
      throw error
    }
    return OpenNotebook(pages: index.pages, active: saved)
  }

  private func read<Value: Decodable>(_ type: Value.Type, at url: URL) throws -> Value {
    do {
      let box = try AES.GCM.SealedBox(combined: Data(contentsOf: url))
      let data = try AES.GCM.open(box, using: encryptionKey(createIfMissing: false))
      return try JSONDecoder().decode(type, from: data)
    } catch {
      throw ScratchpadStorageError.unreadable
    }
  }

  private func write<Value: Encodable>(_ value: Value, to url: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let data = try JSONEncoder().encode(value)
    let sealed = try AES.GCM.seal(data, using: encryptionKey(createIfMissing: true))
    guard let encrypted = sealed.combined else { throw ScratchpadStorageError.unavailable }
    try encrypted.write(to: url, options: .atomic)
  }

  private func encryptionKey(createIfMissing: Bool) throws -> SymmetricKey {
    if let key { return key }
    if let data = try KeychainStore.data(for: Self.keychainAccount) {
      let key = SymmetricKey(data: data)
      self.key = key
      return key
    }
    guard createIfMissing else { throw ScratchpadStorageError.unreadable }
    let key = SymmetricKey(size: .bits256)
    try KeychainStore.set(key.withUnsafeBytes { Data($0) }, for: Self.keychainAccount)
    self.key = key
    return key
  }

  private func withLock<Value>(_ action: () throws -> Value) throws -> Value {
    let parent = directory.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    let lock = parent.appendingPathComponent(".\(directory.lastPathComponent).lock")
    let descriptor = Darwin.open(lock.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else { throw ScratchpadStorageError.unavailable }
    defer { close(descriptor) }
    guard flock(descriptor, LOCK_EX) == 0 else { throw ScratchpadStorageError.unavailable }
    return try action()
  }
}
