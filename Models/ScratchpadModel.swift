import AppKit
import Combine

@MainActor
final class ScratchpadModel: ObservableObject {
  struct InkReview: Identifiable {
    let id = UUID()
    let selection: CGRect
    let bounds: CGRect
    let strokes: [InkStroke]
    let png: Data
    var suggestion: String?
    var status = "Checking the cropped ink on this Mac…"
    var isChecking = true
  }

  enum ReviewRoute {
    case detail
    case localModel
    case cloud(String)
  }

  private struct Snapshot {
    let strokes: [InkStroke]
    let resolutions: [ScratchpadInkResolution]
    let flowchartCorrections: [String: FlowchartNodeCorrection]
  }

  private var reviewTask: Task<Void, Never>?
  let session = CaptureSession()
  @Published private(set) var text = ""
  @Published private(set) var document = ScratchpadDocument()
  @Published private(set) var diagrams: CaptureRecognitionPipeline.Diagrams?
  @Published private var flowchartCorrections: [String: FlowchartNodeCorrection] = [:]
  @Published private(set) var isUpdating = false
  @Published private(set) var message: String?
  @Published private(set) var inkReview: InkReview?
  @Published private(set) var needsReview: CGRect?
  @Published private(set) var pages: [UUID]
  @Published private(set) var activePageID: UUID
  @Published private(set) var isNotebookReady: Bool
  @Published private(set) var storageMessage: String?
  @Published private var undoSnapshots: [Snapshot] = []
  private var undoByPage: [UUID: [Snapshot]] = [:]
  private var resolutions: [ScratchpadInkResolution] = []
  private var temporaryPages: [UUID: ScratchpadPage] = [:]
  private var lastSavedPage: ScratchpadPage
  private var generation: UUID?
  private let store: ScratchpadStore?
  private var saveTask: Task<Void, Never>?
  private let recognition: CaptureRecognitionPipeline
  private let recognizesDiagrams: Bool
  private var updateTask: Task<Void, Never>?
  private var recognizesMath = false

  var canUndo: Bool { !undoSnapshots.isEmpty }
  var flowchart: FlowchartDiagram? {
    guard var diagram = diagrams?.flowchart else { return nil }
    for index in diagram.nodes.indices {
      guard let correction = flowchartCorrections[diagram.nodes[index].id] else { continue }
      if let shape = correction.shape { diagram.nodes[index].shape = shape }
      if let label = correction.label { diagram.nodes[index].label = label }
    }
    return diagram
  }
  var cloudBackends: [RecognitionBackendCapabilities] {
    recognition.recognitionRegistry.availableBackends.filter { !$0.isLocal }
  }
  private var unreadInk: [InkStroke] {
    let resolved = Set(resolutions.flatMap(\.strokeIDs))
    return session.strokes.filter { !resolved.contains($0.id) }
  }

  init(recognition: CaptureRecognitionPipeline, store: ScratchpadStore? = nil, recognizesDiagrams: Bool = true) {
    let first = ScratchpadPage()
    self.recognition = recognition
    self.store = store
    self.recognizesDiagrams = recognizesDiagrams
    pages = [first.id]
    activePageID = first.id
    lastSavedPage = first
    isNotebookReady = store == nil
    session.canvasSize = first.canvasSize
    session.transition(to: .opening)
    session.transition(to: .drawing)
    session.onStrokeStarted = { [weak self] in
      self?.saveTask?.cancel()
      self?.rememberInk()
      self?.dismissInkReview()
      self?.beginUpdate()
    }
    session.onStrokeFinished = { [weak self] in self?.refresh() }
  }

  func openNotebook() {
    guard !isNotebookReady else { return }
    do {
      let notebook = try store?.load()
      isNotebookReady = true
      storageMessage = nil
      if let notebook { activate(notebook.active.page, pages: notebook.pages, generation: notebook.active.generation) }
    } catch {
      storageMessage = storageErrorMessage(error, default: "The saved Scratchpad could not be opened.")
    }
  }

