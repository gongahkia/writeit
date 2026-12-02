import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct PDFReviewView: View {
  static let windowID = "pdf-review"

  @ObservedObject var review: PDFReviewModel
  @ObservedObject var preferences: Preferences
  @State private var copyMessage: String?
  @State private var exportedReview: URL?
  @State private var exchangeError: String?
  @State private var importMessage: String?
  @State private var facingPages = false
  @State private var confirmsReload = false

  var body: some View {
    Group {
      if let document = review.document {
        HSplitView {
          ReviewPDFSurface(document: document, review: review, style: preferences.inkStyle, facingPages: facingPages)
          .id(ObjectIdentifier(document))
          .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)

          sidebar
            .frame(minWidth: 320, idealWidth: 360, maxWidth: 480, maxHeight: .infinity)
        }
      } else {
        ContentUnavailableView {
          Label("Open a PDF to review", systemImage: "doc.text")
        } description: {
          Text("Circle or highlight something, then write your feedback beside it.")
        } actions: {
          Button("Open PDF…", action: choosePDF)
            .buttonStyle(.borderedProminent)
        }
      }
    }
    .navigationSubtitle(review.documentURL?.lastPathComponent ?? "")
    .confirmationDialog("Reload the saved review?", isPresented: $confirmsReload, titleVisibility: .visible) {
      Button("Reload Saved Review", role: .destructive, action: review.reloadSavedReview)
    } message: {
      Text("Unsaved changes in this window will be discarded.")
    }
    .toolbar {
      if review.document != nil {
        Picker("PDF tool", selection: Binding(get: { review.tool }, set: { review.chooseTool($0) })) {
          ForEach(review.availableTools) { tool in
            Text(tool.rawValue.capitalized).tag(tool)
          }
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .disabled(review.isTranscribing)

        Button("Undo", systemImage: "arrow.uturn.backward", action: review.undo)
          .disabled(!review.canUndo || review.isTranscribing)
          .help("Undo the last ink or annotation change")

        Toggle(isOn: $facingPages) { Label("Facing Pages", systemImage: "book") }
          .toggleStyle(.button)
          .help("Show pages side by side")

        Menu {
          Button("Open PDF…", action: choosePDF)
          Button("Open Revision and Carry Feedback…") { choosePDF(carryingFeedback: true) }
            .disabled(review.comments.isEmpty)
        } label: {
          Label("Open PDF…", systemImage: "folder")
        }
      }
    }
    .alert("PDF Review", isPresented: Binding(
      get: { review.errorMessage != nil && review.draft == nil },
      set: { if !$0 { review.clearError() } }
    )) {
      Button("OK", action: review.clearError)
    } message: {
      Text(review.errorMessage ?? "")
    }
    .alert("Feedback Exchange", isPresented: Binding(
      get: { exchangeError != nil }, set: { if !$0 { exchangeError = nil } }
    )) {
      Button("OK") { exchangeError = nil }
    } message: {
      Text(exchangeError ?? "")
    }
  }

  private var sidebar: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          if let storageMessage = review.storageMessage {
            Text(storageMessage).foregroundStyle(.red).font(.callout)
            HStack {
              Button("Retry Saving", action: review.retrySaving)
              Button("Reload Saved Review…") { confirmsReload = true }
            }
          }
          if review.reanchor != nil {
            VStack(alignment: .leading, spacing: 8) {
              Text("Replace the unresolved target").font(.headline)
              Text(review.markHint ?? reanchorHint).foregroundStyle(.secondary)
              HStack {
                Button("Cancel", action: review.cancelReanchoring)
                if review.tool == .select {
                  Button("Use Selection", action: review.useSelectionForReanchor)
                    .buttonStyle(.borderedProminent).disabled(review.selection == nil)
                }
              }
            }
          } else if let draft = review.draft {
            PDFCommentEditor(review: review, draft: draft, preferences: preferences)
          } else if review.tool == .select, let selection = review.selection {
            passageSummary(selection)
            Button("Write Comment", systemImage: "pencil", action: review.startComment)
              .buttonStyle(.borderedProminent)
          } else {
            Text(review.markHint ?? toolHint).foregroundStyle(.secondary)
          }

          if !review.comments.isEmpty {
            Divider()
            Text("Feedback").font(.headline)
            ForEach(review.comments) { comment in
              PDFReviewFeedbackRow(review: review, comment: comment)
              Divider()
            }
            TextField("Source file or revision (optional)", text: Binding(
              get: { review.sourceReference }, set: { review.updateSourceReference($0) }
            ))
              .textFieldStyle(.roundedBorder)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
      }
      Divider()
      VStack(alignment: .leading, spacing: 8) {
        if let importMessage {
          Text(importMessage).font(.caption).foregroundStyle(.secondary)
        }
        if let copyMessage {
          HStack {
            Text(copyMessage).font(.caption).foregroundStyle(.secondary)
            if let exportedReview {
              Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([exportedReview]) }
                .controlSize(.small)
            }
          }
        }
        HStack(spacing: 8) {
          Button("Import Reply…", action: importReply).disabled(review.comments.isEmpty)
          Spacer()
          Menu {
            Button("Copy Feedback", systemImage: "doc.on.doc", action: copyFeedback)
            Button("Save to Project…", systemImage: "folder", action: exportFeedback)
          } label: {
            Label("Share Feedback", systemImage: "square.and.arrow.up")
          }
          .disabled(review.comments.isEmpty || review.draft != nil)
        }
      }
      .padding(12)
    }
    .onChange(of: review.comments.map(\.id)) { copyMessage = nil }
    .onChange(of: review.sourceReference) { copyMessage = nil }
  }

  private var reanchorHint: String {
    switch review.tool {
    case .circle: "Draw a new loop or box around the target."
    case .highlight: "Highlight the replacement text."
    default: "Select the replacement text on the PDF."
    }
  }

  private var toolHint: String {
    switch review.tool {
    case .circle: "Circle or box the part you want to change."
    case .highlight: "Drag over the text you want to highlight."
    case .select: "Select a passage in the PDF."
    case .write: "Write on the page."
    case .erase: "Drag over ink or a mark to erase it."
    }
  }

  private func choosePDF() {
    choosePDF(carryingFeedback: false)
  }

  private func choosePDF(carryingFeedback: Bool) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.pdf]
    panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let url = panel.url else { return }
    copyMessage = nil
    importMessage = nil
    exportedReview = nil
    review.open(url, carryingFeedback: carryingFeedback)
  }

  private func copyFeedback() {
    guard let text = review.feedbackText() else { return }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    exportedReview = nil
    copyMessage = pasteboard.setString(text, forType: .string) ? "Copied Markdown" : "Couldn’t copy feedback"
  }

  private func exportFeedback() {
    let panel = NSOpenPanel()
    panel.message = "Choose the project folder for the Markdown and JSON feedback."
    panel.prompt = "Save Here"
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    guard panel.runModal() == .OK, let directory = panel.url else { return }
    do {
      exportedReview = try review.exportFeedback(to: directory)
      copyMessage = "Saved feedback.md and feedback.json"
    } catch {
      exchangeError = error.localizedDescription
    }
  }

  private func importReply() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    panel.prompt = "Import Reply"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let count = try review.applyAgentReport(PDFReviewExchange.readReport(from: url))
      importMessage = count == 0 ? "Feedback is already up to date" : "Updated \(count) feedback \(count == 1 ? "item" : "items")"
    } catch {
      exchangeError = error.localizedDescription
    }
  }

}

