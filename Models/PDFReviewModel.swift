import AppKit
import Combine
import CryptoKit
import PDFKit

enum PDFReviewTool: String, Codable, Identifiable {
  case circle, highlight, arrow, select, write, erase

  var id: Self { self }
}

struct PDFReviewPassage: Codable {
  let anchors: [PDFReviewAnchor]

  var quote: String { anchors.map(\.quote).filter { !$0.isEmpty }.joined(separator: "\n") }
  var pageNumbers: [Int] { Set(anchors.map(\.page)).sorted() }

  var pageLabel: String {
    guard !pageNumbers.isEmpty else { return "No linked target" }
    let label = pageNumbers.count == 1 ? "Page" : "Pages"
    return "\(label) \(pageNumbers.map(String.init).joined(separator: ", "))"
  }
}

struct PDFReviewComment: Codable, Identifiable {
  var id = UUID()
  var passage: PDFReviewPassage
  var originalRevision: String?
  var carriedFromRevision: String?
  var agentReply: PDFReviewAgentUpdate?
  var agentReplyRevision: String?
  var reviewerVerified: Bool?
  var reviewerVerifiedRevision: String?
  var ink: [PDFReviewPageStroke] = []
  var agentInk: [[PDFReviewAgentInkPoint]]?
  var tutorSessionID: UUID?
  var text = ""
  var hasUnreadInk = false

  var canSave: Bool {
    !passage.anchors.isEmpty && !hasUnreadInk && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  var isAgentAuthored: Bool { agentInk != nil }
  var hasVerification: Bool { reviewerVerifiedRevision != nil || reviewerVerified == true }

  var verificationRevision: String? {
    if let reviewerVerifiedRevision { return reviewerVerifiedRevision }
    // The old Boolean only identifies a revision when the comment has never been carried forward.
    guard reviewerVerified == true, originalRevision == nil else { return nil }
    return passage.anchors.first?.revision
  }

  func hasUnresolvedTarget(in revision: String?) -> Bool {
    passage.anchors.contains { $0.revision != revision }
  }

  func reviewState(in revision: String?) -> PDFReviewState {
    if let revision, verificationRevision == revision, !hasUnresolvedTarget(in: revision) { return .verified }
    switch agentReply?.status {
    case .addressed: return .agentAddressed
    case .needsClarification: return .needsClarification
    case nil: return .open
    }
  }
}

struct PDFReviewJump {
  let id = UUID()
  let page: Int
  let bounds: CGRect?
}

struct PDFTutorSession: Codable, Identifiable {
  var id = UUID()
  let passage: PDFReviewPassage
  var answered: [PDFTutorExchange] = []
  var current: PDFTutorReply
  var pausedDraft: PDFReviewComment?
}

struct PDFReviewQueue {
  var suggestions: [PDFReviewComment] = []
  var needsReview: [PDFReviewComment] = []
  var otherFeedback: [PDFReviewComment] = []

  var attentionIDs: [UUID] { (suggestions + needsReview).map(\.id) }
  var isEmpty: Bool { suggestions.isEmpty && needsReview.isEmpty && otherFeedback.isEmpty }
}

struct PDFReviewReanchor {
  let commentID: UUID
  let anchorIndex: Int
  let previousTool: PDFReviewTool
}

struct PDFReviewPageStroke: Codable {
  let page: Int
  let stroke: InkStroke
}

extension InkPoint {
  var position: CGPoint { CGPoint(x: x, y: y) }

  func placed(at position: CGPoint) -> InkPoint {
    InkPoint(x: position.x, y: position.y, pressure: pressure, timestamp: timestamp, inputSource: inputSource)
  }
}

enum PDFReviewTargetMethod: String, Codable {
  case circle, highlight, selection, arrow, nearbyText, agentRegion
}

struct PDFReviewArrow: Codable {
  let tail: CGPoint
  let tip: CGPoint

  init?(tail: CGPoint, tip: CGPoint) {
    let distance = hypot(tip.x - tail.x, tip.y - tail.y)
    guard distance.isFinite, distance >= 7 else { return nil }
    self.tail = tail
    self.tip = tip
  }

  var paths: [[CGPoint]] {
    let angle = atan2(tip.y - tail.y, tip.x - tail.x)
    let head = min(9, hypot(tip.x - tail.x, tip.y - tail.y) * 0.4)
    let wings = [-CGFloat.pi / 6, .pi / 6].map { offset in
      CGPoint(x: tip.x - head * cos(angle + offset), y: tip.y - head * sin(angle + offset))
    }
    return [[tail, tip], [wings[0], tip, wings[1]]]
  }
}

struct PDFReviewAnchor: Codable {
  let revision: String
  let page: Int
  let excerpts: [PDFReviewExcerpt]
  var region: PDFReviewRegion? = nil
  var highlight: PDFReviewHighlight? = nil
  var rectangles: [CGRect] = []
  var method: PDFReviewTargetMethod?
  var arrows: [PDFReviewArrow]?

  var quote: String { excerpts.map(\.text).joined(separator: "\n") }

  @MainActor
  init(revision: String, pageNumber: Int, page: PDFPage, selections: [PDFSelection],
       region: PDFReviewRegion? = nil, highlight: PDFReviewHighlight? = nil, method: PDFReviewTargetMethod? = nil) {
    self.revision = revision
    self.page = pageNumber
    excerpts = selections.flatMap { selection in
      (0..<selection.numberOfTextRanges(on: page)).compactMap { index in
        guard let range = page.selection(for: selection.range(at: index, on: page)) else { return nil }
        return PDFReviewExcerpt(selection: range, page: page)
      }
    }
    self.region = region
    self.highlight = highlight
    self.method = method
    rectangles = selections.flatMap { $0.selectionsByLine().map { $0.bounds(for: page) } }
  }

  func acceptsArrowTip(_ tip: CGPoint) -> Bool {
    if let region {
      let outline = PDFReviewRegion.path(for: region.outline)
      let edge = outline.copy(strokingWithWidth: 10, lineCap: .round, lineJoin: .round, miterLimit: 1)
      return outline.contains(tip) || edge.contains(tip)
    }
    return rectangles.contains { $0.insetBy(dx: -5, dy: -5).contains(tip) }
  }
}

@MainActor
private enum PDFReviewTextTarget {
  static func atArrowTip(_ tip: CGPoint, on page: PDFPage) -> PDFSelection? {
    guard let word = page.selectionForWord(at: tip),
      word.bounds(for: page).insetBy(dx: -3, dy: -3).contains(tip) else { return nil }
    return word
  }

  static func uniqueLine(near note: CGRect, on page: PDFPage) -> PDFSelection? {
    let reach: CGFloat = 36
    let area = note.insetBy(dx: -reach, dy: -reach).intersection(page.bounds(for: .cropBox))
    guard !area.isEmpty else { return nil }
    let lines = page.selection(for: area)?.selectionsByLine() ?? []
    let matches = lines.compactMap { line -> (line: PDFSelection, distance: CGFloat)? in
      let bounds = line.bounds(for: page)
      guard !bounds.isEmpty else { return nil }
      let dx = max(0, bounds.minX - note.maxX, note.minX - bounds.maxX)
      let dy = max(0, bounds.minY - note.maxY, note.minY - bounds.maxY)
      let distance = hypot(dx, dy)
      return distance <= reach ? (line, distance) : nil
    }.sorted { $0.distance < $1.distance }
    guard let best = matches.first,
      matches.count == 1 || matches[1].distance - best.distance >= 6 else { return nil }
    let local = best.line.bounds(for: page)
    return page.selectionForLine(at: CGPoint(x: local.midX, y: local.midY)) ?? best.line
  }
}

struct PDFReviewHighlight: Codable {
  let wordRanges: Set<NSRange>
  let rectangles: [CGRect]