  func addPage() {
    guard isNotebookReady, saveActivePage(force: true) else { return }
    let page = ScratchpadPage()
    do {
      if let store {
        let notebook = try store.addPage(page)
        activate(notebook.active.page, pages: notebook.pages, generation: notebook.active.generation)
      } else {
        activate(page, pages: pages + [page.id], generation: nil)
      }
    } catch {
      storageMessage = storageErrorMessage(error, default: "WriteIt couldn’t add a Scratchpad page.")
    }
  }

  func openPage(_ id: UUID) {
    guard isNotebookReady, id != activePageID, pages.contains(id), saveActivePage() else { return }
    do {
      if let store {
        let notebook = try store.openPage(id)
        activate(notebook.active.page, pages: notebook.pages, generation: notebook.active.generation)
      } else {
        let page = temporaryPages[id] ?? ScratchpadPage(id: id)
        activate(page, pages: pages, generation: nil)
      }
    } catch {
      storageMessage = storageErrorMessage(error, default: "WriteIt couldn’t open that Scratchpad page.")
    }
  }

  func flush() { _ = saveActivePage() }

  func retryStorage() {
    if isNotebookReady { flush() }
    else { openNotebook() }
  }

  func eraseNotebook() throws {
    try store?.erase()
    saveTask?.cancel()
    saveTask = nil
    undoSnapshots = []
    undoByPage = [:]
    temporaryPages = [:]
    isNotebookReady = true
    let first = ScratchpadPage()
    activate(first, pages: [first.id], generation: nil)
  }

  private func activate(_ page: ScratchpadPage, pages: [UUID], generation: UUID?) {
    saveTask?.cancel()
    saveTask = nil
    dismissInkReview()
    undoByPage[activePageID] = undoSnapshots.isEmpty ? nil : undoSnapshots
    undoSnapshots = undoByPage.removeValue(forKey: page.id) ?? []
    self.pages = pages
    activePageID = page.id
    self.generation = generation
    lastSavedPage = page
    session.canvasSize = page.canvasSize
    session.strokes = page.strokes
    resolutions = page.resolutions
    flowchartCorrections = page.flowchartCorrections ?? [:]
    text = ""
    document = ScratchpadDocument()
    diagrams = nil
    storageMessage = nil
    refresh(immediately: true)
  }