private struct PDFReviewFeedbackRow: View {
  @ObservedObject var review: PDFReviewModel
  let comment: PDFReviewComment

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 8) {
        if let first = comment.passage.anchors.firstIndex(where: { $0.revision == review.revision }) {
          Button(action: { review.jumpToAnchor(commentID: comment.id, index: first) }) {
            Text(comment.text).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .help("Jump to this feedback on the PDF")
        } else {
          Text(comment.text).frame(maxWidth: .infinity, alignment: .leading)
        }
        Menu {
          if comment.reviewState != .verified {
            Button("Mark Verified", systemImage: "checkmark", action: { review.verifyComment(comment.id) })
          }
          if comment.reviewState != .open {
            Button("Reopen Feedback", action: { review.reopenComment(comment.id) })
          }
          Divider()
          Button("Remove Comment", systemImage: "trash", role: .destructive) { review.removeComment(comment) }
        } label: {
          Label("Feedback actions", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
      }

      Text(comment.reviewState.title).font(.caption)
        .foregroundStyle(comment.reviewState == .verified ? Color.green : Color.secondary)
      if let note = comment.agentReply?.note, !note.isEmpty {
        Text("Agent · \(note)").font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
      }

      ForEach(Array(comment.passage.anchors.enumerated()), id: \.offset) { index, anchor in
        if anchor.revision == review.revision {
          Button("Page \(anchor.page)", systemImage: "arrow.up.left") {
            review.jumpToAnchor(commentID: comment.id, index: index)
          }
          .buttonStyle(.link).controlSize(.small)
          .help(anchor.quote.isEmpty ? (anchor.region?.location ?? "Marked region") : anchor.quote)
        } else {
          HStack(spacing: 8) {
            Text("Original page \(anchor.page)").foregroundStyle(.secondary)
            Button("Re-anchor") { review.beginReanchoring(commentID: comment.id, index: index) }
              .disabled(review.draft != nil || review.reanchor != nil)
          }
          .font(.caption).controlSize(.small)
        }
        let context = anchor.quote.isEmpty ? anchor.region?.location : anchor.quote
        if let context, !context.isEmpty {
          Text(context).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(context)
        }
      }
    }
  }
}