  init?(stroke: InkStroke, on page: PDFPage, extending previous: PDFReviewHighlight?) {
    guard let text = page.string as NSString? else { return nil }
    var hits = Set<NSRange>()
    for (start, end) in zip(stroke.points, stroke.points.dropFirst()) {
      let dx = end.x - start.x
      let dy = end.y - start.y
      let distance = hypot(dx, dy)
      guard distance.isFinite, distance > 0 else { continue }
      let steps = max(1, Int(min(256, ceil(distance / 2))))
      for step in 0...steps {
        let fraction = CGFloat(step) / CGFloat(steps)
        let point = CGPoint(x: start.x + dx * fraction, y: start.y + dy * fraction)
        guard let word = page.selectionForWord(at: point),
          word.bounds(for: page).insetBy(dx: 0, dy: -1).contains(point),
          let string = word.string, !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { continue }
        for index in 0..<word.numberOfTextRanges(on: page) {
          hits.insert(word.range(at: index, on: page))
        }
      }
    }
    guard !hits.isEmpty else { return nil }
    let ranges = hits.union(previous?.wordRanges ?? [])
    self.wordRanges = ranges
    self.rectangles = Self.coalesced(ranges, in: text).compactMap { page.selection(for: $0) }
      .flatMap { $0.selectionsByLine().map { $0.bounds(for: page) } }
  }

  func selections(on page: PDFPage) -> [PDFSelection] {
    guard let text = page.string as NSString? else { return [] }
    return Self.coalesced(wordRanges, in: text).compactMap { page.selection(for: $0) }
  }

  private static func coalesced(_ ranges: Set<NSRange>, in text: NSString) -> [NSRange] {
    var spans: [NSRange] = []
    for range in ranges.sorted(by: { $0.location < $1.location }) {
      guard let last = spans.last else {
        spans.append(range)
        continue
      }
      let lastEnd = NSMaxRange(last)
      if range.location <= lastEnd || (range.location <= text.length && text.substring(
        with: NSRange(location: lastEnd, length: range.location - lastEnd)
      ).trimmingCharacters(in: .whitespaces).isEmpty) {
        spans[spans.count - 1] = NSUnionRange(last, range)
      } else {
        spans.append(range)
      }
    }
    return spans
  }
}

struct PDFReviewRegion: Codable {
  let outline: [CGPoint]
  let bounds: CGRect
  let location: String
  let extent: String

  static func isClosed(_ points: [CGPoint], scale: CGFloat = 1) -> Bool {
    guard scale > 0 else { return false }
    let points = points.map { CGPoint(x: $0.x / scale, y: $0.y / scale) }
    guard points.count >= 5, let first = points.first, let last = points.last else { return false }
    let bounds = path(for: points).boundingBoxOfPath
    guard bounds.width >= 10, bounds.height >= 8 else { return false }
    let gap = hypot(first.x - last.x, first.y - last.y)
    guard gap <= min(26, max(8, hypot(bounds.width, bounds.height) * 0.13)) else { return false }
    let doubledArea = zip(points, points.dropFirst() + [first]).reduce(CGFloat.zero) { area, pair in
      area + pair.0.x * pair.1.y - pair.1.x * pair.0.y
    }
    return abs(doubledArea) >= bounds.width * bounds.height * 0.56
  }

  static func path(for points: [CGPoint], closed: Bool = true) -> CGPath {
    let path = CGMutablePath()
    if !points.isEmpty { path.addLines(between: points) }
    if closed { path.closeSubpath() }
    return path
  }

  init?(outline points: [CGPoint], page: PDFPage) {
    let pageBounds = page.bounds(for: .cropBox)
    let clipped = Self.path(for: points).intersection(CGPath(rect: pageBounds, transform: nil))
    let bounds = clipped.boundingBoxOfPath
    guard !clipped.isEmpty, bounds.width > 0, bounds.height > 0 else { return nil }
    let start = Self.upright(CGPoint(x: pageBounds.minX, y: pageBounds.minY), rotation: page.rotation)
    let end = Self.upright(CGPoint(x: pageBounds.maxX, y: pageBounds.maxY), rotation: page.rotation)
    let center = Self.upright(CGPoint(x: bounds.midX, y: bounds.midY), rotation: page.rotation)
    let width = abs(end.x - start.x)
    let height = abs(end.y - start.y)
    guard width > 0, height > 0 else { return nil }
    func percentages(_ point: CGPoint) -> (x: Int, y: Int) {
      let x = Int((100 * (point.x - min(start.x, end.x)) / width).rounded()).clamped(to: 0...100)
      let y = Int((100 * (point.y - min(start.y, end.y)) / height).rounded()).clamped(to: 0...100)
      return (x, y)
    }
    let (x, y) = percentages(center)
    let a = percentages(Self.upright(CGPoint(x: bounds.minX, y: bounds.minY), rotation: page.rotation))
    let b = percentages(Self.upright(CGPoint(x: bounds.maxX, y: bounds.maxY), rotation: page.rotation))
    self.outline = points
    self.bounds = bounds
    self.location = "\(x)% from the left, \(y)% from the top"
    self.extent = "left \(min(a.x, b.x))–\(max(a.x, b.x))%, top \(min(a.y, b.y))–\(max(a.y, b.y))%"
  }

  func selections(on page: PDFPage) -> [PDFSelection] {
    let path = Self.path(for: outline)
    return (page.selection(for: bounds)?.selectionsByLine() ?? []).filter { line in
      let rect = line.bounds(for: page)
      return path.contains(CGPoint(x: rect.midX, y: rect.midY))
    }
  }

  static func upright(_ point: CGPoint, rotation: Int) -> CGPoint {
    switch (rotation % 360 + 360) % 360 {
    case 90: CGPoint(x: point.y, y: point.x)
    case 180: CGPoint(x: -point.x, y: point.y)
    case 270: CGPoint(x: -point.y, y: -point.x)
    default: CGPoint(x: point.x, y: -point.y)
    }
  }
}

private extension Int {
  func clamped(to range: ClosedRange<Int>) -> Int { Swift.min(range.upperBound, Swift.max(range.lowerBound, self)) }
}

@MainActor
final class PDFReviewModel: ObservableObject {
  @Published private(set) var document: PDFDocument?
  @Published private(set) var documentURL: URL?
  @Published private(set) var selection: PDFReviewPassage?
  @Published private(set) var draft: PDFReviewComment?
  @Published private(set) var comments: [PDFReviewComment] = []
  @Published private(set) var pendingAgentMarks: [PDFReviewComment] = []
  @Published private(set) var isTranscribing = false
  @Published private(set) var errorMessage: String?
  @Published private(set) var storageMessage: String?
  @Published private(set) var markHint: String?
  @Published private(set) var tool: PDFReviewTool = .circle
  @Published private(set) var sourceReference = ""
  @Published private(set) var sourceMap = PDFReviewSourceMapState.missing
  @Published private(set) var projectFolder: URL?
  @Published private(set) var revision: String?
  @Published private(set) var canUndo = false
  @Published private(set) var jump: PDFReviewJump?
  @Published private(set) var focusedCommentID: UUID?
  @Published private(set) var tutorSession: PDFTutorSession?
  @Published private(set) var isRunningAssistant = false
  @Published private(set) var assistantMessage: String?
  @Published private(set) var reanchor: PDFReviewReanchor?

