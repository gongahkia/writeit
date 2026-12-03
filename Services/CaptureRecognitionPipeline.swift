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

  func prepare(_ session: CaptureSession, imageData: Data, purpose: Purpose) throws -> Job {
    let bundleID = session.foregroundBundleIdentifier
    let localPreview = purpose == .livePreview
    let request = RecognitionRequest(
      imageData: imageData,
      language: profileOverrideResolver.value(
        for: bundleID, override: \.recognitionLanguage, global: preferences.recognitionLanguage),
      allowsCloudOCR: !localPreview && profileOverrideResolver.allowsCloudOCR(for: bundleID),
      customWords: profileOverrideResolver.value(
        for: bundleID, override: \.customWords, global: preferences.customWords))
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
      candidate = try await job.recognizer.recognize(job.request)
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
