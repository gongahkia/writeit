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
    fileprivate let mathParts: [MathPart]
    fileprivate let literalRules: LiteralReplacementRules
    fileprivate let regexRules: RegexReplacementRules
    fileprivate let enhancement: TextEnhancementRequest
    fileprivate let diagramImage: Data?
    fileprivate let diagramFormat: AIDiagramOutputFormat
    fileprivate let purpose: Purpose
  }

  fileprivate enum MathPart {
    case ink(RecognitionRequest, isRadicand: Bool, isSingleCross: Bool)
    case plus
  }

  struct Transcript {
    let text: String
    let metadata: RecognitionCaptureMetadata?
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
    _ session: CaptureSession, imageData: Data, purpose: Purpose, recognizesMath: Bool = false
  ) throws -> Job {
    let bundleID = session.foregroundBundleIdentifier
    let localPreview = purpose == .livePreview
    let request = RecognitionRequest(
      imageData: imageData,
      language: profileOverrideResolver.value(
        for: bundleID, override: \.recognitionLanguage, global: preferences.recognitionLanguage),
      allowsCloudOCR: !localPreview && profileOverrideResolver.allowsCloudOCR(for: bundleID),
      customWords: profileOverrideResolver.value(
        for: bundleID, override: \.customWords, global: preferences.customWords),
      preservesLineBreaks: localPreview)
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
    let allowsDiagramTranslation = !localPreview && preferences.aiDiagramFallbackEnabled
      && profileOverrideResolver.allowsAIDiagramTranslation(for: bundleID, globalConsent: preferences.aiDiagramConsent)
    return Job(
      request: request,
      strokes: session.strokes,
      canvasSize: session.canvasSize,
      recognizer: recognizer,
      mathParts: recognizesMath && recognizer.capabilities.isLocal
        ? mathParts(for: session.strokes, request: request)
        : [],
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
    var transcript = Transcript(text: replacedText, metadata: metadata)
    if candidate.languageResolution.usedFallback {
      transcript.notices.append(
        "Used English because \(candidate.languageResolution.requested.displayName) is unavailable.")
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

  private func mathParts(for strokes: [InkStroke], request: RecognitionRequest) -> [MathPart] {
    guard let pieces = InlineMathInk.pieces(in: strokes) else { return [] }
    var result: [MathPart] = []
    for piece in pieces {
      guard case .ink(let part) = piece else {
        result.append(.plus)
        continue
      }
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
      let scale = min(2.5, 512 / max(crop.width, crop.height))
      let output = CGSize(width: crop.width * scale, height: crop.height * scale)
      guard let image = CaptureSession.renderedImageData(
        strokes: translated, canvasSize: crop.size, style: preferences.inkStyle, outputSize: output)
      else { return [] }
      result.append(.ink(
        RecognitionRequest(imageData: image, language: request.language, customWords: request.customWords),
        isRadicand: part.isRadicand, isSingleCross: part.isSingleCross))
    }
    return result
  }

  private func recognize(_ job: Job) async throws -> RecognitionResult {
    guard !job.mathParts.isEmpty else { return try await job.recognizer.recognize(job.request) }
    var strings: [String] = []
    var candidates: [RecognitionResult] = []
    for part in job.mathParts {
      try Task.checkCancellation()
      guard case .ink(let request, let isRadicand, let isSingleCross) = part else {
        strings.append("+")
        continue
      }
      do {
        let candidate = try await job.recognizer.recognize(request)
        guard !candidate.text.isEmpty else { throw RecognitionError.noText }
        candidates.append(candidate)
        strings.append(isRadicand ? "√(\(candidate.text))" : candidate.text)
      } catch RecognitionError.noText where isSingleCross {
        strings.append("√(x)")
      } catch RecognitionError.noText {
        throw RecognitionError.failed("Couldn’t read one part of the expression.")
      }
    }
    let confidence = candidates.map(\.confidence).reduce(0, +) / Float(max(candidates.count, 1))
    return RecognitionResult(
      text: strings.joined(separator: " "),
      confidence: confidence,
      backendID: candidates.first?.backendID ?? job.recognizer.capabilities.identifier,
      languageResolution: candidates.first?.languageResolution ?? .identity(job.request.language))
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