  private let recognition: RecognitionService
  private let store: PDFReviewStore?
  private let assistant: any PDFReviewAssisting
  private var anchorTool: PDFReviewTool = .circle
  private var undoStack: [PDFReviewSnapshot] = []
  private var generation: UUID?
  private var hasUnsavedChanges = false
  private var recognitionRequestID: UUID?
  private var importedAgentMarkIDs: Set<UUID> = []
  private var assistantRequestID: UUID?
  private var cancelAssistantRequest: (() -> Void)?

  var isTutorOpen: Bool { draft?.tutorSessionID != nil }

  var skillPassage: PDFReviewPassage? {
    if let draft { return draft.passage }
    if tool == .select, let selection { return selection }
    return comments.first { $0.id == focusedCommentID && !$0.hasUnresolvedTarget(in: revision) }?.passage
  }

  var hasSkillPassage: Bool { skillPassage?.quote.isEmpty == false }

  var availableTools: [PDFReviewTool] {
    if reanchor != nil { return [.circle, .highlight, .arrow, .select] }
    if isTutorOpen { return [.write, .erase] }
    if draft != nil { return [.circle, .highlight, .arrow, .write, .erase] }
    return [.circle, .highlight, .arrow, .select, .write, .erase]
  }

  init(recognition: RecognitionService, store: PDFReviewStore? = nil,
       assistant: any PDFReviewAssisting = PDFReviewAssistant()) {
    self.recognition = recognition
    self.store = store
    self.assistant = assistant
  }

  func open(_ url: URL, carryingFeedback: Bool = false) {
    do { try open(url, carryingFeedback: carryingFeedback, reply: nil) }
    catch { errorMessage = error.localizedDescription }
  }

  @discardableResult
  func openReturnedRevision(_ url: URL) throws -> Int {
    try open(url, carryingFeedback: true, reply: PDFReviewExchange.readReplyBesidePDF(url))
  }

  @discardableResult
  private func open(_ url: URL, carryingFeedback: Bool, reply: PDFReviewAgentReport?) throws -> Int {
    if hasUnsavedChanges { persist() }
    guard !hasUnsavedChanges else { throw PDFReviewExchangeError.unsavedReview }
    guard let bytes = try? Data(contentsOf: url), let opened = PDFDocument(data: bytes) else {
      throw PDFReviewExchangeError.unreadablePDF
    }
    guard !opened.isLocked else { throw PDFReviewExchangeError.lockedPDF }
    guard opened.pageCount > 0 else { throw PDFReviewExchangeError.emptyPDF }
    let fingerprint = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    if let reply, (reply.resultPDFSHA256 ?? reply.reviewedPDFSHA256) != fingerprint {
      throw PDFReviewExchangeError.wrongRevision
    }
    let recovered = try store?.load(revision: fingerprint)
    let saved = recovered?.snapshot ?? PDFReviewSnapshot()
    let savedIDs = Set(saved.comments.map(\.id))
    let inheritedFolder = carryingFeedback ? projectFolder : nil
    let additions: [PDFReviewComment]
    if carryingFeedback, let revision, revision != fingerprint {
      additions = comments.filter { !savedIDs.contains($0.id) }.map {
        reattach($0, in: opened, revision: fingerprint, from: revision)
      }
    } else {
      additions = []
    }
    let updates = try reply.map { try agentReportUpdates($0, revision: fingerprint, comments: saved.comments + additions) } ?? []

    cancelAssistant()
    invalidateRecognition()
    documentURL = url
    document = opened
    revision = fingerprint
    sourceMap = PDFReviewSourceMapState.load(beside: url, revision: fingerprint, document: opened)
    generation = recovered?.generation
    selection = nil
    jump = nil
    focusedCommentID = nil
    reanchor = nil
    undoStack = []
    canUndo = false
    clearError()
    markHint = nil
    restore(saved)
    projectFolder = saved.projectFolder ?? inheritedFolder
    if !additions.isEmpty || !updates.isEmpty {
      mutate {
        comments += additions
        applyAgentUpdates(updates, reviewedRevision: reply?.reviewedPDFSHA256)
      }
    } else if projectFolder != saved.projectFolder {
      persist()
    }
    if carryingFeedback { focusFirstReviewItem() }
    return updates.count
  }

  func chooseTool(_ tool: PDFReviewTool) {
    guard !isTranscribing, !isRunningAssistant, availableTools.contains(tool) else { return }
    self.tool = tool
    markHint = nil
    if draft != nil { persist() }
  }

  func select(_ pdfSelection: PDFSelection?, in document: PDFDocument) {
    guard document === self.document, let revision else { return }
    let anchors = pdfSelection?.pages.compactMap { page -> PDFReviewAnchor? in
      let selections = (0..<(pdfSelection?.numberOfTextRanges(on: page) ?? 0)).compactMap { index in
        pdfSelection.map { $0.range(at: index, on: page) }.flatMap { page.selection(for: $0) }
      }
      guard !selections.isEmpty else { return nil }
      return PDFReviewAnchor(revision: revision, pageNumber: document.index(for: page) + 1,
                             page: page, selections: selections, method: .selection)
    } ?? []
    selection = anchors.isEmpty ? nil : PDFReviewPassage(anchors: anchors)
  }

  func startComment() {
    guard !isRunningAssistant, draft == nil, reanchor == nil, let selection else { return }
    mutate { startDraft(PDFReviewComment(passage: selection)) }
  }

  func jumpToAnchor(commentID: UUID, index: Int) {
    guard let comment = comments.first(where: { $0.id == commentID }),
      comment.passage.anchors.indices.contains(index) else { return }
    focusedCommentID = commentID
    jumpTo(comment.passage.anchors[index])
  }

  func jumpToAgentMark(_ id: UUID) {
    guard let anchor = pendingAgentMarks.first(where: { $0.id == id })?.passage.anchors.first else { return }
    focusedCommentID = id
    jumpTo(anchor)
  }

  func reviewQueue(matching query: String = "") -> PDFReviewQueue {
    let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
    func matches(_ comment: PDFReviewComment) -> Bool {
      terms.allSatisfy { comment.text.localizedStandardContains($0) }
    }
    var queue = PDFReviewQueue(suggestions: pendingAgentMarks.filter(matches))
    for comment in comments where matches(comment) {
      let state = comment.reviewState(in: revision)
      if comment.hasUnresolvedTarget(in: revision) || (state != .verified &&
        (comment.agentReply != nil || comment.hasVerification)) {
        queue.needsReview.append(comment)
      } else {
        queue.otherFeedback.append(comment)
      }
    }
    return queue
  }

  func focusComment(_ id: UUID) {
    if let comment = comments.first(where: { $0.id == id }) {
      focusedCommentID = id
      if let anchor = comment.passage.anchors.first(where: { $0.revision == revision }) { jumpTo(anchor) }
    } else {
      jumpToAgentMark(id)
    }
  }