  private func scheduleAutosave() {
    guard store != nil else { return }
    saveTask?.cancel()
    saveTask = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(250)) }
      catch { return }
      guard !Task.isCancelled else { return }
      self?.flush()
    }
  }

  private func saveActivePage(force: Bool = false) -> Bool {
    guard isNotebookReady else { return false }
    saveTask?.cancel()
    saveTask = nil
    let page = ScratchpadPage(
      id: activePageID, canvasSize: session.canvasSize, strokes: session.strokes, resolutions: resolutions,
      flowchartCorrections: flowchartCorrections.isEmpty ? nil : flowchartCorrections)
    guard let store else {
      temporaryPages[page.id] = page
      return true
    }
    if page == lastSavedPage && (!force || generation != nil) {
      storageMessage = nil
      return true
    }
    do {
      generation = try store.save(page, replacing: generation).generation
      lastSavedPage = page
      storageMessage = nil
      return true
    } catch {
      storageMessage = storageErrorMessage(error, default: "WriteIt couldn’t autosave the current page.")
      return false
    }
  }

  private func storageErrorMessage(_ error: Error, default fallback: String) -> String {
    (error as? ScratchpadStorageError)?.errorDescription ?? fallback
  }

  func fitCanvas(to viewport: CGSize) {
    let size = CGSize(
      width: max(viewport.width.rounded(.down), session.canvasSize.width),
      height: max(viewport.height.rounded(.down), session.canvasSize.height))
    if size != session.canvasSize { session.canvasSize = size }
  }

  func setMathRecognition(_ enabled: Bool) {
    guard recognizesMath != enabled else { return }
    recognizesMath = enabled
    refresh(immediately: true)
  }

  func clear() {
    guard !session.strokes.isEmpty else { return }
    rememberInk()
    session.clear()
    resolutions = []
    dismissInkReview()
    refresh()
  }

  func undo() {
    guard let snapshot = undoSnapshots.popLast() else { return }
    session.strokes = snapshot.strokes
    resolutions = snapshot.resolutions
    flowchartCorrections = snapshot.flowchartCorrections
    dismissInkReview()
    refresh()
  }

  func erase(_ points: [CGPoint]) {
    guard let mask = Self.strokeMask(points, width: 18) else { return }
    let remaining = session.strokes.filter { stroke in
      guard let outline = Self.strokeMask(
        stroke.points.map { CGPoint(x: $0.x, y: $0.y) },
        width: recognition.preferences.inkStyle.baseWidth)
      else { return true }
      return !mask.intersects(outline)
    }
    guard remaining.count != session.strokes.count else { return }
    rememberInk()
    session.strokes = remaining
    dismissInkReview()
    refresh()
  }

  func refresh(immediately: Bool = false) {
    beginUpdate()
    resolutions.removeAll { selection(in: $0.selection).map(\.id) != $0.strokeIDs }
    if !flowchartCorrections.isEmpty {
      let strokeIDs = Set(session.strokes.map(\.id))
      flowchartCorrections = flowchartCorrections.filter { strokeIDs.isSuperset(of: $0.value.strokeIDs) }
    }
    scheduleAutosave()
    guard !session.strokes.isEmpty else {
      text = ""
      document = ScratchpadDocument()
      diagrams = nil
      isUpdating = false
      return
    }
    updateTask = Task { [weak self] in
      do {
        if !immediately { try await Task.sleep(for: .milliseconds(650)) }
        await self?.recognizeInk()
      } catch is CancellationError {
        // A newer ink edit superseded the preview.
      } catch {
        self?.finishWithError(error)
      }
    }
  }

  func correctFlowchartNode(_ id: String, shape: FlowchartNodeShape?, label: String?) {
    guard !isUpdating, let detected = diagrams?.flowchart?.nodes.first(where: { $0.id == id }) else { return }
    let shape = shape == detected.shape ? nil : shape
    let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines)
    let label = trimmed == detected.label || trimmed?.isEmpty == true ? nil : trimmed
    let updated = shape == nil && label == nil ? nil : FlowchartNodeCorrection(
      strokeIDs: detected.strokeIDs, shape: shape, label: label)
    guard flowchartCorrections[id] != updated else { return }
    rememberInk()
    flowchartCorrections[id] = updated
    scheduleAutosave()
  }

  func reviewInk(in rect: CGRect) {
    let selected = selection(in: rect)
    guard let bounds = Self.bounds(of: selected) else {
      message = "Drag around the complete strokes you want to review."
      return
    }
    let padding = max(8, min(bounds.height, 48) * 0.6)
    let crop = bounds.insetBy(dx: -padding, dy: -padding)
    let translated = selected.map { stroke in
      InkStroke(id: stroke.id, points: stroke.points.map { point in
        var shifted = point
        shifted.x -= crop.minX
        shifted.y -= crop.minY
        return shifted
      })
    }
    let scale = min(5, 640 / max(crop.width, crop.height))
    let size = CGSize(width: crop.width * scale, height: crop.height * scale)
    guard let data = CaptureSession.renderedImageData(
      strokes: translated, canvasSize: crop.size, style: recognition.preferences.inkStyle, outputSize: size),
      let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
    else {
      message = RecognitionError.invalidImage.errorDescription
      return
    }
    dismissInkReview()
    inkReview = InkReview(selection: rect, bounds: bounds, strokes: selected, png: png)
    retryInkReview(.detail)
  }

  func retryInkReview(_ route: ReviewRoute, reviewID: UUID? = nil) {
    guard let review = inkReview, reviewID == nil || reviewID == review.id else { return }
    if case .cloud = route, reviewID != review.id { return }
    reviewTask?.cancel()
    inkReview?.isChecking = true
    inkReview?.status = switch route {
    case .detail: "Checking the cropped ink on this Mac…"
    case .localModel: "Reading the crop with the local handwriting model…"
    case .cloud: "Reading the crop with the selected cloud provider…"
    }
    reviewTask = Task { [weak self] in
      guard let self else { return }
      do {
        let result = try await self.readReview(review, via: route)
        try Task.checkCancellation()
        guard self.inkReview?.id == review.id else { return }
        let suggestion = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !suggestion.isEmpty else { throw RecognitionError.noText }
        self.inkReview?.suggestion = suggestion
        self.inkReview?.status = "Check the suggested text against the crop."
      } catch {
        guard !Task.isCancelled, self.inkReview?.id == review.id else { return }
        self.inkReview?.status = AppErrorPresentation.recognition(error).message
      }
      self.inkReview?.isChecking = false
      self.reviewTask = nil
    }
  }

  func resolveInkReview(asImage: Bool, text: String? = nil) {
    guard let review = inkReview, !review.isChecking,
      selection(in: review.selection) == review.strokes
    else { return }
    let correctedText = (text ?? review.suggestion ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard asImage || !correctedText.isEmpty else { return }
    rememberInk()
    let selected = Set(review.strokes.map(\.id))
    resolutions.removeAll { $0.strokeIDs.contains(where: selected.contains) }
    let content: ScratchpadInkResolution.Content = asImage ? .image(review.png) : .text(correctedText)
    resolutions.append(ScratchpadInkResolution(
      id: review.id, selection: review.selection, bounds: review.bounds,
      strokeIDs: review.strokes.map(\.id), content: content))
    dismissInkReview()
    refresh(immediately: true)
  }

  func dismissInkReview() {
    reviewTask?.cancel()
    reviewTask = nil
    inkReview = nil
  }

  private func readReview(_ review: InkReview, via route: ReviewRoute) async throws -> RecognitionResult {
    try Task.checkCancellation()
    let cloud: Bool
    let backend: RecognitionBackendCapabilities
    switch route {
    case .detail, .localModel:
      cloud = false
      guard let local = recognition.recognitionRegistry.availableBackends.first(where: \.isLocal) else {
        throw RecognitionError.unavailable("An on-device recognizer is unavailable.")
      }
      backend = local
    case .cloud(let identifier):
      cloud = true
      guard let provider = cloudBackends.first(where: { $0.identifier == identifier }) else {
        throw RecognitionError.unavailable("The selected cloud provider is unavailable.")
      }
      backend = provider
    }
    let recognizer = try recognition.recognitionRegistry.recognizer(for: backend.identifier)
    guard recognizer.capabilities.isLocal != cloud else {
      throw RecognitionError.unavailable("The selected recognition route is unavailable.")
    }
    let request = RecognitionRequest(
      imageData: review.png, language: recognition.preferences.recognitionLanguage,
      secondaryLanguage: cloud ? nil : recognition.preferences.secondaryRecognitionLanguage,
      allowsCloudOCR: cloud, customWords: recognition.preferences.customWords, preservesLineBreaks: true)
    if case .localModel = route {
      guard let vision = recognizer as? RecognitionService else {
        throw RecognitionError.unavailable("The local handwriting model is unavailable.")
      }
      return try await vision.recognizeWithLocalModel(request)
    }
    return try await recognizer.recognize(request)
  }

  private func recognizeInk() async {
    do {
      try Task.checkCancellation()
      let strokes = unreadInk
      if strokes.isEmpty {
        finish(transcript: .init(text: "", metadata: nil), strokes: [], diagrams: nil)
        return
      }
      guard let imageData = CaptureSession.renderedImageData(
        strokes: strokes, canvasSize: session.canvasSize, style: recognition.preferences.inkStyle)
      else {
        throw RecognitionError.invalidImage
      }
      let job = try recognition.prepare(
        session, imageData: imageData, purpose: .livePreview,
        recognizesMath: recognizesMath, strokes: strokes)
      let transcript = try await recognition.transcribe(job)
      let nextDiagrams = recognizesDiagrams
        ? try await recognition.diagrams(job, text: transcript.text, lines: transcript.lines) : nil
      try Task.checkCancellation()
      finish(transcript: transcript, strokes: strokes, diagrams: nextDiagrams?.isEmpty == false ? nextDiagrams : nil)
    } catch is CancellationError {
      if !Task.isCancelled { finishWithError(RecognitionError.failed("Recognition was interrupted.")) }
    } catch {
      if !Task.isCancelled { finishWithError(error) }
    }
  }

  private func finishWithError(_ error: Error) {
    finish(transcript: .init(text: "", metadata: nil), strokes: unreadInk, diagrams: nil)
    message = AppErrorPresentation.recognition(error).message
  }

  private func finish(
    transcript: CaptureRecognitionPipeline.Transcript, strokes: [InkStroke],
    diagrams: CaptureRecognitionPipeline.Diagrams?
  ) {
    var result = ScratchpadDocument(
      text: transcript.text, recognition: transcript.lines, strokes: strokes, canvasSize: session.canvasSize)
    for resolution in resolutions {
      switch resolution.content {
      case .text(let text):
        for line in text.components(separatedBy: "\n") {
          result.insert(ScratchpadDocument.Line(text: line, bounds: resolution.bounds))
        }
      case .image(let png): result.insert(.init(id: resolution.id, bounds: resolution.bounds, png: png))
      }
    }
    document = result
    text = result.lines.map(\.text).joined(separator: "\n")
    self.diagrams = diagrams
    needsReview = diagrams == nil ? suggestedReview(for: transcript, strokes: strokes) : nil
    message = transcript.notices.first
    if !result.hasContent && diagrams == nil { message = RecognitionError.noText.errorDescription }
    isUpdating = false
    updateTask = nil
  }

  private func suggestedReview(for transcript: CaptureRecognitionPipeline.Transcript, strokes: [InkStroke]) -> CGRect? {
    if transcript.text.isEmpty { return Self.bounds(of: strokes)?.insetBy(dx: -2, dy: -2) }
    let lines = transcript.lines.compactMap { line -> (CGRect, Float)? in
      guard let box = line.bounds else { return nil }
      return (ScratchpadInkGeometry.canvasRect(box, canvasSize: session.canvasSize), line.confidence)
    }
    guard !lines.isEmpty else { return nil }
    let boxes = strokes.compactMap(ScratchpadInkGeometry.bounds)
    let lowConfidence = lines.first { $0.1 < 0.58 }?.0
    let uncovered = boxes.first { bounds in
      max(bounds.width, bounds.height) > 12 && !lines.contains { line, _ in
        line.insetBy(dx: -line.height * 0.35, dy: -line.height * 0.45)
          .intersects(bounds.insetBy(dx: -1, dy: -1))
      }
    }
    guard let seed = lowConfidence ?? uncovered else { return nil }
    let neighborhood = seed.insetBy(dx: -10, dy: -8)
    let nearby = boxes.filter { neighborhood.intersects($0.insetBy(dx: -1, dy: -1)) }
    return nearby.reduce(seed) { $0.union($1) }.insetBy(dx: -2, dy: -2)
  }

  private func selection(in rect: CGRect) -> [InkStroke] {
    session.strokes.filter { stroke in
      guard let bounds = ScratchpadInkGeometry.bounds(of: stroke) else { return false }
      return rect.contains(bounds)
    }
  }

  private static func bounds(of strokes: [InkStroke]) -> CGRect? {
    let boxes = strokes.compactMap(ScratchpadInkGeometry.bounds)
    guard !boxes.isEmpty else { return nil }
    return boxes.reduce(CGRect.null) { $0.union($1) }
  }

  private func beginUpdate() {
    updateTask?.cancel()
    updateTask = nil
    isUpdating = true
    message = nil
    needsReview = nil
  }

  private func rememberInk() {
    if undoSnapshots.count == 50 { undoSnapshots.removeFirst() }
    undoSnapshots.append(Snapshot(
      strokes: session.strokes, resolutions: resolutions, flowchartCorrections: flowchartCorrections))
  }

  private static func strokeMask(_ points: [CGPoint], width: CGFloat) -> CGPath? {
    guard let first = points.first else { return nil }
    let radius = width / 2
    if points.allSatisfy({ $0 == first }) {
      return CGPath(ellipseIn: CGRect(
        x: first.x - radius, y: first.y - radius, width: width, height: width), transform: nil)
    }
    let path = CGMutablePath()
    path.addLines(between: points)
    return path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
  }
}
