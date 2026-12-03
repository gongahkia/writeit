import Foundation

@MainActor
struct CaptureRecognitionPipeline {
  enum Purpose {
    case quickRecord
    case livePreview
  }

  struct Job {
    let request: RecognitionRequest
    let strokes: [InkStroke]
    let canvasSize: CGSize
    fileprivate let recognizer: any TextRecognizing
    fileprivate let mathParts: [InlineMathInk.Piece]
    fileprivate let inkStyle: InkStyle
    fileprivate let literalRules: LiteralReplacementRules
    fileprivate let regexRules: RegexReplacementRules
    fileprivate let enhancement: TextEnhancementRequest
    fileprivate let diagramImage: Data?
    fileprivate let diagramFormat: AIDiagramOutputFormat
    fileprivate let purpose: Purpose
  }

  struct Transcript {
    let text: String
    let metadata: RecognitionCaptureMetadata?
    var lines: [RecognizedTextLine] = []
    var notices: [String] = []
    var error: AppErrorPresentation?
  }

  struct Diagrams {
    let flowchart: FlowchartDiagram?
    let uml: UMLDiagram?
    var translation: AIDiagramTranslation?
    var notice: String?

    var isEmpty: Bool { flowchart == nil && uml == nil && translation == nil }
  }

  let preferences: Preferences
  let recognitionRegistry: any RecognitionBackendSelecting
  let regexReplacer: any RegexReplacementApplying
  let enhancer: any TextEnhancing
  let diagramTranslator: any DiagramTranslating
  let profileOverrideResolver: AppProfileOverrideResolver

  func prepare(
    _ session: CaptureSession, imageData: Data, purpose: Purpose, recognizesMath: Bool = false,
    strokes: [InkStroke]? = nil
  ) throws -> Job {
    let bundleID = session.foregroundBundleIdentifier
    let localPreview = purpose == .livePreview
    let selectedID = profileOverrideResolver.value(
      for: bundleID, override: \.recognitionBackendID, global: preferences.recognitionBackendID)
    let backendID: String
    if localPreview {
      let localBackends = recognitionRegistry.availableBackends.filter(\.isLocal)
      guard let backend = localBackends.first(where: { $0.identifier == selectedID }) ?? localBackends.first else {
        throw RecognitionError.unavailable("An on-device recognizer is unavailable.")
      }
      backendID = backend.identifier
    } else {
      backendID = selectedID
    }
    let recognizer = try recognitionRegistry.recognizer(for: backendID)
    let request = RecognitionRequest(
      imageData: imageData,
      language: profileOverrideResolver.value(
        for: bundleID, override: \.recognitionLanguage, global: preferences.recognitionLanguage),
      secondaryLanguage: recognizer.capabilities.isLocal ? preferences.secondaryRecognitionLanguage : nil,
      allowsCloudOCR: !localPreview && profileOverrideResolver.allowsCloudOCR(for: bundleID),
      customWords: profileOverrideResolver.value(
        for: bundleID, override: \.customWords, global: preferences.customWords),
      preservesLineBreaks: localPreview)
    let allowsDiagramTranslation = !localPreview && preferences.aiDiagramFallbackEnabled
      && profileOverrideResolver.allowsAIDiagramTranslation(for: bundleID, globalConsent: preferences.aiDiagramConsent)
    let ink = strokes ?? session.strokes
    return Job(
      request: request,
      strokes: ink,
      canvasSize: session.canvasSize,
      recognizer: recognizer,
      mathParts: recognizesMath && recognizer.capabilities.isLocal
        ? InlineMathInk.pieces(in: ink) ?? []
        : [],
      inkStyle: preferences.inkStyle,
      literalRules: preferences.literalReplacementRules,
      regexRules: preferences.regexReplacementRules,
      enhancement: TextEnhancementRequest(
        text: "",
        enabled: !localPreview && profileOverrideResolver.value(
          for: bundleID, override: \.aiCleanupEnabled, global: preferences.aiEnabled)
          && profileOverrideResolver.allowsAICleanup(for: bundleID),
        baseURL: preferences.aiBaseURL,
        model: preferences.aiModel),
      diagramImage: allowsDiagramTranslation ? session.renderedPNGData(style: preferences.inkStyle) : nil,
      diagramFormat: preferences.aiDiagramOutputFormat,
      purpose: purpose)
  }

  func transcribe(_ job: Job, startedAt: Date = .now) async throws -> Transcript {
    try Task.checkCancellation()
    let candidate: RecognitionResult
    do {
      candidate = try await recognize(job)
    } catch RecognitionError.noText where job.purpose == .livePreview {
      return Transcript(text: "", metadata: nil)
    }
    try Task.checkCancellation()
    let literalReplacedText = job.literalRules.applying(to: candidate.text)
    let replacedText = candidate.text.isEmpty ? "" : try await regexReplacer.apply(job.regexRules, to: literalReplacedText)
    guard !replacedText.isEmpty || job.purpose == .livePreview else { throw RecognitionError.noText }
    try Task.checkCancellation()
    let metadata = RecognitionCaptureMetadata(
      source: candidate.backendID,
      model: candidate.backendID,
      language: candidate.languageResolution.resolved,
      confidence: candidate.confidence,
      duration: max(0, Date.now.timeIntervalSince(startedAt)))
    var transcript = Transcript(
      text: replacedText, metadata: metadata,
      lines: replacedText == candidate.text ? candidate.lines : [])
    if candidate.languageResolution.usedFallback {
      transcript.notices.append(
        "Used English because \(candidate.languageResolution.requested.displayName) is unavailable.")
    }
    if let secondary = candidate.languageResolution.requestedSecondary,
      secondary != candidate.languageResolution.resolved,
      secondary != candidate.languageResolution.resolvedSecondary
    {
      transcript.notices.append(
        "This recognizer couldn’t pair \(secondary.displayName) with \(candidate.languageResolution.resolved.displayName).")
    }
    guard job.purpose == .quickRecord else { return transcript }
    do {
      transcript = Transcript(
        text: try await enhancer.clean(TextEnhancementRequest(
          text: replacedText,
          enabled: job.enhancement.enabled,
          baseURL: job.enhancement.baseURL,
          model: job.enhancement.model)),
        metadata: metadata,
        notices: transcript.notices)
    } catch is CancellationError {
      throw CancellationError()
    } catch let error as KeychainError {
      let presentation = AppErrorPresentation.security(error)
      transcript.error = presentation
      transcript.notices.append(presentation.message)
    } catch {
      transcript.notices.append("AI cleanup failed; used recognized text unchanged.")
    }
    try Task.checkCancellation()
    return transcript
  }