  private func focusFirstReviewItem() {
    if let id = reviewQueue().attentionIDs.first { focusComment(id) }
  }

  private func jumpTo(_ anchor: PDFReviewAnchor) {
    guard anchor.revision == revision else { return }
    let rect = anchor.region?.bounds ?? anchor.rectangles.reduce(CGRect.null) { $0.union($1) }
    jump = PDFReviewJump(page: anchor.page, bounds: rect.isNull || rect.isEmpty ? nil : rect)
  }

  func beginReanchoring(commentID: UUID, index: Int) {
    guard !isRunningAssistant, draft == nil, reanchor == nil,
      let comment = comments.first(where: { $0.id == commentID }),
      comment.passage.anchors.indices.contains(index),
      comment.passage.anchors[index].revision != revision else { return }
    reanchor = PDFReviewReanchor(commentID: commentID, anchorIndex: index, previousTool: tool)
    tool = .select
    selection = nil
    markHint = nil
  }

  func cancelReanchoring() {
    guard let reanchor else { return }
    self.reanchor = nil
    tool = reanchor.previousTool
    selection = nil
    markHint = nil
  }

  func useSelectionForReanchor() {
    guard reanchor != nil, let selection else { return }
    acceptAnchors(selection)
  }

  private func acceptAnchors(_ passage: PDFReviewPassage) {
    guard let reanchor else {
      mutate {
        if let draft {
          let explicit = draft.passage.anchors.filter { $0.method != .nearbyText }
          self.draft?.passage = PDFReviewPassage(anchors: (explicit + passage.anchors).sorted { $0.page < $1.page })
          tool = .write
          markHint = nil
        } else {
          startDraft(PDFReviewComment(passage: passage))
        }
      }
      return
    }
    guard let index = comments.firstIndex(where: { $0.id == reanchor.commentID }),
      comments[index].passage.anchors.indices.contains(reanchor.anchorIndex) else { return }
    cancelReanchoring()
    mutate {
      var anchors = comments[index].passage.anchors
      anchors.replaceSubrange(reanchor.anchorIndex...reanchor.anchorIndex, with: passage.anchors)
      comments[index].passage = PDFReviewPassage(anchors: anchors)
    }
    jumpToAnchor(commentID: reanchor.commentID, index: reanchor.anchorIndex)
  }

  func addStroke(_ stroke: InkStroke, to page: PDFPage, tool: PDFReviewTool, draftID: UUID?) {
    guard let document, page.document === document else { return }
    let index = document.index(for: page)
    guard (0..<document.pageCount).contains(index) else { return }
    let closed = tool == .circle && PDFReviewRegion.isClosed(stroke.points.map(\.position))
    addGesture([PDFReviewPageStroke(page: index + 1, stroke: stroke)], closed: closed, tool: tool, draftID: draftID)
  }

  func addGesture(_ strokes: [PDFReviewPageStroke], closed: Bool, tool: PDFReviewTool, draftID: UUID?) {
    guard let document, let revision, !isTranscribing, !isRunningAssistant,
      !(isTutorOpen && tutorSession?.current.phase == .complete), draft?.id == draftID, self.tool == tool else { return }
    switch tool {
    case .select:
      return
    case .write:
      let writing = strokes.filter { $0.stroke.points.count > 1 }
      guard !writing.isEmpty else { return }
      mutate {
        if draft == nil { startDraft(PDFReviewComment(passage: PDFReviewPassage(anchors: []))) }
        draft?.ink += writing
        draft?.hasUnreadInk = true
        clearError()
      }
    case .circle:
      guard closed else {
        if strokes.contains(where: { $0.stroke.points.count > 2 }) {
          markHint = "Draw a loop or box around what you want to comment on."
        }
        return
      }
      let anchors = strokes.compactMap { item -> PDFReviewAnchor? in
        guard let page = document.page(at: item.page - 1),
          let region = PDFReviewRegion(outline: item.stroke.points.map(\.position), page: page) else { return nil }
        return PDFReviewAnchor(revision: revision, pageNumber: item.page, page: page,
                               selections: region.selections(on: page), region: region, method: .circle)
      }
      guard !anchors.isEmpty else { return }
      acceptAnchors(PDFReviewPassage(anchors: anchors))
    case .highlight:
      var anchors = draft?.passage.anchors.filter { $0.method != .nearbyText } ?? []
      var foundText = false
      for item in strokes {
        guard let page = document.page(at: item.page - 1) else { continue }
        let previous = anchors.first { $0.page == item.page && $0.highlight != nil }
        guard let highlight = PDFReviewHighlight(stroke: item.stroke, on: page, extending: previous?.highlight) else { continue }
        foundText = true
        anchors.removeAll { $0.page == item.page && $0.highlight != nil }
        var anchor = PDFReviewAnchor(revision: revision, pageNumber: item.page, page: page,
                                     selections: highlight.selections(on: page), highlight: highlight, method: .highlight)
        anchor.arrows = previous?.arrows
        anchors.append(anchor)
      }
      guard foundText else {
        markHint = "Drag over selectable text to highlight it."
        return
      }
      let passage = PDFReviewPassage(anchors: anchors.sorted { $0.page < $1.page })
      if draft != nil {
        mutate {
          draft?.passage = passage
          markHint = nil
        }
      } else {
        acceptAnchors(passage)
      }
    case .arrow:
      addArrow(strokes, in: document, revision: revision)
    case .erase:
      erase(strokes, revision: revision)
    }
  }

  private func addArrow(_ strokes: [PDFReviewPageStroke], in document: PDFDocument, revision: String) {
    guard strokes.count == 1, let item = strokes.first, let page = document.page(at: item.page - 1),
      let tail = item.stroke.points.first?.position, let tip = item.stroke.points.last?.position,
      page.bounds(for: .cropBox).contains(tail), page.bounds(for: .cropBox).contains(tip),
      let arrow = PDFReviewArrow(tail: tail, tip: tip) else {
      markHint = "Drag from the note to its target on the same page."
      return
    }
    if let draft {
      var anchors = draft.passage.anchors
      let matches = anchors.indices.filter {
        anchors[$0].page == item.page && anchors[$0].revision == revision
          && anchors[$0].method != .nearbyText && anchors[$0].acceptsArrowTip(tip)
      }
      guard matches.count <= 1 else {
        markHint = "The arrow points to more than one mark. Move the tip to a single target."
        return
      }
      if let index = matches.first {
        anchors[index].arrows = (anchors[index].arrows ?? []) + [arrow]
        mutate {
          self.draft?.passage = PDFReviewPassage(anchors: anchors)
          tool = .write
          markHint = nil
        }
        return
      }
    }
    let target = PDFReviewTextTarget.atArrowTip(tip, on: page)
    var anchor = PDFReviewAnchor(revision: revision, pageNumber: item.page, page: page,
                                 selections: target.map { [$0] } ?? [], method: .arrow)
    if anchor.rectangles.isEmpty {
      let tipBounds = CGRect(x: tip.x - 6, y: tip.y - 6, width: 12, height: 12)
      anchor.rectangles = [tipBounds.intersection(page.bounds(for: .cropBox))]
    }
    anchor.arrows = [arrow]
    acceptAnchors(PDFReviewPassage(anchors: [anchor]))
  }