private struct PDFCommentEditor: View {
  @ObservedObject var review: PDFReviewModel
  let draft: PDFReviewComment
  @ObservedObject var preferences: Preferences

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      passageSummary(draft.passage)
      if draft.passage.quote.isEmpty, let region = draft.passage.anchors.first?.region {
        Text("Marked region · \(region.location)").font(.caption).foregroundStyle(.secondary)
      }

      if review.tool == .erase {
        Text("Drag over ink or a mark to erase it.").foregroundStyle(.secondary)
      } else if review.tool == .highlight {
        Text(review.markHint ?? "Highlight more text, then choose Write.")
          .foregroundStyle(.secondary)
      } else if draft.ink.isEmpty {
        Text("Write your comment directly on the PDF. You can continue on another page.")
          .foregroundStyle(.secondary)
      }

      HStack {
        Button("Clear Handwriting", action: review.clearInk)
          .disabled(draft.ink.isEmpty || review.isTranscribing)
        Spacer()
        if review.isTranscribing { ProgressView().controlSize(.small) }
        Button("Transcribe", systemImage: "text.viewfinder") {
          Task {
            await review.transcribe(language: preferences.recognitionLanguage, style: preferences.inkStyle)
          }
        }
        .disabled(draft.ink.isEmpty || review.isTranscribing)
      }

      if let message = review.errorMessage {
        Text(message).foregroundStyle(.red).font(.callout)
      } else if draft.hasUnreadInk && !draft.text.isEmpty {
        Text("Transcribe again to include the new handwriting.")
          .foregroundStyle(.secondary).font(.callout)
      }

      Text("Comment text").font(.headline)
      TextEditor(text: Binding(get: { review.draft?.text ?? "" }, set: { review.updateCommentText($0) }))
        .font(.body)
        .frame(minHeight: 74)
        .clipShape(.rect(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary).allowsHitTesting(false) }
        .accessibilityLabel("Comment text")
        .disabled(review.isTranscribing)

      HStack {
        Button("Cancel", action: review.cancelComment)
        Spacer()
        Button("Add to Feedback", action: review.saveComment)
          .buttonStyle(.borderedProminent)
          .disabled(review.isTranscribing || !draft.canSave)
      }
    }
  }
}

