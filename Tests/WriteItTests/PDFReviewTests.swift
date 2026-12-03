import AppKit
import CoreText
import CryptoKit
import PDFKit
import Testing

@testable import WriteIt

@MainActor
struct PDFReviewTests {
  @Test("A corrected transcription keeps its original PDF passage in the text handoff")
  func sendsConfirmedTextWithOriginalPassage() async throws {
    let url = try makePDF(pages: ["First passage", "Second passage"])
    defer { try? FileManager.default.removeItem(at: url) }
    let review = makeReview()
    review.open(url)
    let document = try #require(review.document)
    let first = try #require(document.page(at: 0))
    let second = try #require(document.page(at: 1))
    review.select(first.selection(for: first.bounds(for: .mediaBox)), in: document)
    review.startComment()
    review.select(second.selection(for: second.bounds(for: .mediaBox)), in: document)

    drawNote(in: review, on: first)
    await review.transcribe(language: .english, style: .default)
    #expect(review.draft?.text == "Shorten this")
    #expect(review.feedbackText() == nil)
    review.updateCommentText("Shorten this to one sentence.")
    review.saveComment()
    review.updateSourceReference("draft.md @ abc123")

    #expect(review.draft == nil)
    #expect(review.comments.first?.ink.count == 1)
    let fingerprint = try #require(review.revision)
    let comment = try #require(review.comments.first)
    #expect(review.feedbackText() == """
      # PDF review

      Document: \(url.lastPathComponent)
      PDF SHA-256: \(fingerprint)
      Source: draft.md @ abc123

      ## 1. Feedback

      Annotation ID: \(comment.id.uuidString)

      ### Page 1

      > First passage

      Shorten this to one sentence.

      """)
  }

  @Test("A replacement PDF resets the review only after a successful open")
  func handlesDocumentReplacement() throws {
    let one = try makePDF(pages: ["First passage"])
    let two = try makePDF(pages: ["Second passage"])
    defer {
      try? FileManager.default.removeItem(at: one)
      try? FileManager.default.removeItem(at: two)
    }
    let review = makeReview()
    review.open(one)
    let firstDocument = try #require(review.document)
    let page = try #require(firstDocument.page(at: 0))
    let originalSelection = page.selection(for: page.bounds(for: .mediaBox))
    review.select(originalSelection, in: firstDocument)
    review.startComment()
    review.updateCommentText("Delete this passage.")
    review.saveComment()
    review.updateSourceReference("draft.md")

    review.open(one.appendingPathExtension("missing"))
    #expect(review.errorMessage != nil)
    #expect(review.comments.count == 1)
    #expect(review.document === firstDocument)

    review.open(two)
    review.select(originalSelection, in: firstDocument)
    #expect(review.documentURL == two)
    #expect(review.selection == nil)
    #expect(review.comments.isEmpty)
    #expect(review.sourceReference.isEmpty)
    #expect(review.errorMessage == nil)
  }

  @Test("Unrecognized ink stays editable and never enters the feedback automatically")
  func retainsInkWhenTranscriptionFails() async throws {
    let url = try makePDF(pages: ["One passage"])
    defer { try? FileManager.default.removeItem(at: url) }
    let review = makeReview(candidates: [])
    review.open(url)
    let document = try #require(review.document)
    let page = try #require(document.page(at: 0))
    review.select(page.selection(for: page.bounds(for: .mediaBox)), in: document)
    review.startComment()
    drawNote(in: review, on: page)
    await review.transcribe(language: .english, style: .default)
    review.saveComment()

    #expect(review.errorMessage == RecognitionError.noText.errorDescription)
    #expect(review.draft?.ink.count == 1)
    #expect(!review.isTranscribing)
    #expect(review.feedbackText() == nil)

    review.updateCommentText("Rewrite this.")
    review.saveComment()
    #expect(review.feedbackText()?.contains("Rewrite this.") == true)
  }

  private func makeReview(
    candidates: [RecognizedTextLine] = [RecognizedTextLine(text: "Shorten this", confidence: 0.9)],
    store: PDFReviewStore? = nil,
    assistant: any PDFReviewAssisting = PDFReviewAssistant()
  ) -> PDFReviewModel {
    PDFReviewModel(recognition: RecognitionService(
      capabilities: RecognitionBackendCapabilities(
        identifier: "apple-vision", displayName: "Apple Vision", supportedLanguages: [.english],
        isLocal: true, supportsStreaming: false, availability: .available
      ),
      visionLanguageIdentifiers: [.english: "en-US"],
      vision: StubPDFReviewVision(candidates: candidates)
    ), store: store, assistant: assistant)
  }

  @Test("A tutor submits only confirmed transcription and preserves a paused session and its answer")
  func tutorsWithConfirmedInk() async throws {
    let url = try makePDF(pages: ["Conditional probability"])
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
      try? FileManager.default.removeItem(at: url)
      try? FileManager.default.removeItem(at: directory)
    }
    let store = PDFReviewStore(directory: directory.appendingPathComponent("reviews"), key: SymmetricKey(size: .bits256))
    let transport = PDFSkillTransport([
      #"{"phase":"diagnostic","question":"Which group is the denominator?","skills":[]}"#,
      #"{"phase":"diagnostic","question":"Why does that group matter?","skills":[]}"#,
    ])
    let assistant = PDFReviewAssistant(requester: transport, readKey: { nil })
    let connection = PDFReviewAssistantConnection(endpoint: "http://127.0.0.1:11434/v1/chat/completions", model: "fixture")
    let review = makeReview(store: store, assistant: assistant)
    review.open(url)
    review.chooseTool(.select)
    let document = try #require(review.document)
    let page = try #require(document.page(at: 0))
    review.select(page.selection(for: page.bounds(for: .cropBox)), in: document)
    await review.startTutor(connection: connection)
    #expect(review.isTutorOpen && review.tutorSession?.current.question == "Which group is the denominator?")
    drawNote(in: review, on: page)
    await review.submitTutorAnswer(connection: connection)
    #expect(await transport.requests.count == 1)
    await review.transcribe(language: .english, style: .default)
    review.updateCommentText("Use the group we conditioned on.")
    await review.submitTutorAnswer(connection: connection)
    #expect(review.tutorSession?.answered.first?.answer == "Use the group we conditioned on.")
    #expect(review.tutorSession?.current.question == "Why does that group matter?")
    #expect(review.comments.isEmpty && review.feedbackText() == nil)
    let requests = await transport.requests
    #expect(requests.count == 2)
    let submitted = String(decoding: try #require(requests.last?.httpBody), as: UTF8.self)
    #expect(submitted.contains("Use the group we conditioned on."))
    #expect(!submitted.contains("Shorten this") && !submitted.contains("image_url"))

    drawNote(in: review, on: page)
    review.pauseTutor()
    #expect(review.draft == nil)
    let reopened = makeReview(store: store, assistant: assistant)
    reopened.open(url)
    reopened.resumeTutor()
    #expect(reopened.tutorSession?.answered.count == 1)
    #expect(reopened.draft?.hasUnreadInk == true && reopened.draft?.ink.count == 1)
    #expect(reopened.isTutorOpen)
  }

  @Test("Reader testing isolates author context, and both reader tools create reviewable marks")
  func runsReaderSkills() async throws {
    let url = try makePDF(pages: ["Release and rollback plan"])
    defer { try? FileManager.default.removeItem(at: url) }
    let transport = PDFSkillTransport([
      #"{"questions":["Who decides to roll back?","Where is the on-call runbook?"]}"#,
      #"{"questions":["Who decides to roll back?"]}"#,
      #"{"questions":["Which incident supports that assumption?"]}"#,
    ])
    let review = makeReview(assistant: PDFReviewAssistant(requester: transport, readKey: { "fixture-key" }))
    let connection = PDFReviewAssistantConnection(endpoint: "https://example.test/v1/chat/completions", model: "fixture")
    review.open(url)
    review.chooseTool(.select)
    let document = try #require(review.document)
    let page = try #require(document.page(at: 0))
    review.select(page.selection(for: page.bounds(for: .cropBox)), in: document)
    review.startComment()
    review.updateCommentText("Private author context for this check.")
    await review.runReaderAction(.readerTesting, audience: "On-call engineer", connection: connection)
    await review.runReaderAction(.discernmentNudge, audience: "", connection: connection)
    let requests = await transport.requests
    #expect(requests.count == 3)
    let first = String(decoding: try #require(requests.first?.httpBody), as: UTF8.self)
    let second = String(decoding: try #require(requests.dropFirst().first?.httpBody), as: UTF8.self)
    #expect(first.contains("Private author context for this check."))
    #expect(!second.contains("Private author context for this check.") && second.contains("On-call engineer"))
    #expect(review.pendingAgentMarks.map(\.text) == ["Who decides to roll back?", "Which incident supports that assumption?"])
    #expect(review.pendingAgentMarks.allSatisfy { $0.passage.quote == "Release and rollback plan" })
    #expect(review.comments.isEmpty && review.draft?.text == "Private author context for this check.")
  }

  @Test("The tutor rejects a malformed or premature change of phase")
  func checksTutorReply() throws {
    let practice = PDFTutorReply(phase: .practice, question: "How do you know?", feedback: nil, skills: [.init(name: "Recall", level: 1)])
    #expect(throws: PDFReviewAssistantError.self) { try practice.validated(after: []) }
    let multiple = PDFTutorReply(phase: .diagnostic, question: "What changed? Why?", feedback: nil, skills: [])
    #expect(throws: PDFReviewAssistantError.self) { try multiple.validated(after: []) }
  }

  @Test("A closed outline finds the enclosed PDF text and a blank mark keeps its page location")
  func recognizesRegionsAndExcludesOpenStrokes() throws {
    let url = try makePDF(pages: ["First passage"])
    defer { try? FileManager.default.removeItem(at: url) }
    let review = makeReview()
    review.open(url)
    let document = try #require(review.document)
    let page = try #require(document.page(at: 0))
    let target = CGRect(x: 22, y: 224, width: 158, height: 49)
    let outline = loop(around: target)
    review.addStroke(stroke(outline.dropLast(9)), to: page, tool: .circle, draftID: nil)
    #expect(review.draft == nil)

    review.addStroke(stroke(outline.dropLast()), to: page, tool: .circle, draftID: nil)
    #expect(review.draft?.passage.quote == "First passage")
    #expect(review.draft?.ink.isEmpty == true)
    review.cancelComment()

    review.addStroke(stroke(loop(around: CGRect(x: 170, y: 40, width: 36, height: 32))),
                     to: page, tool: .circle, draftID: nil)
    #expect(review.draft?.passage.quote == "")
    review.updateCommentText("Check the figure here.")
    review.saveComment()
    #expect(review.feedbackText()?.contains("Marked region: 52% from the left, 81% from the top") == true)
  }

  @Test("Highlighter anchors words, can extend the quote, and keeps the note ink separate")
  func highlightsThenWrites() async throws {
    let url = try makePDF(pages: ["First passage\nSecond line"])
    defer { try? FileManager.default.removeItem(at: url) }
    let review = makeReview()
    review.open(url)
    let document = try #require(review.document)
    let page = try #require(document.page(at: 0))
    review.chooseTool(.highlight)
    review.addStroke(stroke([CGPoint(x: 40, y: 120), CGPoint(x: 100, y: 120)]),
                     to: page, tool: .highlight, draftID: nil)
    #expect(review.draft == nil)

    review.addStroke(stroke([CGPoint(x: 40, y: 247), CGPoint(x: 63, y: 247)]),
                     to: page, tool: .highlight, draftID: nil)
    let draftID = try #require(review.draft?.id)
    #expect(review.draft?.passage.quote == "First")
    #expect(review.tool == .write)

    review.chooseTool(.highlight)
    review.addStroke(stroke([CGPoint(x: 40, y: 217), CGPoint(x: 130, y: 217)]),
                     to: page, tool: .highlight, draftID: draftID)
    #expect(review.draft?.id == draftID)
    #expect(review.draft?.passage.quote == "First\nSecond line")
    #expect(review.draft?.ink.isEmpty == true)
    review.chooseTool(.write)
    drawNote(in: review, on: page)
    await review.transcribe(language: .english, style: .default)
    review.saveComment()

    #expect(review.tool == .highlight)
    #expect(review.comments.first?.ink.count == 1)
    #expect(review.feedbackText()?.contains("> First\n> Second line\n\nShorten this") == true)
  }

  @Test("The PDF page receives circle, highlight, arrow, and handwriting gestures at a zoomed scale")
  func routesPointerStrokesThroughPDFView() throws {
    let url = try makePDF(pages: ["First passage"])
    defer { try? FileManager.default.removeItem(at: url) }
    let review = makeReview()
    review.open(url)
    let document = try #require(review.document)
    let page = try #require(document.page(at: 0))
    _ = NSApplication.shared
    let surface = PDFReviewDocumentView(document: document, review: review, style: .default)
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 480),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = surface
    window.isReleasedWhenClosed = false
    defer { window.close() }
    surface.autoScales = false
    surface.scaleFactor = 1.5
    surface.layoutDocumentView()
    window.displayIfNeeded()

    try sendStroke(loop(around: CGRect(x: 22, y: 224, width: 158, height: 49)),
                   page: page, surface: surface, window: window)
    #expect(review.draft?.passage.quote == "First passage")
    try sendStroke([CGPoint(x: 30, y: 200), CGPoint(x: 75, y: 190)],
                   page: page, surface: surface, window: window)
    let point = try #require(review.draft?.ink.first?.stroke.points.first)
    #expect(abs(point.x - 30) < 0.01)
    #expect(abs(point.y - 200) < 0.01)

    review.chooseTool(.arrow)
    try sendStroke([CGPoint(x: 30, y: 200), CGPoint(x: 50, y: 247)], page: page, surface: surface, window: window)
    let arrow = try #require(review.draft?.passage.anchors.first?.arrows?.first)
    #expect(abs(arrow.tip.x - 50) < 0.01)
    #expect(abs(arrow.tip.y - 247) < 0.01)
    #expect(review.draft?.passage.anchors.count == 1)
    #expect(review.draft?.ink.count == 1)

    review.cancelComment()
    review.chooseTool(.highlight)
    try sendStroke([CGPoint(x: 40, y: 247), CGPoint(x: 100, y: 247)],
                   page: page, surface: surface, window: window)
    #expect(review.draft?.passage.quote == "First passage")
    #expect(review.tool == .write)
    try sendStroke([CGPoint(x: 30, y: 200), CGPoint(x: 75, y: 190)],
                   page: page, surface: surface, window: window)
    #expect(review.draft?.ink.count == 1)
  }

  @Test("An arrow to PDF text exports the confirmed note, word and tip coordinates")
  func exportsArrowTarget() throws {
    let pdf = try makePDF(pages: ["First passage"])
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
      try? FileManager.default.removeItem(at: pdf)
      try? FileManager.default.removeItem(at: directory)
    }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let review = makeReview()
    review.open(pdf)
    let page = try #require(review.document?.page(at: 0))
    review.chooseTool(.arrow)
    let tip = CGPoint(x: 52, y: 247)
    review.addStroke(stroke([CGPoint(x: 120, y: 196), tip]), to: page, tool: .arrow, draftID: nil)
    #expect(review.draft?.passage.quote == "First")
    #expect(review.draft?.ink.isEmpty == true)
    review.updateCommentText("Spell this out.")
    review.saveComment()
    #expect(review.feedbackText()?.contains("Arrow tip: (52.0, 247.0)") == true)
    let bundle = try review.exportFeedback(to: directory)
    let data = try Data(contentsOf: bundle.appendingPathComponent("feedback.json"))
    let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let items = try #require(json["comments"] as? [[String: Any]])
    let target = try #require((items.first?["targets"] as? [[String: Any]])?.first)
    #expect(items.first?["instruction"] as? String == "Spell this out.")
    #expect(target["method"] as? String == "arrow")
    #expect(target["quote"] as? String == "First")
    #expect(target["arrowTipsInPDFPoints"] as? [[String: Double]] == [["x": 52, "y": 247]])
    #expect(target["ink"] == nil && items.first?["ink"] == nil)
  }

  @Test("Source maps link repeated phrases and figures and refuse ambiguous or outdated source locations")
  func exportsMappedSourceLinks() throws {
    let project = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let builds = project.appendingPathComponent("build")
    defer { try? FileManager.default.removeItem(at: project) }
    try FileManager.default.createDirectory(at: builds, withIntermediateDirectories: true)
    let brief = project.appendingPathComponent("brief.md")
    try Data("## Overview\nThe shared phrase\n## Rollback\nThe shared phrase\n## Steps\nMove this section\n## Figure\n".utf8)
      .write(to: brief)
    let generated = try makePDF(pages: ["The shared phrase", "The shared phrase", "Move this section", ""])
    let pdf = builds.appendingPathComponent("brief.pdf")
    try FileManager.default.moveItem(at: generated, to: pdf)
    let changed = try makePDF(pages: ["Move this section", "The shared phrase", "The shared phrase", ""])
    let revised = builds.appendingPathComponent("revised.pdf")
    try FileManager.default.moveItem(at: changed, to: revised)

    func fingerprint(_ file: URL) throws -> String {
      SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
    }
    func sidecar(_ url: URL) -> URL { url.deletingPathExtension().appendingPathExtension("writeit-map.json") }
    func writeMap(_ url: URL, entries: [(page: Int, name: String, line: Int)], path: String = "brief.md") throws {
      let checksum = try fingerprint(brief)
      let regions = entries.map { item in
        ["page": item.page, "boundsInPDFPoints": ["x": 20, "y": 100, "width": 280, "height": 170],
         "source": ["path": path, "sectionID": item.name, "line": item.line, "sourceSHA256": checksum]] as [String: Any]
      }
      let map: [String: Any] = ["version": 1, "pdfSHA256": try fingerprint(url), "regions": regions]
      try JSONSerialization.data(withJSONObject: map).write(to: sidecar(url))
    }

    let original = [(1, "overview", 1), (2, "rollback", 3), (3, "steps", 5), (4, "figure", 7)]
    try writeMap(pdf, entries: original)
    let review = makeReview()
    review.open(pdf)
    let document = try #require(review.document)
    for index in 0..<3 {
      let page = try #require(document.page(at: index))
      review.chooseTool(.select)
      review.select(page.selection(for: page.bounds(for: .cropBox)), in: document)
      review.startComment()
      review.updateCommentText("Update this passage.")
      review.saveComment()
    }
    review.chooseTool(.arrow)
    let figure = try #require(document.page(at: 3))
    review.addStroke(stroke([CGPoint(x: 25, y: 190), CGPoint(x: 155, y: 170)]), to: figure, tool: .arrow, draftID: nil)
    review.updateCommentText("Enlarge this figure.")
    review.saveComment()

    func export() throws -> (targets: [[String: Any]], markdown: String) {
      let bundle = try review.exportFeedback(to: project)
      let data = try Data(contentsOf: bundle.appendingPathComponent("feedback.json"))
      let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
      let items = try #require(json["comments"] as? [[String: Any]])
      let targets = items.flatMap { $0["targets"] as? [[String: Any]] ?? [] }
      try #require(targets.count == 4)
      return (targets, try String(contentsOf: bundle.appendingPathComponent("feedback.md"), encoding: .utf8))
    }

    let first = try export()
    #expect(first.targets.compactMap { ($0["source"] as? [String: Any])?["sectionID"] as? String }
      == ["overview", "rollback", "steps", "figure"])
    #expect(first.targets.last?["quote"] as? String == "")
    #expect(first.markdown.contains("Editable source: brief.md:7 [figure]"))
    #expect(first.targets[0]["quote"] as? String == first.targets[1]["quote"] as? String)

    try writeMap(pdf, entries: original + [(4, "second-location", 5)])
    let ambiguous = try export()
    #expect(ambiguous.targets.last?["sourceStatus"] as? String == "ambiguous")
    #expect(ambiguous.targets.last?["source"] == nil)
    try writeMap(pdf, entries: original, path: "../brief.md")
    #expect(try export().targets[0]["sourceStatus"] as? String == "invalidMap")
    try writeMap(pdf, entries: original)

    try Data("## Steps\nMove this section\n## Overview\nThe shared phrase\n## Rollback\nThe shared phrase\n".utf8).write(to: brief)
    let staleSource = try export()
    #expect(staleSource.targets[0]["sourceStatus"] as? String == "staleSource")
    #expect(staleSource.targets[0]["source"] == nil)
    #expect(staleSource.targets[0]["quote"] as? String == "The shared phrase")

    try FileManager.default.copyItem(at: sidecar(pdf), to: sidecar(revised))
    review.open(revised, carryingFeedback: true)
    #expect(try export().targets[2]["sourceStatus"] as? String == "staleMap")
    try writeMap(revised, entries: [(1, "steps", 1), (2, "overview", 3), (3, "rollback", 5)])
    let moved = try export()
    #expect(moved.targets[2]["page"] as? Int == 1)
    #expect((moved.targets[2]["source"] as? [String: Any])?["line"] as? Int == 1)
    #expect(moved.markdown.contains("Editable source: brief.md:1 [steps]"))
    #expect(moved.targets[0]["sourceStatus"] as? String == "outdatedTarget")
  }

  @Test("Nearby handwriting links to a clear line and waits for an explicit mark when ambiguous", arguments: [false, true])
  func linksNearbyHandwriting(ambiguous: Bool) async throws {
    let pdf = try makePDF(pages: ["First passage\nSecond line"])
    defer { try? FileManager.default.removeItem(at: pdf) }
    let review = makeReview()
    review.open(pdf)
    let page = try #require(review.document?.page(at: 0))
    let selection = try #require(page.selection(for: page.bounds(for: .cropBox)))
    let lines = selection.selectionsByLine().map { $0.bounds(for: page) }.sorted { $0.midY > $1.midY }
    try #require(lines.count == 2)
    let y = ambiguous ? (lines[0].minY + lines[1].maxY) / 2 : lines[0].maxY + 12
    review.chooseTool(.write)
    review.addStroke(stroke([CGPoint(x: 42, y: y), CGPoint(x: 86, y: y)]), to: page, tool: .write, draftID: nil)
    let draftID = try #require(review.draft?.id)
    await review.transcribe(language: .english, style: .default)
    #expect(review.draft?.text == "Shorten this")
    if ambiguous {
      #expect(review.draft?.passage.anchors.isEmpty == true)
      review.saveComment()
      #expect(review.comments.isEmpty)
      review.chooseTool(.highlight)
      review.addStroke(stroke([CGPoint(x: 40, y: 247), CGPoint(x: 65, y: 247)]), to: page, tool: .highlight, draftID: draftID)
      #expect(review.draft?.passage.anchors.first?.method == .highlight)
    } else {
      #expect(review.draft?.passage.quote == "First passage")
      #expect(review.draft?.passage.anchors.first?.method == .nearbyText)
    }
    #expect(review.draft?.id == draftID && review.draft?.canSave == true)
  }

  @Test("One box across a page gutter produces one annotation and accepts notes on both pages",
        arguments: [false, true])
  func groupsAGestureAcrossPages(facingPages: Bool) async throws {
    let positions = facingPages ? [CGPoint(x: 230, y: 240), CGPoint(x: 36, y: 240)]
      : [CGPoint(x: 36, y: 40), CGPoint(x: 36, y: 240)]
    let url = try makePDF(pages: ["First edge", "Second edge"], positions: positions)
    defer { try? FileManager.default.removeItem(at: url) }
    let review = makeReview()
    review.open(url)
    let document = try #require(review.document)
    let first = try #require(document.page(at: 0))
    let second = try #require(document.page(at: 1))
    _ = NSApplication.shared
    let surface = PDFReviewDocumentView(document: document, review: review, style: .default)
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 850, height: 720),
                         styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = surface
    defer { window.close() }
    surface.displayMode = facingPages ? .twoUpContinuous : .singlePageContinuous
    surface.autoScales = false
    surface.scaleFactor = 1
    surface.layoutDocumentView()
    window.displayIfNeeded()

    let firstRect = surface.convert(CGRect(x: positions[0].x - 14, y: positions[0].y - 12, width: 132, height: 45), from: first)
    let secondRect = surface.convert(CGRect(x: positions[1].x - 14, y: positions[1].y - 12, width: 132, height: 45), from: second)
    let bounds = firstRect.union(secondRect)
    let a = CGPoint(x: bounds.minX, y: bounds.minY)
    let b = CGPoint(x: bounds.maxX, y: bounds.minY)
    let c = CGPoint(x: bounds.maxX, y: bounds.maxY)
    let d = CGPoint(x: bounds.minX, y: bounds.maxY)
    // Extra samples at the corners mirror a physical pen slowing down before turning.
    let path = [a, b, b, c, c, d, d, a, a, a, a]
    try sendViewStroke(path, surface: surface, window: window)
    let draft = try #require(review.draft)
    #expect(draft.passage.pageNumbers == [1, 2])
    #expect(draft.passage.anchors.map(\.quote) == ["First edge", "Second edge"])

    let start = surface.convert(CGPoint(x: 205, y: 140), from: first)
    let end = surface.convert(CGPoint(x: 205, y: 140), from: second)
    try sendViewStroke([start, end, end, end], surface: surface, window: window)
    #expect(review.draft?.ink.map(\.page) == [1, 2])
    let pieces = try #require(review.draft?.ink)
    #expect(Set(pieces.map(\.stroke.id)).count == 1)
    let erased = try #require(pieces.first?.stroke.points.first?.position)
    review.chooseTool(.erase)
    review.addStroke(stroke([erased]), to: first, tool: .erase, draftID: draft.id)
    #expect(review.draft?.ink.isEmpty == true)
    review.undo()
    #expect(review.draft?.ink.map(\.page) == [1, 2])
    await review.transcribe(language: .english, style: .default)
    #expect(review.draft?.text == "Shorten this\n\nShorten this")
    review.saveComment()
    #expect(review.comments.map(\.id) == [draft.id])
    #expect(review.feedbackText()?.contains("### Page 1") == true)
    #expect(review.feedbackText()?.contains("### Page 2") == true)
  }

  @Test("Erasing and undoing apply to whole marks and handwriting strokes")
  func erasesAndRestoresReviewChanges() throws {
    let url = try makePDF(pages: ["First passage"])
    defer { try? FileManager.default.removeItem(at: url) }
    let review = makeReview()
    review.open(url)
    let page = try #require(review.document?.page(at: 0))
    let outline = loop(around: CGRect(x: 22, y: 224, width: 158, height: 49))
    review.addStroke(stroke(outline), to: page, tool: .circle, draftID: nil)
    let id = try #require(review.draft?.id)
    drawNote(in: review, on: page)
    review.chooseTool(.erase)
    review.addStroke(stroke([CGPoint(x: 60, y: 37.5)]), to: page, tool: .erase, draftID: id)
    #expect(review.draft?.ink.isEmpty == true)
    review.undo()
    #expect(review.draft?.ink.count == 1)

    review.updateCommentText("Review this.")
    review.saveComment()
    review.chooseTool(.erase)
    review.addStroke(stroke(outline.prefix(1)), to: page, tool: .erase, draftID: nil)
    #expect(review.comments.isEmpty)
    review.undo()
    #expect(review.comments.map(\.id) == [id])
  }

  @Test("Recovery is encrypted and follows identical PDF bytes, even after renaming")
  func recoversDraftByFingerprint() throws {
    let url = try makePDF(pages: ["First passage"])
    let moved = url.appendingPathExtension("renamed.pdf")
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer {
      try? FileManager.default.removeItem(at: url)
      try? FileManager.default.removeItem(at: moved)
      try? FileManager.default.removeItem(at: temp)
    }
    let store = PDFReviewStore(directory: temp.appendingPathComponent("reviews"), key: SymmetricKey(size: .bits256))
    let review = makeReview(store: store)
    review.open(url)
    let page = try #require(review.document?.page(at: 0))
    review.addStroke(stroke(loop(around: CGRect(x: 22, y: 224, width: 158, height: 49))),
                     to: page, tool: .circle, draftID: nil)
    drawNote(in: review, on: page)
    review.updateCommentText("Recover this private note.")
    let fingerprint = try #require(review.revision)
    let sealed = try Data(contentsOf: store.directory.appendingPathComponent(fingerprint).appendingPathExtension("sealed"))
    #expect(sealed.range(of: Data("Recover this private note.".utf8)) == nil)
    try FileManager.default.copyItem(at: url, to: moved)

    let reopened = makeReview(store: store)
    reopened.open(moved)
    #expect(reopened.revision == fingerprint)
    #expect(reopened.draft?.text == "Recover this private note.")
    #expect(reopened.draft?.ink.count == 1)
    reopened.saveComment()
    review.updateCommentText("A stale write")
    #expect(review.storageMessage != nil)
    #expect(try store.load(revision: fingerprint)?.snapshot.comments.first?.text == "Recover this private note.")
    review.reloadSavedReview()
    #expect(review.storageMessage == nil)
    #expect(review.comments.first?.text == "Recover this private note.")
    try reopened.eraseLocalReviews()
    #expect(try store.load(revision: fingerprint) == nil)
    #expect(reopened.document == nil)
  }

  @Test("A revision carries unique text to its new page and leaves ambiguous anchors unresolved")
  func reattachesAcrossRevisions() throws {
    let oldPDF = try makePDF(pages: ["Original anchor", "Repeated text"])
    let revised = try makePDF(pages: ["Repeated text", "Original anchor", "Repeated text"])
    defer {
      try? FileManager.default.removeItem(at: oldPDF)
      try? FileManager.default.removeItem(at: revised)
    }
    let review = makeReview()
    review.open(oldPDF)
    let oldRevision = try #require(review.revision)
    let original = try #require(review.document)
    for index in 0..<2 {
      let page = try #require(original.page(at: index))
      review.select(page.selection(for: page.bounds(for: .mediaBox)), in: original)
      review.startComment()
      review.updateCommentText("Edit item \(index + 1)")
      review.saveComment()
    }
    let ids = review.comments.map(\.id)
    review.open(revised, carryingFeedback: true)
    #expect(review.revision != oldRevision)
    #expect(review.comments.map(\.id) == ids)
    #expect(review.comments.first?.passage.anchors.first?.page == 2)
    #expect(review.comments.first?.passage.anchors.first?.revision == review.revision)
    #expect(review.comments.last?.passage.anchors.first?.revision == oldRevision)
    #expect(review.feedbackText()?.contains("Unresolved target, page 2 of PDF SHA-256 \(oldRevision)") == true)
  }

  @Test("A review can jump to each resolved target and repair one unresolved target without replacing its comment")
  func navigatesAndRepairsGroupedFeedback() throws {
    let oldPDF = try makePDF(pages: ["Keep this anchor", "Old wording"])
    let newPDF = try makePDF(pages: ["Keep this anchor", "New wording"])
    defer {
      try? FileManager.default.removeItem(at: oldPDF)
      try? FileManager.default.removeItem(at: newPDF)
    }
    let review = makeReview()
    review.open(oldPDF)
    let original = try #require(review.document)
    let grouping = PDFSelection(document: original)
    for number in 0..<2 {
      let page = try #require(original.page(at: number))
      grouping.add(try #require(page.selection(for: page.bounds(for: .mediaBox))))
    }
    review.select(grouping, in: original)
    review.startComment()
    review.updateCommentText("Align the language on both pages.")
    review.saveComment()
    let id = try #require(review.comments.first?.id)

    review.open(newPDF, carryingFeedback: true)
    let revised = try #require(review.document)
    review.jumpToAnchor(commentID: id, index: 0)
    let firstJump = try #require(review.jump)
    #expect(firstJump.page == 1)
    #expect(firstJump.bounds?.isEmpty == false)
    review.jumpToAnchor(commentID: id, index: 1)
    #expect(review.jump?.id == firstJump.id)

    review.beginReanchoring(commentID: id, index: 1)
    #expect(review.tool == .select)
    let day = try #require(revised.page(at: 1))
    review.select(day.selection(for: day.bounds(for: .mediaBox)), in: revised)
    review.useSelectionForReanchor()
    #expect(review.reanchor == nil)
    #expect(review.comments.first?.id == id)
    #expect(review.comments.first?.passage.anchors.map(\.quote) == ["Keep this anchor", "New wording"])
    #expect(review.jump?.page == 2)

    _ = NSApplication.shared
    let view = PDFReviewDocumentView(document: revised, review: review, style: .default)
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 500, height: 260),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    defer { window.close() }
    view.autoScales = false
    view.scaleFactor = 1
    view.layoutDocumentView()
    view.navigate(to: review.jump)
    #expect(view.currentPage === day)

    review.undo()
    #expect(review.comments.first?.passage.anchors.last?.quote == "Old wording")
    #expect(review.comments.first?.passage.anchors.last?.revision != review.revision)
  }

  @Test("Exported feedback and imported agent reports keep the reviewer in charge of verification")
  func exchangesFeedbackAcrossRevisions() throws {
    let initial = try makePDF(pages: ["Target words"])
    let updated = try makePDF(pages: ["New opening", "Target words"])
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
      try? FileManager.default.removeItem(at: initial)
      try? FileManager.default.removeItem(at: updated)
      try? FileManager.default.removeItem(at: directory)
    }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let store = PDFReviewStore(directory: directory.appendingPathComponent("reviews"), key: SymmetricKey(size: .bits256))
    let review = makeReview(store: store)
    review.open(initial)
    let sourceRevision = try #require(review.revision)
    let document = try #require(review.document)
    let page = try #require(document.page(at: 0))
    review.select(page.selection(for: page.bounds(for: .mediaBox)), in: document)
    review.startComment()
    review.updateCommentText("Keep the résumé caption visible.")
    review.saveComment()
    let id = try #require(review.comments.first?.id)
    #expect(review.reviewQueue(matching: " CAPTION resume ").otherFeedback.map(\.id) == [id])
    #expect(review.reviewQueue(matching: "Target words").isEmpty)

    let bundle = try review.exportFeedback(to: directory)
    review.rememberProjectFolder(directory)
    let returnedPDF = bundle.appendingPathComponent("revised.pdf")
    try FileManager.default.copyItem(at: updated, to: returnedPDF)
    let markdown = try String(contentsOf: bundle.appendingPathComponent("feedback.md"), encoding: .utf8)
    #expect(markdown.contains("response.json"))
    let jsonData = try Data(contentsOf: bundle.appendingPathComponent("feedback.json"))
    let json = try #require(try JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
    #expect(json["version"] as? Int == 1)
    #expect(json["pdfSHA256"] as? String == sourceRevision)
    let items = try #require(json["comments"] as? [[String: Any]])
    #expect(items.first?["annotationID"] as? String == id.uuidString)
    #expect(items.first?["state"] as? String == "open")
    #expect((items.first?["targets"] as? [[String: Any]])?.first?["quote"] as? String == "Target words")

    let resultRevision = SHA256.hash(data: try Data(contentsOf: returnedPDF)).map { String(format: "%02x", $0) }.joined()
    let clarification = PDFReviewAgentUpdate(annotationID: id, status: .needsClarification, note: "Which caption?")
    let report = PDFReviewAgentReport(version: 1, reviewedPDFSHA256: sourceRevision,
                                      resultPDFSHA256: resultRevision, updates: [clarification])
    let file = bundle.appendingPathComponent("response.json")
    #expect(throws: PDFReviewExchangeError.missingReply) { try review.openReturnedRevision(returnedPDF) }
    let wrongResult = PDFReviewAgentReport(version: 1, reviewedPDFSHA256: sourceRevision,
                                           resultPDFSHA256: sourceRevision, updates: [clarification])
    try JSONEncoder().encode(wrongResult).write(to: file)
    #expect(throws: PDFReviewExchangeError.wrongRevision) { try review.openReturnedRevision(returnedPDF) }
    #expect(review.revision == sourceRevision)
    #expect(review.comments.first?.reviewState(in: sourceRevision) == .open)
    try JSONEncoder().encode(report).write(to: file)
    #expect(try review.openReturnedRevision(returnedPDF) == 1)
    #expect(review.projectFolder == directory)
    #expect(review.comments.first?.reviewState(in: resultRevision) == .needsClarification)
    #expect(review.reviewQueue().attentionIDs == [id])
    #expect(review.focusedCommentID == id)
    #expect(review.jump?.page == 2)

    let addressed = PDFReviewAgentUpdate(annotationID: id, status: .addressed, note: "Moved the caption up.")
    let unknown = PDFReviewAgentUpdate(annotationID: UUID(), status: .addressed, note: nil)
    #expect(throws: PDFReviewExchangeError.unknownAnnotation) {
      try review.applyAgentReport(PDFReviewAgentReport(version: 1, reviewedPDFSHA256: sourceRevision,
        resultPDFSHA256: resultRevision, updates: [addressed, unknown]))
    }
    #expect(review.comments.first?.reviewState(in: resultRevision) == .needsClarification)
    #expect(throws: PDFReviewExchangeError.wrongRevision) {
      try review.applyAgentReport(PDFReviewAgentReport(version: 1, reviewedPDFSHA256: sourceRevision,
        resultPDFSHA256: sourceRevision, updates: [addressed]))
    }
    #expect(try review.applyAgentReport(PDFReviewAgentReport(version: 1, reviewedPDFSHA256: sourceRevision,
      resultPDFSHA256: resultRevision, updates: [addressed])) == 1)
    #expect(review.comments.first?.reviewState(in: resultRevision) == .agentAddressed)
    review.verifyComment(id)
    #expect(review.reviewQueue().attentionIDs.isEmpty)
    #expect(try review.applyAgentReport(report) == 0)

    let reopened = makeReview(store: store)
    reopened.open(updated)
    #expect(reopened.projectFolder == directory)
    #expect(reopened.comments.first?.reviewState(in: resultRevision) == .verified)
    reopened.reopenComment(id)
    #expect(reopened.comments.first?.reviewState(in: resultRevision) == .open)
    reopened.undo()
    let third = try makePDF(pages: ["Entirely different passage"])
    defer { try? FileManager.default.removeItem(at: third) }
    reopened.open(third, carryingFeedback: true)
    #expect(reopened.comments.first?.verificationRevision == resultRevision)
    #expect(reopened.comments.first?.reviewState(in: reopened.revision) != .verified)
    #expect(reopened.focusedCommentID == id)
    #expect(reopened.jump == nil)
    #expect(reopened.feedbackText()?.contains("Verified on previous PDF SHA-256: \(resultRevision)") == true)
    reopened.verifyComment(id)
    #expect(reopened.comments.first?.verificationRevision == resultRevision)

    let archive = try #require(try store.load(revision: resultRevision))
    var legacy = archive.snapshot
    legacy.comments[0].reviewerVerified = true
    legacy.comments[0].reviewerVerifiedRevision = nil
    _ = try store.save(legacy, revision: resultRevision, replacing: archive.generation)
    reopened.open(updated)
    #expect(reopened.comments.first?.verificationRevision == nil)
    #expect(reopened.reviewQueue().attentionIDs == [id])
    #expect(reopened.feedbackText()?.contains("Previous verification needs recheck.") == true)
  }

  @Test("Agent marks are recovered locally, reviewed individually, and exported as text")
  func reviewsAgentMarks() throws {
    let original = try makePDF(pages: ["Target words"])
    let revised = try makePDF(pages: ["New opening", "Target words"])
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
      try? FileManager.default.removeItem(at: original)
      try? FileManager.default.removeItem(at: revised)
      try? FileManager.default.removeItem(at: directory)
    }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let store = PDFReviewStore(directory: directory.appendingPathComponent("reviews"), key: SymmetricKey(size: .bits256))
    let review = makeReview(store: store)
    review.open(original)
    let revision = try #require(review.revision)
    let noteID = UUID()
    let inkID = UUID()
    let file = directory.appendingPathComponent("agent-marks.json")
    try Data("""
      {
        "version": 1, "pdfSHA256": "\(revision)", "proposals": [
          { "annotationID": "\(noteID)", "page": 1, "text": "Read this first.",
            "target": {"x": 30, "y": 227, "width": 140, "height": 36} },
          { "annotationID": "\(inkID)", "page": 1, "text": "Move this to the opening.",
            "target": {"x": 30, "y": 227, "width": 140, "height": 36},
            "strokes": [[{"x": 190, "y": 215}, {"x": 170, "y": 240}]] }
        ]
      }
      """.utf8).write(to: file)
    let batch = try PDFReviewExchange.readProposals(from: file)
    #expect(try review.importAgentMarks(batch) == 2)
    #expect(review.jump?.bounds == CGRect(x: 30, y: 227, width: 140, height: 36))
    #expect(review.feedbackText() == nil)

    let reopened = makeReview(store: store)
    reopened.open(original)
    #expect(reopened.pendingAgentMarks.map(\.id) == [noteID, inkID])
    #expect(reopened.pendingAgentMarks.last?.agentInk?.first?.map(\.position) == [
      CGPoint(x: 190, y: 215), CGPoint(x: 170, y: 240),
    ])
    reopened.dismissAgentMark(noteID)
    reopened.acceptAgentMark(inkID, text: "Move this to the lead paragraph.")
    #expect(reopened.pendingAgentMarks.isEmpty)
    #expect(reopened.comments.first?.agentInk?.isEmpty == true)
    reopened.undo()
    #expect(reopened.pendingAgentMarks.map(\.id) == [inkID])
    reopened.acceptAgentMark(inkID, text: "Move this to the opening.")
    #expect(reopened.comments.first?.agentInk?.count == 1)
    #expect(reopened.feedbackText()?.contains("Author: Agent") == true)
    let bundle = try reopened.exportFeedback(to: directory)
    let data = try Data(contentsOf: bundle.appendingPathComponent("feedback.json"))
    let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let items = try #require(json["comments"] as? [[String: Any]])
    #expect(items.count == 1)
    #expect(items.first?["author"] as? String == "agent")
    #expect(items.first?["instruction"] as? String == "Move this to the opening.")
    #expect(items.first?["strokes"] == nil)

    let persisted = makeReview(store: store)
    persisted.open(original)
    #expect(try persisted.importAgentMarks(batch) == 0)
    #expect(persisted.pendingAgentMarks.isEmpty)
    persisted.open(revised, carryingFeedback: true)
    #expect(throws: PDFReviewExchangeError.wrongProposalRevision) { try persisted.importAgentMarks(batch) }
    #expect(persisted.comments.first?.passage.pageNumbers == [2])
    #expect(persisted.comments.first?.isAgentAuthored == true)
    #expect(persisted.comments.first?.agentInk?.isEmpty == true)
  }

  @Test("An invalid agent mark leaves the entire batch unapplied")
  func rejectsInvalidAgentGeometry() throws {
    let url = try makePDF(pages: ["Target words"])
    defer { try? FileManager.default.removeItem(at: url) }
    let review = makeReview()
    review.open(url)
    let revision = try #require(review.revision)
    let target = PDFReviewExchange.Bounds(CGRect(x: 36, y: 227, width: 120, height: 36))
    let valid = PDFReviewAgentProposals.Proposal(annotationID: UUID(), page: 1, text: "Valid note",
                                                 target: target, strokes: nil)
    let bad = PDFReviewAgentProposals.Proposal(annotationID: UUID(), page: 1, text: "Out of bounds",
      target: target, strokes: [[PDFReviewAgentInkPoint(x: 30, y: 250), PDFReviewAgentInkPoint(x: 370, y: 260)]])
    #expect(throws: PDFReviewExchangeError.invalidProposal(bad.annotationID)) {
      try review.importAgentMarks(PDFReviewAgentProposals(version: 1, pdfSHA256: revision, proposals: [valid, bad]))
    }
    #expect(review.pendingAgentMarks.isEmpty)
    #expect(!review.canUndo)
    #expect(try review.importAgentMarks(PDFReviewAgentProposals(version: 1, pdfSHA256: revision, proposals: [valid])) == 1)
    review.undo()
    #expect(review.pendingAgentMarks.isEmpty)
    #expect(review.comments.isEmpty)
  }

  private func sendStroke(_ points: [CGPoint], page: PDFPage, surface: PDFReviewDocumentView, window: NSWindow) throws {
    try sendViewStroke(points.map { surface.convert($0, from: page) }, surface: surface, window: window)
  }

  private func sendViewStroke(_ points: [CGPoint], surface: PDFReviewDocumentView, window: NSWindow) throws {
    func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
      try #require(NSEvent.mouseEvent(
        with: type, location: surface.convert(point, to: nil),
        modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
        eventNumber: 0, clickCount: 1, pressure: 1
      ))
    }
    let down = try event(.leftMouseDown, at: try #require(points.first))
    let hit = surface.superview?.convert(down.locationInWindow, from: nil) ?? down.locationInWindow
    let target = try #require(surface.hitTest(hit) as? PDFReviewPageInkView)
    target.mouseDown(with: down)
    for point in points.dropFirst() {
      target.mouseDragged(with: try event(.leftMouseDragged, at: point))
    }
    target.mouseUp(with: try event(.leftMouseUp, at: try #require(points.last)))
  }

  private func drawNote(in review: PDFReviewModel, on page: PDFPage) {
    review.addStroke(stroke([CGPoint(x: 20, y: 20), CGPoint(x: 100, y: 55)]),
                     to: page, tool: .write, draftID: review.draft?.id)
  }

  private func stroke(_ points: some Sequence<CGPoint>) -> InkStroke {
    InkStroke(points: points.enumerated().map { index, point in
      InkPoint(x: point.x, y: point.y, pressure: 0.5, timestamp: TimeInterval(index))
    })
  }

  private func loop(around bounds: CGRect) -> [CGPoint] {
    (0...36).map { step in
      let angle = CGFloat(step) * 2 * .pi / 36
      return CGPoint(x: bounds.midX + cos(angle) * bounds.width / 2,
                     y: bounds.midY + sin(angle) * bounds.height / 2)
    }
  }

  private func makePDF(pages: [String], positions: [CGPoint]? = nil) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
    var mediaBox = CGRect(x: 0, y: 0, width: 360, height: 300)
    let context = try #require(CGContext(url as CFURL, mediaBox: &mediaBox, nil))
    for (pageIndex, text) in pages.enumerated() {
      context.beginPDFPage(nil)
      for (index, content) in text.components(separatedBy: "\n").enumerated() {
        let line = CTLineCreateWithAttributedString(NSAttributedString(
          string: content, attributes: [.font: NSFont.systemFont(ofSize: 18)]
        ))
        let origin = positions?[pageIndex] ?? CGPoint(x: 36, y: 240)
        context.textPosition = CGPoint(x: origin.x, y: origin.y - CGFloat(index) * 30)
        CTLineDraw(line, context)
      }
      context.endPDFPage()
    }
    context.closePDF()
    return url
  }
}

private struct StubPDFReviewVision: VisionTextRecognizing {
  let candidates: [RecognizedTextLine]

  func recognize(image: CGImage, languageIdentifiers: [String], customWords: [String], includesLayout: Bool) throws -> [RecognizedTextLine] {
    candidates
  }
}

private actor PDFSkillTransport: AICleanupRequesting {
  private var replies: [String]
  private(set) var requests: [URLRequest] = []

  init(_ replies: [String]) {
    self.replies = replies
  }

  func data(for request: URLRequest) async throws -> AICleanupHTTPResponse {
    requests.append(request)
    guard !replies.isEmpty else { throw URLError(.badServerResponse) }
    let body = ["choices": [["message": ["content": replies.removeFirst()]]]]
    return AICleanupHTTPResponse(data: try JSONSerialization.data(withJSONObject: body), statusCode: 200)
  }
}