  private func mathRequest(for part: InlineMathInk.Part, job: Job) throws -> RecognitionRequest {
    // Give Vision room around isolated glyphs and the ends of equation fragments.
    let padding = max(8, part.bounds.height * 1.25)
    let crop = part.bounds.insetBy(dx: -padding, dy: -padding)
    let translated = part.strokes.map { stroke in
      InkStroke(id: stroke.id, points: stroke.points.map { point in
        var shifted = point
        shifted.x -= crop.minX
        shifted.y -= crop.minY
        return shifted
      })
    }
    let scale = min(max(2.5, 144 / max(part.bounds.height, 1)), 512 / max(crop.width, crop.height))
    let output = CGSize(width: crop.width * scale, height: crop.height * scale)
    // Small scripts need room between their strokes when enlarged for OCR.
    var style = job.inkStyle
    style.baseWidth = min(style.baseWidth, max(1, part.bounds.height * 0.07))
    guard let image = CaptureSession.renderedImageData(
      strokes: translated, canvasSize: crop.size, style: style, outputSize: output)
    else { throw RecognitionError.invalidImage }
    return RecognitionRequest(
      imageData: image, language: job.request.language,
      secondaryLanguage: job.request.secondaryLanguage, customWords: job.request.customWords)
  }

  private func recognize(_ job: Job) async throws -> RecognitionResult {
    guard !job.mathParts.isEmpty else { return try await job.recognizer.recognize(job.request) }
    var candidates: [RecognitionResult] = []
    let expression = try await recognizeMath(job.mathParts, job: job, candidates: &candidates)
    let confidence = candidates.map(\.confidence).reduce(0, +) / Float(max(candidates.count, 1))
    return RecognitionResult(
      text: expression,
      confidence: confidence,
      backendID: candidates.first?.backendID ?? job.recognizer.capabilities.identifier,
      languageResolution: candidates.first?.languageResolution ?? .identity(job.request.language))
  }

  private func recognizeMath(
    _ parts: [InlineMathInk.Piece], job: Job, candidates: inout [RecognitionResult]
  ) async throws -> String {
    var strings: [String] = []
    for part in parts {
      try Task.checkCancellation()
      switch part {
      case .ink(let ink):
        do {
          let candidate = try await job.recognizer.recognize(mathRequest(for: ink, job: job))
          guard !candidate.text.isEmpty else { throw RecognitionError.noText }
          candidates.append(candidate)
          strings.append(candidate.text)
        } catch RecognitionError.noText where ink.isSingleCross {
          strings.append("x")
        } catch RecognitionError.noText {
          throw RecognitionError.failed("Couldn’t read one part of the expression.")
        }
      case .symbol(let symbol):
        strings.append(symbol)
      case .radical(let body):
        let text = try await recognizeMath(body, job: job, candidates: &candidates)
        strings.append("√(\(text))")
      case .fraction(let numerator, let denominator):
        let top = try await recognizeMath(numerator, job: job, candidates: &candidates)
        let bottom = try await recognizeMath(denominator, job: job, candidates: &candidates)
        strings.append("\\frac{\(top)}{\(bottom)}")
      case .script(let script, let body):
        let text = try await recognizeMath(body, job: job, candidates: &candidates)
        strings.append((strings.popLast() ?? "") + "\(script.rawValue){\(text)}")
      }
    }
    return strings.joined(separator: " ")
  }

  func diagrams(_ job: Job, text: String) async throws -> Diagrams {
    try Task.checkCancellation()
    let uml = UMLDiagramAnalyzer.analyze(strokes: job.strokes, canvasSize: job.canvasSize, recognizedText: text)
    let flowchart = uml == nil
      ? FlowchartDiagramAnalyzer.analyze(strokes: job.strokes, canvasSize: job.canvasSize, recognizedText: text)
      : nil
    var diagrams = Diagrams(flowchart: flowchart, uml: uml)
    if diagrams.isEmpty, let image = job.diagramImage {
      do {
        diagrams.translation = try await diagramTranslator.translate(AIDiagramTranslationRequest(
          imageData: image,
          recognizedText: text,
          preferredFormat: job.diagramFormat,
          enabled: true,
          baseURL: job.enhancement.baseURL,
          model: job.enhancement.model))
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        diagrams.notice = "AI diagram translation failed; used recognized text unchanged."
      }
    }
    try Task.checkCancellation()
    return diagrams
  }
}