private func passageSummary(_ passage: PDFReviewPassage, lineLimit: Int = 4) -> some View {
  VStack(alignment: .leading, spacing: 4) {
    Text(passage.pageLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    if !passage.quote.isEmpty {
      Text(passage.quote).lineLimit(lineLimit).help(passage.quote)
    }
  }
}

private struct ReviewPDFSurface: NSViewRepresentable {
  let document: PDFDocument
  @ObservedObject var review: PDFReviewModel
  let style: InkStyle
  let facingPages: Bool

  func makeNSView(context: Context) -> PDFReviewDocumentView {
    PDFReviewDocumentView(document: document, review: review, style: style)
  }

  func updateNSView(_ view: PDFReviewDocumentView, context: Context) {
    view.refresh(style: style)
    let layout: PDFDisplayMode = facingPages ? .twoUpContinuous : .singlePageContinuous
    if view.displayMode != layout { view.displayMode = layout }
    view.navigate(to: review.jump)
  }
}

@MainActor
final class PDFReviewDocumentView: PDFView, @preconcurrency PDFPageOverlayViewProvider {
  private let review: PDFReviewModel
  private let pageOverlays = NSHashTable<PDFReviewPageInkView>.weakObjects()
  private(set) var inkStyle: InkStyle
  private(set) var gesture: PDFReviewInkGesture?
  private var lastJumpID: UUID?

  init(document: PDFDocument, review: PDFReviewModel, style: InkStyle) {
    self.review = review
    self.inkStyle = style
    super.init(frame: .zero)
    pageOverlayViewProvider = self
    displayMode = .singlePageContinuous
    autoScales = true
    self.document = document
    NotificationCenter.default.addObserver(
      self, selector: #selector(selectionChanged), name: .PDFViewSelectionChanged, object: self
    )
  }

  required init?(coder: NSCoder) { nil }

  func refresh(style: InkStyle) {
    inkStyle = style
    invalidateOverlays()
  }

  func navigate(to jump: PDFReviewJump?) {
    guard let jump, jump.id != lastJumpID, let document, (1...max(1, document.pageCount)).contains(jump.page),
      let page = document.page(at: jump.page - 1) else { return }
    lastJumpID = jump.id
    if let bounds = jump.bounds { go(to: bounds, on: page) }
    else { go(to: page) }
  }

  private func invalidateOverlays() {
    for overlay in pageOverlays.allObjects { overlay.needsDisplay = true }
  }

  func startInkGesture(with event: NSEvent) {
    guard review.tool != .select, !review.isTranscribing else { return }
    gesture = PDFReviewInkGesture(tool: review.tool, draftID: review.draft?.id)
    appendGesture(with: event)
  }

  func appendGesture(with event: NSEvent) {
    guard let documentView, gesture != nil else { return }
    let position = documentView.convert(event.locationInWindow, from: nil)
    let source = event.type == .tabletPoint ? .stylus : InkInputNormalizer.source(for: event.pointingDeviceType)
    var point = InkPoint(x: position.x, y: position.y,
                         pressure: InkInputNormalizer.pressure(CGFloat(event.pressure)),
                         timestamp: event.timestamp, inputSource: source)
    if let previous = gesture?.points.last {
      guard previous.position != position else { return }
      if gesture?.tool == .write || gesture?.tool == .circle {
        point = inkStyle.smoothed(point, after: previous)
      }
    }
    gesture?.points.append(point)
    invalidateOverlays()
  }

  func finishGesture(with event: NSEvent) {
    appendGesture(with: event)
    guard let gesture else { return }
    self.gesture = nil
    defer { invalidateOverlays() }
    guard let document, let documentView, !gesture.points.isEmpty else { return }
    let points = gesture.points.map(\.position)
    let bounds = gesture.points.count == 1
      ? CGRect(origin: points[0], size: .zero).insetBy(dx: -1, dy: -1)
      : PDFReviewRegion.path(for: points, closed: false).boundingBoxOfPath.insetBy(dx: -1, dy: -1)
    let closed = gesture.tool == .circle && PDFReviewRegion.isClosed(points, scale: scaleFactor)
    var strokes: [PDFReviewPageStroke] = []
    for index in 0..<document.pageCount {
      guard let page = document.page(at: index) else { continue }
      let crop = page.bounds(for: .cropBox)
      let frame = documentView.convert(convert(crop, from: page), from: self)
      guard frame.intersects(bounds) else { continue }
      let stroke = InkStroke(id: gesture.id, points: pointsOnPage(gesture.points, page: page))
      // Each page gets the same outline in its own space. The page clips the outline at its edge.
      let pieces = gesture.tool == .circle ? [stroke] : stroke.clipped(to: crop)
      strokes += pieces.map { PDFReviewPageStroke(page: index + 1, stroke: $0) }
    }
    review.addGesture(strokes, closed: closed, tool: gesture.tool, draftID: gesture.draftID)
  }

  func pointsOnPage(_ points: [InkPoint], page: PDFPage) -> [InkPoint] {
    guard let documentView else { return [] }
    return points.map { $0.placed(at: convert(convert($0.position, from: documentView), to: page)) }
  }

  @objc private func selectionChanged() {
    guard review.tool == .select, let document else { return }
    review.select(currentSelection, in: document)
  }

  func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
    let overlay = PDFReviewPageInkView(page: page, pdfView: self, review: review)
    pageOverlays.add(overlay)
    return overlay
  }
}

struct PDFReviewInkGesture {
  let id = UUID()
  let tool: PDFReviewTool
  let draftID: UUID?
  var points: [InkPoint] = []
}

private extension InkStroke {
  func clipped(to rect: CGRect) -> [InkStroke] {
    if points.count == 1 { return rect.contains(points[0].position) ? [self] : [] }
    var segments: [[InkPoint]] = []
    for (start, end) in zip(points, points.dropFirst()) {
      let dx = end.x - start.x
      let dy = end.y - start.y
      var low: CGFloat = 0
      var high: CGFloat = 1
      for (direction, distance) in [(-dx, start.x - rect.minX), (dx, rect.maxX - start.x),
                                    (-dy, start.y - rect.minY), (dy, rect.maxY - start.y)] {
        if direction < 0 { low = max(low, distance / direction) }
        else if direction > 0 { high = min(high, distance / direction) }
        else if distance < 0 { high = -1 }
      }
      guard low <= high else { continue }
      let entry = start.placed(at: CGPoint(x: start.x + dx * low, y: start.y + dy * low))
      let exit = end.placed(at: CGPoint(x: start.x + dx * high, y: start.y + dy * high))
      if segments.last?.last?.position == entry.position {
        segments[segments.count - 1].append(exit)
      } else {
        segments.append([entry, exit])
      }
    }
    return segments.map { InkStroke(id: id, points: $0) }
  }
}

