import AppKit
import Combine

@MainActor
final class ScratchpadModel: ObservableObject {
  let session = CaptureSession()
  @Published private(set) var text = ""
  @Published private(set) var document = ScratchpadDocument()
  @Published private(set) var diagrams: CaptureRecognitionPipeline.Diagrams?
  @Published private(set) var isUpdating = false
  @Published private(set) var message: String?
  @Published private var undoSnapshots: [[InkStroke]] = []
  private let recognition: CaptureRecognitionPipeline
  private var updateTask: Task<Void, Never>?
  private var recognizesMath = false

  var canUndo: Bool { !undoSnapshots.isEmpty }

  init(recognition: CaptureRecognitionPipeline) {
    self.recognition = recognition
    session.canvasSize = CGSize(width: 400, height: 320)
    session.transition(to: .opening)
    session.transition(to: .drawing)
    session.onStrokeStarted = { [weak self] in
      self?.rememberInk()
      self?.beginUpdate()
    }
    session.onStrokeFinished = { [weak self] in self?.refresh() }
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
    refresh()
  }

  func undo() {
    guard let strokes = undoSnapshots.popLast() else { return }
    session.strokes = strokes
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
    refresh()
  }

  func refresh(immediately: Bool = false) {
    beginUpdate()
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

  private func recognizeInk() async {
    do {
      try Task.checkCancellation()
      guard let imageData = session.renderedImageData(style: recognition.preferences.inkStyle) else {
        throw RecognitionError.invalidImage
      }
      let job = try recognition.prepare(
        session, imageData: imageData, purpose: .livePreview, recognizesMath: recognizesMath)
      let transcript = try await recognition.transcribe(job)
      let nextDiagrams = try await recognition.diagrams(job, text: transcript.text)
      try Task.checkCancellation()
      text = transcript.text
      document = ScratchpadDocument(
        text: transcript.text, recognition: transcript.lines, strokes: job.strokes, canvasSize: job.canvasSize)
      diagrams = nextDiagrams.isEmpty ? nil : nextDiagrams
      message = transcript.notices.first
      if text.isEmpty && diagrams == nil { message = RecognitionError.noText.errorDescription }
      isUpdating = false
      updateTask = nil
    } catch is CancellationError {
      if !Task.isCancelled { finishWithError(RecognitionError.failed("Recognition was interrupted.")) }
    } catch {
      if !Task.isCancelled { finishWithError(error) }
    }
  }

  private func finishWithError(_ error: Error) {
    text = ""
    document = ScratchpadDocument()
    diagrams = nil
    message = AppErrorPresentation.recognition(error).message
    isUpdating = false
    updateTask = nil
  }

  private func beginUpdate() {
    updateTask?.cancel()
    updateTask = nil
    isUpdating = true
    message = nil
  }

  private func rememberInk() {
    if undoSnapshots.count == 50 { undoSnapshots.removeFirst() }
    undoSnapshots.append(session.strokes)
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