  private func nearbyPassage(for note: PDFReviewComment) -> PDFReviewPassage? {
    guard note.passage.anchors.isEmpty, let document, let revision else { return nil }
    let byPage = Dictionary(grouping: note.ink, by: \.page)
    guard !byPage.isEmpty else { return nil }
    var anchors: [PDFReviewAnchor] = []
    for number in byPage.keys.sorted() {
      let points = byPage[number, default: []].flatMap { $0.stroke.points.map(\.position) }
      guard points.count >= 2, let page = document.page(at: number - 1) else { return nil }
      let bounds = PDFReviewRegion.path(for: points, closed: false).boundingBoxOfPath.insetBy(dx: -0.5, dy: -0.5)
      guard let target = PDFReviewTextTarget.uniqueLine(near: bounds, on: page) else { return nil }
      let anchor = PDFReviewAnchor(revision: revision, pageNumber: number, page: page,
                                   selections: [target], method: .nearbyText)
      guard !anchor.quote.isEmpty else { return nil }
      anchors.append(anchor)
    }
    return PDFReviewPassage(anchors: anchors)
  }

  func linkNearbyText() {
    guard !isTranscribing, !isRunningAssistant, let draft, draft.passage.anchors.isEmpty else { return }
    guard let passage = nearbyPassage(for: draft) else {
      markHint = "Choose Circle, Highlight, or Arrow to link the note to a specific target."
      return
    }
    mutate {
      self.draft?.passage = passage
      markHint = nil
    }
  }

  private func startDraft(_ comment: PDFReviewComment) {
    clearError()
    markHint = nil
    anchorTool = tool
    draft = comment
    tool = .write
  }

  func clearInk() {
    guard !isTranscribing, !isRunningAssistant, draft?.ink.isEmpty == false else { return }
    mutate {
      draft?.ink.removeAll()
      draft?.hasUnreadInk = false
      clearError()
    }
  }

  func updateCommentText(_ text: String) {
    guard !isTranscribing, !isRunningAssistant else { return }
    draft?.text = text
    draft?.hasUnreadInk = false
    persist()
  }

  func updateSourceReference(_ text: String) {
    sourceReference = text
    persist()
  }

  func rememberProjectFolder(_ folder: URL) {
    projectFolder = folder
    persist()
  }

  func reloadSourceMap() {
    guard let documentURL, let revision, let document else { return }
    sourceMap = PDFReviewSourceMapState.load(beside: documentURL, revision: revision, document: document)
  }

  var canStartTutor: Bool {
    hasSkillPassage && tutorSession == nil && reanchor == nil && !isTranscribing && !isRunningAssistant
      && (draft.map { $0.ink.isEmpty && $0.text.isEmpty } ?? true)
  }

  func startTutor(connection: PDFReviewAssistantConnection) async {
    guard canStartTutor, let passage = skillPassage else { return }
    let quote = String(passage.quote.prefix(12_000))
    let assistant = self.assistant
    await runAssistant {
      try await assistant.tutor(passage: quote, answered: [], connection: connection)
    } apply: { reply in
      let session = PDFTutorSession(passage: passage, current: reply)
      mutate {
        tutorSession = session
        dismissDraft()
        startDraft(PDFReviewComment(passage: passage, tutorSessionID: session.id))
      }
    }
  }

  func submitTutorAnswer(connection: PDFReviewAssistantConnection) async {
    guard isTutorOpen, let tutorSession, tutorSession.current.question != nil,
      let draft, draft.canSave, !isTranscribing, Self.isValidAgentMarkText(draft.text) else { return }
    let quote = String(tutorSession.passage.quote.prefix(12_000))
    let answers = tutorSession.answered + [PDFTutorExchange(reply: tutorSession.current,
      answer: draft.text.trimmingCharacters(in: .whitespacesAndNewlines))]
    let assistant = self.assistant
    await runAssistant {
      try await assistant.tutor(passage: quote, answered: answers, connection: connection)
    } apply: { reply in
      mutate {
        self.tutorSession?.answered = answers
        self.tutorSession?.current = reply
        self.draft = PDFReviewComment(passage: tutorSession.passage, tutorSessionID: tutorSession.id)
        clearError()
      }
    }
  }

  func resumeTutor() {
    guard let session = tutorSession, draft == nil, reanchor == nil, !isRunningAssistant else { return }
    mutate {
      startDraft(session.pausedDraft ?? PDFReviewComment(passage: session.passage, tutorSessionID: session.id))
      tutorSession?.pausedDraft = nil
    }
    if let anchor = session.passage.anchors.first { jumpTo(anchor) }
  }

  func pauseTutor() {
    guard isTutorOpen else { return }
    cancelAssistant()
    mutate {
      tutorSession?.pausedDraft = draft
      dismissDraft()
    }
  }

  func discardTutor() {
    guard tutorSession != nil, !isRunningAssistant else { return }
    mutate {
      if isTutorOpen { dismissDraft() }
      tutorSession = nil
    }
  }