@MainActor
final class PDFReviewPageInkView: NSView {
  private let page: PDFPage
  private weak var pdfView: PDFReviewDocumentView?
  private weak var review: PDFReviewModel?

  init(page: PDFPage, pdfView: PDFReviewDocumentView, review: PDFReviewModel) {
    self.page = page
    self.pdfView = pdfView
    self.review = review
    super.init(frame: .zero)
    autoresizingMask = [.width, .height]
  }

  required init?(coder: NSCoder) { nil }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let review, review.tool != .select, !review.isTranscribing else { return nil }
    return super.hitTest(point)
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    pdfView?.startInkGesture(with: event)
  }

  override func mouseDragged(with event: NSEvent) {
    pdfView?.appendGesture(with: event)
  }

  override func tabletPoint(with event: NSEvent) {
    guard event.type == .tabletPoint else { return }
    pdfView?.appendGesture(with: event)
  }

  override func mouseUp(with event: NSEvent) {
    pdfView?.finishGesture(with: event)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let pdfView, let document = pdfView.document, let review, let context = NSGraphicsContext.current?.cgContext
    else { return }
    context.saveGState()
    context.clip(to: bounds)
    defer { context.restoreGState() }
    let pageNumber = document.index(for: page) + 1
    let annotations = review.comments + [review.draft].compactMap { $0 }
    for annotation in annotations {
      for anchor in annotation.passage.anchors where anchor.page == pageNumber && anchor.revision == review.revision {
        if let region = anchor.region {
          drawPath(region.outline, color: .systemOrange, width: 2, closes: true, in: pdfView)
        } else {
          NSColor.systemYellow.withAlphaComponent(0.4).setFill()
          for rect in anchor.rectangles {
            let bounds = convert(pdfView.convert(rect, from: page), from: pdfView)
            NSBezierPath(roundedRect: bounds.insetBy(dx: -1, dy: 0), xRadius: 2, yRadius: 2).fill()
          }
        }
      }
      for item in annotation.ink where item.page == pageNumber { drawInk(item.stroke.points, in: pdfView) }
    }
    guard let gesture = pdfView.gesture else { return }
    let points = pdfView.pointsOnPage(gesture.points, page: page)
    switch gesture.tool {
    case .circle:
      drawPath(points.map { CGPoint(x: $0.x, y: $0.y) }, color: .systemOrange, width: 2, in: pdfView)
    case .highlight:
      drawPath(points.map { CGPoint(x: $0.x, y: $0.y) },
               color: NSColor.systemYellow.withAlphaComponent(0.4), width: 12 * pdfView.scaleFactor, in: pdfView)
    case .write:
      drawInk(points, in: pdfView)
    case .erase:
      drawPath(points.map(\.position), color: NSColor.systemGray.withAlphaComponent(0.35),
               width: 12 * pdfView.scaleFactor, in: pdfView)
    case .select:
      break
    }
  }

  private func drawInk(_ points: [InkPoint], in pdfView: PDFView) {
    guard let documentView = self.pdfView else { return }
    let scale = pdfView.scaleFactor
    for (start, end) in zip(points, points.dropFirst()) {
      let width = documentView.inkStyle.lineWidth(for: (start.pressure + end.pressure) / 2, scale: scale)
      drawPath([CGPoint(x: start.x, y: start.y), CGPoint(x: end.x, y: end.y)],
               color: .systemBlue, width: width, in: pdfView)
    }
  }

  private func drawPath(_ points: [CGPoint], color: NSColor, width: CGFloat, closes: Bool = false, in pdfView: PDFView) {
    guard let first = points.first, points.count > 1 else { return }
    let path = NSBezierPath()
    path.move(to: convert(pdfView.convert(first, from: page), from: pdfView))
    for point in points.dropFirst() {
      path.line(to: convert(pdfView.convert(point, from: page), from: pdfView))
    }
    if closes { path.close() }
    path.lineWidth = width
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    color.setStroke()
    path.stroke()
  }
}
