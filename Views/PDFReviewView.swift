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
  @State private var search = ""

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
        .disabled(review.isTranscribing || review.isRunningAssistant)

        Button("Undo", systemImage: "arrow.uturn.backward", action: review.undo)
          .disabled(!review.canUndo || review.isTranscribing || review.isRunningAssistant)
          .help("Undo the last ink or annotation change")

        Toggle(isOn: $facingPages) { Label("Facing Pages", systemImage: "book") }
          .toggleStyle(.button)
          .help("Show pages side by side")

        Menu {
          Button("Open PDF…", action: choosePDF)
          Button("Open Revision & Reply…", action: openReturnedRevision).disabled(review.comments.isEmpty)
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
    .onAppear { if !preferences.pdfSocraticTutorEnabled { review.pauseTutor() } }
    .onDisappear(perform: review.cancelAssistant)
    .onChange(of: preferences.pdfSocraticTutorEnabled) { _, enabled in
      if !enabled {
        review.cancelAssistant()
        review.pauseTutor()
      }
    }
    .onChange(of: preferences.pdfReaderToolsEnabled) { _, enabled in
      if !enabled && !review.isTutorOpen { review.cancelAssistant() }
    }
    .onChange(of: review.isTutorOpen) { _, isOpen in
      if isOpen && !preferences.pdfSocraticTutorEnabled { review.pauseTutor() }
    }
  }

  private var sidebar: some View {
    VStack(spacing: 0) {
      if !search.isEmpty || !review.comments.isEmpty || !review.pendingAgentMarks.isEmpty {
        HStack(spacing: 8) {
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
          TextField("Search comments", text: $search).textFieldStyle(.plain)
          if !search.isEmpty {
            Button("Clear Search", systemImage: "xmark.circle.fill") { search = "" }
              .labelStyle(.iconOnly).buttonStyle(.plain)
          }
        }
        .padding(10)
        Divider()
      }
      ScrollViewReader { scroll in
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            if let storageMessage = review.storageMessage {
              Text(storageMessage).foregroundStyle(.red).font(.callout)
              HStack {
                Button("Retry Saving", action: review.retrySaving)
                Button("Reload Saved Review…") { confirmsReload = true }
              }
            }
            if preferences.pdfSocraticTutorEnabled || preferences.pdfReaderToolsEnabled {
              PDFReviewSkillsPanel(review: review, preferences: preferences)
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
            } else if review.isTutorOpen && review.tutorSession?.current.phase == .complete {
              EmptyView()
            } else if let draft = review.draft {
              PDFCommentEditor(review: review, draft: draft, preferences: preferences)
            } else if review.tool == .select, let selection = review.selection {
              passageSummary(selection)
              Button("Write Comment", systemImage: "pencil", action: review.startComment)
                .buttonStyle(.borderedProminent)
            } else {
              Text(review.markHint ?? toolHint).foregroundStyle(.secondary)
            }

            feedbackQueue

            if !review.comments.isEmpty {
              TextField("Source file or revision (optional)", text: Binding(
                get: { review.sourceReference }, set: { review.updateSourceReference($0) }
              ))
                .textFieldStyle(.roundedBorder)
              HStack {
                Text(review.sourceMap.title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Reload Source Map", systemImage: "arrow.clockwise", action: review.reloadSourceMap)
                  .labelStyle(.iconOnly).help("Reload the source map beside this PDF")
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(16)
        }
        .onChange(of: review.focusedCommentID) { _, id in
          if let id { scroll.scrollTo(id) }
        }
        .onChange(of: review.revision) {
          if let id = review.focusedCommentID { scroll.scrollTo(id) }
        }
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
          Menu {
            Button("Agent Marks…", systemImage: "pencil.and.scribble", action: importAgentMarks)
            Button("Reply…", systemImage: "text.bubble", action: importReply).disabled(review.comments.isEmpty)
          } label: {
            Label("Import", systemImage: "square.and.arrow.down")
          }
          Spacer()
          Menu {
            Button("Copy Feedback", systemImage: "doc.on.doc", action: copyFeedback)
            if let folder = review.projectFolder {
              Button("Save to Project", systemImage: "folder") { saveFeedback(to: folder) }
              Button("Choose Project Folder…", action: chooseProjectFolder)
            } else {
              Button("Save to Project…", systemImage: "folder", action: chooseProjectFolder)
            }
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

  @ViewBuilder private var feedbackQueue: some View {
    let queue = review.reviewQueue(matching: search)
    if !queue.suggestions.isEmpty {
      Divider()
      Text("Agent suggestions").font(.headline)
      ForEach(queue.suggestions) { mark in
        PDFReviewAgentMarkRow(review: review, mark: mark, advance: advance(after: mark.id, in: queue)).id(mark.id)
      }
    }
    feedbackSection("Needs review", comments: queue.needsReview, queue: queue)
    feedbackSection("Feedback", comments: queue.otherFeedback, queue: queue)
    if queue.isEmpty && !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      Text("No matching comments").foregroundStyle(.secondary)
    }
  }

  @ViewBuilder private func feedbackSection(_ title: String, comments: [PDFReviewComment], queue: PDFReviewQueue) -> some View {
    if !comments.isEmpty {
      Divider()
      Text(title).font(.headline)
      ForEach(comments) { comment in
        PDFReviewFeedbackRow(review: review, comment: comment, advance: advance(after: comment.id, in: queue)).id(comment.id)
      }
    }
  }

  private func advance(after id: UUID, in queue: PDFReviewQueue) -> () -> Void {
    let ids = queue.attentionIDs
    let next = ids.firstIndex(of: id).flatMap { index in ids.dropFirst(index + 1).first }
      ?? ids.first(where: { $0 != id })
    return { if let next { review.focusComment(next) } }
  }

  private var reanchorHint: String {
    switch review.tool {
    case .circle: "Draw a new loop or box around the target."
    case .highlight: "Highlight the replacement text."
    case .arrow: "Drag an arrow toward the replacement target."
    default: "Select the replacement text on the PDF."
    }
  }

  private var toolHint: String {
    switch review.tool {
    case .circle: "Circle or box the part you want to change."
    case .highlight: "Drag over the text you want to highlight."
    case .arrow: "Drag from where your note goes toward the target."
    case .select: "Select a passage in the PDF."
    case .write: "Write near a passage, then transcribe and check the linked text."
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
    if carryingFeedback { panel.directoryURL = review.documentURL?.deletingLastPathComponent() }
    guard panel.runModal() == .OK, let url = panel.url else { return }
    copyMessage = nil
    importMessage = nil
    exportedReview = nil
    search = ""
    review.open(url, carryingFeedback: carryingFeedback)
  }

  private func openReturnedRevision() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.pdf]
    panel.message = "Choose the revised PDF. Place response.json in the same folder."
    panel.prompt = "Open Revision & Reply"
    panel.directoryURL = exportedReview ?? review.projectFolder ?? review.documentURL?.deletingLastPathComponent()
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let count = try review.openReturnedRevision(url)
      copyMessage = nil
      exportedReview = nil
      search = ""
      importMessage = replyMessage(count)
    } catch {
      exchangeError = error.localizedDescription
    }
  }

  private func copyFeedback() {
    guard let text = review.feedbackText() else { return }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    exportedReview = nil
    copyMessage = pasteboard.setString(text, forType: .string) ? "Copied Markdown" : "Couldn’t copy feedback"
  }

  private func chooseProjectFolder() {
    let panel = NSOpenPanel()
    panel.message = "Choose the project folder for the Markdown and JSON feedback."
    panel.prompt = "Save Here"
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.directoryURL = review.projectFolder ?? review.documentURL?.deletingLastPathComponent()
    guard panel.runModal() == .OK, let directory = panel.url else { return }
    saveFeedback(to: directory)
  }

  private func saveFeedback(to directory: URL) {
    do {
      exportedReview = try review.exportFeedback(to: directory)
      if review.projectFolder != directory { review.rememberProjectFolder(directory) }
      copyMessage = "Saved feedback.md and feedback.json"
    } catch {
      exchangeError = error.localizedDescription
    }
  }

  private func importReply() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    panel.prompt = "Import Reply"
    panel.directoryURL = exportedReview ?? review.projectFolder
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let count = try review.applyAgentReport(PDFReviewExchange.readReport(from: url))
      importMessage = replyMessage(count)
    } catch {
      exchangeError = error.localizedDescription
    }
  }

  private func replyMessage(_ count: Int) -> String {
    count == 0 ? "Feedback is already up to date" : "Updated \(count) feedback \(count == 1 ? "item" : "items")"
  }

  private func importAgentMarks() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    panel.prompt = "Import Marks"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let count = try review.importAgentMarks(PDFReviewExchange.readProposals(from: url))
      importMessage = count == 0 ? "These agent marks have already been imported" : nil
    } catch {
      exchangeError = error.localizedDescription
    }
  }
}