  func runReaderAction(_ action: PDFReaderAction, audience: String, connection: PDFReviewAssistantConnection) async {
    guard !isTutorOpen, reanchor == nil, !isTranscribing, let passage = skillPassage,
      !passage.quote.isEmpty else { return }
    let quote = String(passage.quote.prefix(12_000))
    let selectedNote = draft ?? (tool == .select && selection != nil ? nil : comments.first { $0.id == focusedCommentID })
    let note = selectedNote.flatMap { $0.canSave ? String($0.text.prefix(4_000)) : nil } ?? ""
    let audience = String(audience.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
    let assistant = self.assistant
    await runAssistant {
      try await assistant.read(action, passage: quote, note: note,
                               audience: audience.isEmpty ? "A first-time reader" : audience, connection: connection)
    } apply: { questions in
      guard !questions.isEmpty else {
        assistantMessage = "\(action.title) returned no questions for this passage."
        return
      }
      let proposals = questions.map { PDFReviewComment(passage: passage, agentInk: [], text: $0) }
      mutate { pendingAgentMarks += proposals }
      if let first = proposals.first { jumpToAgentMark(first.id) }
    }
  }

  func cancelAssistant() {
    cancelAssistantRequest?()
    cancelAssistantRequest = nil
    assistantRequestID = nil
    isRunningAssistant = false
    assistantMessage = nil
  }

  private func runAssistant<Value: Sendable>(_ request: @escaping @Sendable () async throws -> Value,
                                             apply: (Value) -> Void) async {
    guard !isRunningAssistant, !Task.isCancelled else { return }
    assistantMessage = nil
    isRunningAssistant = true
    let id = UUID()
    assistantRequestID = id
    let task = Task { try await request() }
    cancelAssistantRequest = { task.cancel() }
    defer {
      if assistantRequestID == id {
        isRunningAssistant = false
        assistantRequestID = nil
        cancelAssistantRequest = nil
      }
    }
    do {
      let result = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
      guard assistantRequestID == id, !Task.isCancelled else { return }
      apply(result)
    } catch {
      guard assistantRequestID == id, !Task.isCancelled, !task.isCancelled else { return }
      assistantMessage = (error as? PDFReviewAssistantError ?? .unavailable).localizedDescription
    }
  }

  func transcribe(
    language: RecognitionLanguage, secondaryLanguage: RecognitionLanguage? = nil, style: InkStyle
  ) async {
    guard let draft, let document, !isTranscribing, !isRunningAssistant else { return }
    let groups = Dictionary(grouping: draft.ink, by: \.page)
    guard !groups.isEmpty else {
      errorMessage = "Write a comment on the page before transcribing."
      return
    }
    let requestID = UUID()
    clearError()
    recognitionRequestID = requestID
    isTranscribing = true
    defer {
      if recognitionRequestID == requestID { invalidateRecognition() }
    }
    do {
      var paragraphs: [String] = []
      for pageNumber in groups.keys.sorted() {
        guard let page = document.page(at: pageNumber - 1),
          let image = Self.noteImage(strokes: (groups[pageNumber] ?? []).map(\.stroke),
                                     rotation: page.rotation, style: style)
        else { throw RecognitionError.invalidImage }
        do {
          let recognized = try await recognition.recognizeWithVision(
            RecognitionRequest(imageData: image, language: language, secondaryLanguage: secondaryLanguage)
          )
          try Task.checkCancellation()
          guard recognitionRequestID == requestID else { return }
          guard !recognized.text.isEmpty else { throw RecognitionError.noText }
          paragraphs.append(recognized.text)
        } catch let error as RecognitionError where groups.count > 1 {
          throw RecognitionError.failed("Page \(pageNumber): \(error.localizedDescription)")
        }
      }
      mutate {
        self.draft?.text = paragraphs.joined(separator: "\n\n")
        self.draft?.hasUnreadInk = false
        if let passage = nearbyPassage(for: draft) { self.draft?.passage = passage }
      }
    } catch is CancellationError {
      return
    } catch {
      guard recognitionRequestID == requestID else { return }
      errorMessage = error.localizedDescription
    }
  }

  private static func noteImage(strokes: [InkStroke], rotation: Int, style: InkStyle) -> Data? {
    let upright = strokes.map { stroke in
      InkStroke(points: stroke.points.map { point in
        let position = PDFReviewRegion.upright(CGPoint(x: point.x, y: point.y), rotation: rotation)
        return InkPoint(x: position.x, y: position.y, pressure: point.pressure,
                        timestamp: point.timestamp, inputSource: point.inputSource)
      })
    }
    let points = upright.flatMap(\.points)
    guard let left = points.map(\.x).min(), let right = points.map(\.x).max(),
      let top = points.map(\.y).min(), let bottom = points.map(\.y).max() else { return nil }
    let padding: CGFloat = 14
    let cropped = upright.map { stroke in
      InkStroke(points: stroke.points.map { point in
        var point = point
        point.x += padding - left
        point.y += padding - top
        return point
      })
    }
    return CaptureSession.renderedImageData(
      strokes: cropped, canvasSize: CGSize(width: right - left + padding * 2, height: bottom - top + padding * 2),
      style: style
    )
  }

  func saveComment() {
    guard var comment = draft, comment.canSave, !isTranscribing, !isRunningAssistant, !isTutorOpen else { return }
    comment.text = comment.text.trimmingCharacters(in: .whitespacesAndNewlines)
    mutate {
      comments.append(comment)
      dismissDraft()
    }
  }

  func cancelComment() {
    guard draft != nil, !isRunningAssistant, !isTutorOpen else { return }
    mutate { dismissDraft() }
  }

  private func dismissDraft() {
    if draft != nil { tool = anchorTool }
    draft = nil
    invalidateRecognition()
    markHint = nil
    clearError()
  }

  func removeComment(_ comment: PDFReviewComment) {
    guard comments.contains(where: { $0.id == comment.id }) else { return }
    if reanchor?.commentID == comment.id { cancelReanchoring() }
    mutate { comments.removeAll { $0.id == comment.id } }
  }

  func clearError() {
    errorMessage = nil
  }

  func undo() {
    guard !isTranscribing, !isRunningAssistant, let previous = undoStack.popLast() else { return }
    cancelReanchoring()
    let currentSource = sourceReference
    let currentProjectFolder = projectFolder
    restore(previous)
    sourceReference = currentSource
    projectFolder = currentProjectFolder
    markHint = nil
    clearError()
    canUndo = !undoStack.isEmpty
    persist()
  }

  private func mutate(_ action: () -> Void) {
    undoStack.append(snapshot)
    if undoStack.count > 40 { undoStack.removeFirst() }
    canUndo = true
    action()
    persist()
  }

  private var snapshot: PDFReviewSnapshot {
    PDFReviewSnapshot(draft: draft, comments: comments, anchorTool: anchorTool, tool: tool,
                      sourceReference: sourceReference, projectFolder: projectFolder, pendingAgentMarks: pendingAgentMarks,
                      importedAgentMarkIDs: importedAgentMarkIDs, tutorSession: tutorSession)
  }

  private func restore(_ snapshot: PDFReviewSnapshot) {
    draft = snapshot.draft
    comments = snapshot.comments
    pendingAgentMarks = snapshot.pendingAgentMarks ?? []
    importedAgentMarkIDs = snapshot.importedAgentMarkIDs ?? []
    anchorTool = snapshot.anchorTool
    tool = snapshot.tool
    sourceReference = snapshot.sourceReference
    projectFolder = snapshot.projectFolder
    tutorSession = snapshot.tutorSession
  }

  func retrySaving() { persist() }

  func reloadSavedReview() {
    guard hasUnsavedChanges, let store, let revision else { return }
    do {
      let archive = try store.load(revision: revision)
      cancelAssistant()
      invalidateRecognition()
      restore(archive?.snapshot ?? PDFReviewSnapshot())
      reanchor = nil
      jump = nil
      focusedCommentID = nil
      generation = archive?.generation
      undoStack = []
      canUndo = false
      hasUnsavedChanges = false
      storageMessage = nil
      markHint = nil
      clearError()
    } catch {
      storageMessage = error.localizedDescription
    }
  }

  private func persist() {
    guard let store, let revision else { return }
    do {
      generation = try store.save(snapshot, revision: revision, replacing: generation)
      storageMessage = nil
      hasUnsavedChanges = false
    } catch {
      storageMessage = (error as? PDFReviewStorageError ?? .unavailable).localizedDescription
      hasUnsavedChanges = true
    }
  }

  func eraseLocalReviews() throws {
    try store?.erase()
    cancelAssistant()
    invalidateRecognition()
    restore(PDFReviewSnapshot())
    document = nil
    documentURL = nil
    revision = nil
    sourceMap = .missing
    selection = nil
    reanchor = nil
    jump = nil
    focusedCommentID = nil
    undoStack = []
    canUndo = false
    generation = nil
    hasUnsavedChanges = false
    storageMessage = nil
    markHint = nil
    clearError()
  }

  private func invalidateRecognition() {
    recognitionRequestID = nil
    isTranscribing = false
  }

  private func erase(_ strokes: [PDFReviewPageStroke], revision: String) {
    let masks = strokes.compactMap { item -> (Int, CGPath)? in
      let points = item.stroke.points.map(\.position)
      guard let first = points.first else { return nil }
      let path = points.count == 1
        ? CGPath(ellipseIn: CGRect(x: first.x - 6, y: first.y - 6, width: 12, height: 12), transform: nil)
        : PDFReviewRegion.path(for: points, closed: false).copy(
          strokingWithWidth: 12, lineCap: .round, lineJoin: .round, miterLimit: 1)
      return (item.page, path)
    }
    guard !masks.isEmpty else { return }
    let items = comments + [draft].compactMap { $0 }
    var erasedComments = Set<UUID>()
    var erasedStrokes = Set<UUID>()
    for comment in items {
      for (page, mask) in masks {
        for anchor in comment.passage.anchors where comment.tutorSessionID == nil
          && anchor.page == page && anchor.revision == revision {
          if anchor.arrows?.contains(where: { arrow in
            arrow.paths.contains { points in
              mask.intersects(PDFReviewRegion.path(for: points, closed: false).copy(
                strokingWithWidth: 3, lineCap: .round, lineJoin: .round, miterLimit: 1))
            }
          }) == true { erasedComments.insert(comment.id) }
          if let region = anchor.region {
            let border = PDFReviewRegion.path(for: region.outline).copy(
              strokingWithWidth: 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
            if mask.intersects(border) { erasedComments.insert(comment.id) }
          } else if anchor.rectangles.contains(where: { mask.intersects(CGPath(rect: $0, transform: nil)) }) {
            erasedComments.insert(comment.id)
          }
        }
        for item in comment.ink where item.page == page {
          let border = PDFReviewRegion.path(for: item.stroke.points.map(\.position), closed: false).copy(
            strokingWithWidth: 4, lineCap: .round, lineJoin: .round, miterLimit: 1)
          if mask.intersects(border) { erasedStrokes.insert(item.stroke.id) }
        }
        if comment.passage.anchors.contains(where: { $0.page == page && $0.revision == revision }),
          let agentInk = comment.agentInk,
          agentInk.contains(where: { stroke in
            let border = PDFReviewRegion.path(for: stroke.map(\.position), closed: false).copy(
              strokingWithWidth: 4, lineCap: .round, lineJoin: .round, miterLimit: 1)
            return mask.intersects(border)
          }) {
          erasedComments.insert(comment.id)
        }
      }
    }
    guard !erasedComments.isEmpty || !erasedStrokes.isEmpty else { return }
    mutate {
      comments.removeAll { erasedComments.contains($0.id) }
      for index in comments.indices {
        comments[index].ink.removeAll { erasedStrokes.contains($0.stroke.id) }
      }
      if let draft, erasedComments.contains(draft.id) {
        dismissDraft()
        tool = .erase
      } else if let draft, draft.ink.contains(where: { erasedStrokes.contains($0.stroke.id) }) {
        self.draft?.ink.removeAll { erasedStrokes.contains($0.stroke.id) }
        self.draft?.hasUnreadInk = self.draft?.ink.isEmpty == false
      }
    }
  }

  private func reattach(_ source: PDFReviewComment, in document: PDFDocument, revision: String,
                        from previousRevision: String) -> PDFReviewComment {
    var comment = source
    comment.reviewerVerifiedRevision = source.verificationRevision
    comment.originalRevision = source.originalRevision ?? source.passage.anchors.first?.revision
    comment.carriedFromRevision = previousRevision
    comment.ink = []
    if comment.isAgentAuthored { comment.agentInk = [] }
    comment.passage = PDFReviewPassage(anchors: source.passage.anchors.flatMap { anchor in
      if anchor.revision == revision { return [anchor] }
      let matches = anchor.excerpts.compactMap { $0.locate(in: document) }
      guard !matches.isEmpty, matches.count == anchor.excerpts.count else { return [anchor] }
      let byPage = Dictionary(grouping: matches, by: \.page)
      return byPage.keys.sorted().compactMap { number in
        guard let page = document.page(at: number - 1) else { return nil }
        return PDFReviewAnchor(revision: revision, pageNumber: number, page: page,
                               selections: byPage[number]?.map(\.selection) ?? [], method: anchor.method)
      }
    })
    return comment
  }

  func feedbackText() -> String? {
    guard let feedback = makeFeedback(relativeTo: projectFolder) else { return nil }
    return feedbackText(for: feedback)
  }

  private func feedbackText(for feedback: PDFReviewExchange.Feedback) -> String {
    let revision = feedback.pdfSHA256
    var lines = ["# PDF review", "", "Document: \(feedback.document)", "PDF SHA-256: \(revision)"]
    if let reference = feedback.sourceReference { lines.append("Source: \(reference)") }
    for (index, pair) in zip(comments, feedback.comments).enumerated() {
      let (comment, exported) = pair
      lines.append(contentsOf: ["", "## \(index + 1). Feedback", "", "Annotation ID: \(comment.id.uuidString)"])
      if comment.isAgentAuthored { lines.append("Author: Agent") }
      if let original = comment.originalRevision {
        lines.append("Original review PDF SHA-256: \(original)")
      }
      let state = comment.reviewState(in: revision)
      if state != .open { lines.append("Status: \(state.title)") }
      if let verified = comment.verificationRevision, verified != revision {
        lines.append("Verified on previous PDF SHA-256: \(verified)")
      } else if comment.hasVerification && comment.verificationRevision == nil {
        lines.append("Previous verification needs recheck.")
      }
      if let note = comment.agentReply?.note, !note.isEmpty { lines.append("Agent note: \(note)") }
      for (anchor, target) in zip(comment.passage.anchors, exported.targets) {
        let label = anchor.revision == revision ? "Page \(anchor.page)"
          : "Unresolved target, page \(anchor.page) of PDF SHA-256 \(anchor.revision)"
        lines.append(contentsOf: ["", "### \(label)", ""])
        if let source = target.source {
          lines.append("Editable source: \(source.label)")
        } else if let status = target.sourceStatus {
          lines.append("Source link needs review: \(status.title)")
        }
        if let region = anchor.region { lines.append("Marked region: \(region.location) (\(region.extent))") }
        if anchor.method == .nearbyText { lines.append("Target linked from nearby handwriting.") }
        for arrow in anchor.arrows ?? [] {
          let coordinates = String(format: "%.1f, %.1f", arrow.tip.x, arrow.tip.y)
          lines.append("Arrow tip: (\(coordinates)) in PDF points from the lower-left.")
        }
        lines.append(contentsOf: anchor.quote.components(separatedBy: .newlines)
          .filter { !$0.isEmpty }.map { "> \($0)" })
      }
      lines.append(contentsOf: ["", comment.text])
    }
    return lines.joined(separator: "\n") + "\n"
  }

  func exportFeedback(to directory: URL) throws -> URL {
    guard let feedback = makeFeedback(relativeTo: directory) else { throw PDFReviewExchangeError.noFeedback }
    return try PDFReviewExchange.export(markdown: feedbackText(for: feedback), feedback: feedback, to: directory)
  }

  private func makeFeedback(relativeTo directory: URL?) -> PDFReviewExchange.Feedback? {
    guard let documentURL, let revision, !comments.isEmpty else { return nil }
    reloadSourceMap()
    var resolver = PDFReviewSourceResolver(state: sourceMap, project: directory ?? documentURL.deletingLastPathComponent())
    let reference = sourceReference.trimmingCharacters(in: .whitespacesAndNewlines)
    return PDFReviewExchange.Feedback(
      document: documentURL.lastPathComponent, pdfSHA256: revision, sourceReference: reference.isEmpty ? nil : reference,
      comments: comments.map { comment in
        PDFReviewExchange.Comment(annotationID: comment.id, instruction: comment.text,
          author: comment.isAgentAuthored ? "agent" : nil, state: comment.reviewState(in: revision),
          verifiedPDFSHA256: comment.verificationRevision,
          agentNote: comment.agentReply?.note,
          targets: comment.passage.anchors.map { anchor in
            let rects = anchor.region.map { [$0.bounds] } ?? anchor.rectangles
            let (status, source) = resolver.resolve(anchor)
            return PDFReviewExchange.Target(pdfSHA256: anchor.revision, page: anchor.page,
              resolved: anchor.revision == revision, quote: anchor.quote, region: anchor.region?.extent,
              method: anchor.method,
              arrowTipsInPDFPoints: anchor.arrows?.map { PDFReviewAgentInkPoint(x: $0.tip.x, y: $0.tip.y) },
              boundsInPDFPoints: rects.filter { !$0.isNull && !$0.isInfinite && !$0.isEmpty }
                .map(PDFReviewExchange.Bounds.init), sourceStatus: status, source: source)
          })
      })
  }

  @discardableResult
  func importAgentMarks(_ batch: PDFReviewAgentProposals) throws -> Int {
    let ids = Set(batch.proposals.map(\.annotationID))
    guard batch.version == PDFReviewExchange.version, (1...100).contains(batch.proposals.count),
      ids.count == batch.proposals.count else { throw PDFReviewExchangeError.invalidProposals }
    guard let document, let revision, batch.pdfSHA256 == revision else {
      throw PDFReviewExchangeError.wrongProposalRevision
    }
    let existing = Dictionary(uniqueKeysWithValues: comments.map { ($0.id, $0.isAgentAuthored) })
    var incoming: [PDFReviewComment] = []
    for item in batch.proposals {
      let id = item.annotationID
      guard existing[id] != false else { throw PDFReviewExchangeError.invalidProposal(id) }
      if importedAgentMarkIDs.contains(id) || existing[id] == true { continue }
      let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
      let strokes = item.strokes ?? []
      let bounds = item.target
      guard Self.isValidAgentMarkText(text), (1...document.pageCount).contains(item.page),
        let page = document.page(at: item.page - 1),
        [bounds.x, bounds.y, bounds.width, bounds.height].allSatisfy(\.isFinite),
        bounds.width > 0, bounds.height > 0 else { throw PDFReviewExchangeError.invalidProposal(id) }
      let crop = page.bounds(for: .cropBox)
      let rect = bounds.rectangle
      let outline = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                     CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
      guard crop.contains(rect), let region = PDFReviewRegion(outline: outline, page: page),
        strokes.reduce(0, { $0 + $1.count }) <= 4_096,
        strokes.allSatisfy({ stroke in
          stroke.count >= 2 && stroke.allSatisfy { point in
            (crop.minX...crop.maxX).contains(point.x) && (crop.minY...crop.maxY).contains(point.y)
          }
        }) else { throw PDFReviewExchangeError.invalidProposal(id) }
      let anchor = PDFReviewAnchor(revision: revision, pageNumber: item.page, page: page,
                                   selections: page.selection(for: rect).map { [$0] } ?? [], region: region, method: .agentRegion)
      incoming.append(PDFReviewComment(id: id, passage: PDFReviewPassage(anchors: [anchor]),
                                       agentInk: strokes, text: text))
    }
    if !incoming.isEmpty {
      mutate {
        pendingAgentMarks += incoming
        importedAgentMarkIDs.formUnion(incoming.map(\.id))
      }
      jumpToAgentMark(incoming[0].id)
    }
    return incoming.count
  }

  func acceptAgentMark(_ id: UUID, text: String) {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard Self.isValidAgentMarkText(text),
      let index = pendingAgentMarks.firstIndex(where: { $0.id == id }) else { return }
    mutate {
      var comment = pendingAgentMarks.remove(at: index)
      if comment.text != text { comment.agentInk = [] }
      comment.text = text
      comments.append(comment)
    }
    jumpToAnchor(commentID: id, index: 0)
  }

  func dismissAgentMark(_ id: UUID) {
    guard let index = pendingAgentMarks.firstIndex(where: { $0.id == id }) else { return }
    mutate { pendingAgentMarks.remove(at: index) }
  }

  static func isValidAgentMarkText(_ rawText: String) -> Bool {
    let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    return !text.isEmpty && text.utf8.count <= 8_000
  }

  @discardableResult
  func applyAgentReport(_ report: PDFReviewAgentReport) throws -> Int {
    guard let revision else { throw PDFReviewExchangeError.wrongRevision }
    let updates = try agentReportUpdates(report, revision: revision, comments: comments)
    if !updates.isEmpty {
      mutate { applyAgentUpdates(updates, reviewedRevision: report.reviewedPDFSHA256) }
      focusFirstReviewItem()
    }
    return updates.count
  }

  private func agentReportUpdates(_ report: PDFReviewAgentReport, revision: String, comments: [PDFReviewComment])
    throws -> [(index: Int, reply: PDFReviewAgentUpdate)] {
    guard report.version == PDFReviewExchange.version, !report.updates.isEmpty,
      Set(report.updates.map(\.annotationID)).count == report.updates.count else {
      throw PDFReviewExchangeError.invalidReport
    }
    guard report.resultPDFSHA256 == nil || report.resultPDFSHA256 == revision else {
      throw PDFReviewExchangeError.wrongRevision
    }
    let indices = Dictionary(uniqueKeysWithValues: comments.enumerated().map { ($0.element.id, $0.offset) })
    var updates: [(index: Int, reply: PDFReviewAgentUpdate)] = []
    for reply in report.updates {
      guard let index = indices[reply.annotationID] else { throw PDFReviewExchangeError.unknownAnnotation }
      let comment = comments[index]
      guard report.reviewedPDFSHA256 == revision || report.reviewedPDFSHA256 == comment.carriedFromRevision else {
        throw PDFReviewExchangeError.wrongRevision
      }
      if comment.reviewState(in: revision) == .verified { continue }
      if comment.agentReplyRevision == revision, report.reviewedPDFSHA256 != revision { continue }
      if comment.agentReply == reply && comment.agentReplyRevision == report.reviewedPDFSHA256 { continue }
      updates.append((index, reply))
    }
    return updates
  }

  private func applyAgentUpdates(_ updates: [(index: Int, reply: PDFReviewAgentUpdate)], reviewedRevision: String?) {
    for (index, reply) in updates {
      comments[index].agentReply = reply
      comments[index].agentReplyRevision = reviewedRevision
    }
  }

  func verifyComment(_ id: UUID) {
    guard let revision, let index = comments.firstIndex(where: { $0.id == id }),
      comments[index].reviewState(in: revision) != .verified,
      !comments[index].hasUnresolvedTarget(in: revision) else { return }
    mutate {
      comments[index].reviewerVerified = nil
      comments[index].reviewerVerifiedRevision = revision
    }
  }

  func reopenComment(_ id: UUID) {
    guard let index = comments.firstIndex(where: { $0.id == id }),
      comments[index].reviewState(in: revision) != .open || comments[index].hasVerification else { return }
    mutate {
      comments[index].reviewerVerified = nil
      comments[index].reviewerVerifiedRevision = nil
      comments[index].agentReply = nil
      comments[index].agentReplyRevision = nil
    }
  }
}