private struct PDFReviewAgentMarkRow: View {
  @ObservedObject var review: PDFReviewModel
  let mark: PDFReviewComment
  let advance: () -> Void
  @State private var isEditing = false
  @State private var editedText = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button(action: { review.focusComment(mark.id) }) {
        VStack(alignment: .leading, spacing: 6) {
          Label(mark.passage.pageLabel, systemImage: "arrow.up.left").font(.caption).foregroundStyle(.secondary)
          Text(mark.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      HStack(spacing: 8) {
        Button("Accept") {
          review.acceptAgentMark(mark.id, text: mark.text)
          advance()
        }
        .buttonStyle(.borderedProminent)
        Button("Edit & Accept…") {
          editedText = mark.text
          isEditing = true
        }
        Button("Dismiss", role: .destructive) {
          review.dismissAgentMark(mark.id)
          advance()
        }
      }
      .controlSize(.small)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(10)
    .background(Color.accentColor.opacity(review.focusedCommentID == mark.id ? 0.14 : 0.04),
                in: RoundedRectangle(cornerRadius: 8))
    .sheet(isPresented: $isEditing) {
      VStack(alignment: .leading, spacing: 12) {
        Text("Edit agent suggestion").font(.headline)
        TextEditor(text: $editedText).frame(minHeight: 96)
          .accessibilityLabel("Comment text")
        HStack {
          Spacer()
          Button("Cancel") { isEditing = false }.keyboardShortcut(.cancelAction)
          Button("Accept") {
            isEditing = false
            review.acceptAgentMark(mark.id, text: editedText)
            advance()
          }
          .keyboardShortcut(.defaultAction)
          .disabled(!PDFReviewModel.isValidAgentMarkText(editedText))
        }
      }
      .padding(20)
      .frame(width: 440)
    }
  }
}

private struct PDFReviewFeedbackRow: View {
  @ObservedObject var review: PDFReviewModel
  let comment: PDFReviewComment
  let advance: () -> Void

  var body: some View {
    let state = comment.reviewState(in: review.revision)
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 8) {
        Button(action: { review.focusComment(comment.id) }) {
          Text(comment.text).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Select this feedback and show its target")
        Menu {
          if state != .open || comment.hasVerification {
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

      Text(comment.isAgentAuthored ? "Agent · \(state.title)" : state.title).font(.caption)
        .foregroundStyle(state == .verified ? Color.green : Color.secondary)
      if let verified = comment.verificationRevision, verified != review.revision {
        Text("Verified on previous revision").font(.caption).foregroundStyle(.secondary)
      } else if comment.hasVerification && comment.verificationRevision == nil {
        Text("Previous verification needs recheck").font(.caption).foregroundStyle(.secondary)
      }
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
      if state != .verified && !comment.hasUnresolvedTarget(in: review.revision) && review.focusedCommentID == comment.id {
        Button("Mark Verified", systemImage: "checkmark") {
          review.verifyComment(comment.id)
          advance()
        }
        .buttonStyle(.borderedProminent).controlSize(.small)
      }
    }
    .padding(10)
    .background(Color.accentColor.opacity(review.focusedCommentID == comment.id ? 0.14 : 0.04),
                in: RoundedRectangle(cornerRadius: 8))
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
      if draft.passage.anchors.contains(where: { $0.method == .nearbyText }) {
        Text("Check the nearby text linked to this note. Draw an explicit mark to change the target.")
          .font(.caption).foregroundStyle(.secondary)
      }

      if let markHint = review.markHint {
        Text(markHint).foregroundStyle(.secondary)
      } else if review.tool == .erase {
        Text("Drag over ink or a mark to erase it.").foregroundStyle(.secondary)
      } else if review.tool == .highlight {
        Text("Highlight more text, then choose Write.").foregroundStyle(.secondary)
      } else if review.tool == .arrow {
        Text("Drag from your note toward a mark or passage on this page.").foregroundStyle(.secondary)
      } else if review.tool == .circle {
        Text("Circle a target for this note.").foregroundStyle(.secondary)
      } else if draft.ink.isEmpty {
        Text(review.isTutorOpen ? "Write your answer on the PDF or type below." :
          "Write your comment directly on the PDF. You can continue on another page.")
          .foregroundStyle(.secondary)
      }

      if draft.passage.anchors.isEmpty && !draft.ink.isEmpty {
        Button("Find Nearby Text", action: review.linkNearbyText).disabled(review.isTranscribing)
      }

      HStack {
        Button("Clear Handwriting", action: review.clearInk)
          .disabled(draft.ink.isEmpty || review.isTranscribing)
        Spacer()
        if review.isTranscribing { ProgressView().controlSize(.small) }
        Button("Transcribe", systemImage: "text.viewfinder") {
          Task {
            await review.transcribe(
              language: preferences.recognitionLanguage,
              secondaryLanguage: preferences.secondaryRecognitionLanguage, style: preferences.inkStyle)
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

      Text(review.isTutorOpen ? "Your answer" : "Comment text").font(.headline)
      TextEditor(text: Binding(get: { review.draft?.text ?? "" }, set: { review.updateCommentText($0) }))
        .font(.body)
        .frame(minHeight: 74)
        .clipShape(.rect(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary).allowsHitTesting(false) }
        .accessibilityLabel(review.isTutorOpen ? "Your answer" : "Comment text")
        .disabled(review.isTranscribing)

      HStack {
        if review.isTutorOpen {
          Button("Pause", action: review.pauseTutor)
          Spacer()
          Button("Submit Answer") {
            Task { await review.submitTutorAnswer(connection: preferences.pdfAssistantConnection) }
          }
          .buttonStyle(.borderedProminent)
          .disabled(review.isTranscribing || !draft.canSave || !PDFReviewModel.isValidAgentMarkText(draft.text))
        } else {
          Button("Cancel", action: review.cancelComment)
          Spacer()
          Button("Add to Feedback", action: review.saveComment)
            .buttonStyle(.borderedProminent)
            .disabled(review.isTranscribing || !draft.canSave)
        }
      }
    }
    .disabled(review.isRunningAssistant)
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
    if gesture.tool == .arrow {
      let start = gesture.points[0].position
      let end = gesture.points[gesture.points.count - 1].position
      if let page = page(for: convert(start, from: documentView), nearest: false),
        self.page(for: convert(end, from: documentView), nearest: false) === page {
        let stroke = InkStroke(id: gesture.id, points: pointsOnPage(gesture.points, page: page))
        review.addStroke(stroke, to: page, tool: .arrow, draftID: gesture.draftID)
      } else {
        review.addGesture([], closed: false, tool: .arrow, draftID: gesture.draftID)
      }
      return
    }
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
        if annotation.isAgentAuthored {
          drawAgentMark(annotation, at: anchor, pending: false, in: pdfView)
        } else if let region = anchor.region {
          drawPath(region.outline, color: .systemOrange, width: 2, closes: true, in: pdfView)
        } else {
          NSColor.systemYellow.withAlphaComponent(0.4).setFill()
          for rect in anchor.rectangles {
            let bounds = convert(pdfView.convert(rect, from: page), from: pdfView)
            NSBezierPath(roundedRect: bounds.insetBy(dx: -1, dy: 0), xRadius: 2, yRadius: 2).fill()
          }
        }
        for arrow in anchor.arrows ?? [] { drawArrow(arrow, in: pdfView) }
      }
      for item in annotation.ink where item.page == pageNumber { drawInk(item.stroke.points, in: pdfView) }
    }
    for mark in review.pendingAgentMarks {
      for anchor in mark.passage.anchors where anchor.page == pageNumber && anchor.revision == review.revision {
        drawAgentMark(mark, at: anchor, pending: true, in: pdfView)
      }
    }
    if let focused = (annotations + review.pendingAgentMarks).first(where: { $0.id == review.focusedCommentID }) {
      for anchor in focused.passage.anchors where anchor.page == pageNumber && anchor.revision == review.revision {
        for rect in anchor.region.map({ [$0.bounds] }) ?? anchor.rectangles {
          let frame = convert(pdfView.convert(rect, from: page), from: pdfView).insetBy(dx: -2, dy: -2)
          let outline = NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4)
          NSColor.controlAccentColor.setStroke()
          outline.lineWidth = 2
          outline.stroke()
        }
      }
    }
    guard let gesture = pdfView.gesture else { return }
    let points = pdfView.pointsOnPage(gesture.points, page: page)
    switch gesture.tool {
    case .circle:
      drawPath(points.map { CGPoint(x: $0.x, y: $0.y) }, color: .systemOrange, width: 2, in: pdfView)
    case .highlight:
      drawPath(points.map { CGPoint(x: $0.x, y: $0.y) },
               color: NSColor.systemYellow.withAlphaComponent(0.4), width: 12 * pdfView.scaleFactor, in: pdfView)
    case .arrow:
      if let tail = points.first?.position, let tip = points.last?.position,
        let arrow = PDFReviewArrow(tail: tail, tip: tip) { drawArrow(arrow, in: pdfView) }
    case .write:
      drawInk(points, in: pdfView)
    case .erase:
      drawPath(points.map(\.position), color: NSColor.systemGray.withAlphaComponent(0.35),
               width: 12 * pdfView.scaleFactor, in: pdfView)
    case .select:
      break
    }
  }

  private func drawArrow(_ arrow: PDFReviewArrow, in pdfView: PDFView) {
    for points in arrow.paths { drawPath(points, color: .systemOrange, width: 2, in: pdfView) }
  }

  private func drawAgentMark(_ mark: PDFReviewComment, at anchor: PDFReviewAnchor, pending: Bool, in pdfView: PDFView) {
    let rect = anchor.region?.bounds ?? anchor.rectangles.reduce(CGRect.null) { $0.union($1) }
    guard !rect.isNull, !rect.isEmpty, let strokes = mark.agentInk else { return }
    let target = convert(pdfView.convert(rect, from: page), from: pdfView)
    let color = NSColor(srgbRed: 0.35, green: 0.19, blue: 0.57, alpha: 1)
    let outline = NSBezierPath(roundedRect: target, xRadius: 3, yRadius: 3)
    outline.lineWidth = 1.5
    if pending { outline.setLineDash([4, 3], count: 2, phase: 0) }
    color.setStroke()
    outline.stroke()
    for stroke in strokes {
      drawPath(stroke.map(\.position), color: color, width: max(1, 1.6 * pdfView.scaleFactor), in: pdfView)
    }

    let scale = min(1.5, max(0.7, pdfView.scaleFactor))
    let padding = 5 * scale
    let title = NSAttributedString(string: pending ? "Agent preview" : "Agent", attributes: [
      .font: NSFont.systemFont(ofSize: 9 * scale, weight: .semibold), .foregroundColor: color,
    ])
    let font = NSFont(name: "BradleyHandITCTT-Bold", size: 15 * scale)
      ?? NSFont(descriptor: NSFont.systemFont(ofSize: 15 * scale).fontDescriptor.withSymbolicTraits(.italic), size: 15 * scale)
      ?? NSFont.systemFont(ofSize: 15 * scale)
    let handwriting = NSAttributedString(string: strokes.isEmpty ? mark.text : "", attributes: [
      .font: font, .foregroundColor: color,
    ])
    let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
    let maxTextWidth = min(220 * scale, bounds.width - 4 * padding)
    guard maxTextWidth >= title.size().width else { return }
    let textSize = handwriting.boundingRect(with: CGSize(width: maxTextWidth, height: 48 * scale), options: options).size
    let textHeight = handwriting.length == 0 ? 0 : min(ceil(textSize.height), 48 * scale) + 2 * scale
    let width = min(maxTextWidth, max(ceil(textSize.width), ceil(title.size().width))) + 2 * padding
    let height = ceil(title.size().height) + textHeight + 2 * padding
    guard height + 2 * padding <= bounds.height else { return }
    let x = max(bounds.minX + padding, min(target.minX, bounds.maxX - width - padding))
    let preferredY = target.maxY + padding + height <= bounds.maxY ? target.maxY + padding : target.minY - height - padding
    let y = max(bounds.minY + padding, min(preferredY, bounds.maxY - height - padding))
    let label = CGRect(x: x, y: y, width: width, height: height)
    let background = NSBezierPath(roundedRect: label, xRadius: 4, yRadius: 4)
    NSColor.white.setFill()
    background.fill()
    color.withAlphaComponent(0.35).setStroke()
    background.stroke()
    title.draw(at: CGPoint(x: x + padding, y: label.maxY - title.size().height - padding))
    if textHeight > 0 {
      handwriting.draw(with: CGRect(x: x + padding, y: y + padding, width: width - 2 * padding, height: textHeight),
                       options: options)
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
