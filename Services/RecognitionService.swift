import Vision

protocol VisionTextRecognizing: Sendable {
  func recognize(
    image: CGImage,
    languageIdentifiers: [String],
    customWords: [String],
    includesLayout: Bool
  ) throws -> [RecognizedTextLine]
}

struct LiveVisionTextRecognizer: VisionTextRecognizing {
  func recognize(
    image: CGImage,
    languageIdentifiers: [String],
    customWords: [String],
    includesLayout: Bool
  ) throws -> [RecognizedTextLine] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = !languageIdentifiers.contains(where: { $0.hasPrefix("zh-") })
    request.recognitionLanguages = languageIdentifiers
    request.customWords = customWords
    request.minimumTextHeight = 0.012
    let handler = VNImageRequestHandler(cgImage: image)
    try handler.perform([request])
    return (request.results ?? [])
      .sorted { $0.boundingBox.minY > $1.boundingBox.minY }
      .compactMap { observation in
        guard let candidate = observation.topCandidates(1).first else { return nil }
        let text = TextSanitizer.normalize(candidate.string)
        guard !text.isEmpty else { return nil }
        var line = RecognizedTextLine(text: text, confidence: candidate.confidence)
        if includesLayout {
          line.bounds = observation.boundingBox
          if text == candidate.string {
            line.words = text.split(whereSeparator: \.isWhitespace).compactMap { word in
              let range = word.startIndex..<word.endIndex
              guard let box = try? candidate.boundingBox(for: range) else { return nil }
              return RecognizedTextLine.Word(
                range: text.distance(from: text.startIndex, to: range.lowerBound)..<text.distance(
                  from: text.startIndex, to: range.upperBound),
                bounds: box.boundingBox)
            }
          }
        }
        return line
      }
  }
}

actor RecognitionService: TextRecognizing {
  private struct Configuration {
    let capabilities: RecognitionBackendCapabilities
    let visionLanguageIdentifiers: [RecognitionLanguage: String]
  }

  nonisolated let capabilities: RecognitionBackendCapabilities
  private let visionLanguageIdentifiers: [RecognitionLanguage: String]
  private let vision: any VisionTextRecognizing
  private let enhanced = EnhancedOCRAdapter()

  init() {
    let configuration = Self.makeConfiguration()
    capabilities = configuration.capabilities
    visionLanguageIdentifiers = configuration.visionLanguageIdentifiers
    vision = LiveVisionTextRecognizer()
  }

  init(
    capabilities: RecognitionBackendCapabilities,
    visionLanguageIdentifiers: [RecognitionLanguage: String],
    vision: any VisionTextRecognizing
  ) {
    self.capabilities = capabilities
    self.visionLanguageIdentifiers = visionLanguageIdentifiers
    self.vision = vision
  }

  func recognize(_ request: RecognitionRequest) async throws -> RecognitionResult {
    let vision = try recognizeWithVision(request)
    try Task.checkCancellation()
    if request.preservesLineBreaks || request.language != .english || request.secondaryLanguage != nil { return vision }
    if let local = try await enhanced.recognize(imageData: request.imageData) {
      return local.confidence > vision.confidence ? local : vision
    }
    return vision
  }

  func recognizeWithLocalModel(_ request: RecognitionRequest) async throws -> RecognitionResult {
    try Task.checkCancellation()
    guard let result = try await enhanced.recognize(imageData: request.imageData) else {
      throw RecognitionError.unavailable("Install and qualify the TrOCR handwriting model to use this retry.")
    }
    try Task.checkCancellation()
    return result
  }

  func recognizeWithVision(_ request: RecognitionRequest) throws -> RecognitionResult {
    try Task.checkCancellation()
    guard let preprocessed = HandwritingImagePreprocessor.process(request.imageData) else {
      throw RecognitionError.invalidImage
    }
    guard let languageResolution = capabilities.resolve(request.language, secondary: request.secondaryLanguage),
      let languageIdentifier = visionLanguageIdentifiers[languageResolution.resolved]
    else {
      throw RecognitionError.unavailable(
        "Apple Vision does not support \(request.language.displayName) on this Mac."
      )
    }
    var languageIdentifiers = [languageIdentifier]
    if let secondary = languageResolution.resolvedSecondary, let identifier = visionLanguageIdentifiers[secondary] {
      // Vision expects the Chinese recognizer to precede English when the two are paired.
      if secondary.isChinese && !languageResolution.resolved.isChinese {
        languageIdentifiers.insert(identifier, at: 0)
      } else {
        languageIdentifiers.append(identifier)
      }
    }
    return try runVision(
      preprocessed.image,
      languageIdentifiers: languageIdentifiers,
      languageResolution: languageResolution,
      customWords: request.customWords.words,
      preservesLineBreaks: request.preservesLineBreaks
    )
  }

  private func runVision(
    _ image: CGImage,
    languageIdentifiers: [String],
    languageResolution: RecognitionLanguageResolution,
    customWords: [String],
    preservesLineBreaks: Bool
  ) throws
    -> RecognitionResult
  {
    let candidates: [RecognizedTextLine]
    do {
      try Task.checkCancellation()
      candidates = try vision.recognize(
        image: image,
        languageIdentifiers: languageIdentifiers,
        customWords: customWords,
        includesLayout: preservesLineBreaks
      )
      try Task.checkCancellation()
    } catch {
      if Task.isCancelled { throw CancellationError() }
      AppLog.recognition.error(
        "vision_request_failed type=\(AppLog.errorType(error), privacy: .public)"
      )
      throw RecognitionError.failed("Apple Vision could not analyze this capture.")
    }
    guard !candidates.isEmpty else { throw RecognitionError.noText }
    let rows = preservesLineBreaks
      ? VisionWritingLayout.rows(from: candidates, rightToLeft: languageResolution.resolved == .arabic)
      : candidates
    let lines = rows.map { TextSanitizer.normalize($0.text) }.filter { !$0.isEmpty }
    return RecognitionResult(
      text: lines.joined(separator: preservesLineBreaks ? "\n" : " "),
      confidence: candidates.map(\.confidence).reduce(0, +) / Float(candidates.count),
      backendID: "apple-vision",
      languageResolution: languageResolution,
      lines: preservesLineBreaks ? rows : []
    )
  }

  private static func makeConfiguration() -> Configuration {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    do {
      let supportedIdentifiers = try request.supportedRecognitionLanguages()
      let identifiers = Dictionary(
        uniqueKeysWithValues: RecognitionLanguage.allCases.compactMap { language in
          visionIdentifier(for: language, in: supportedIdentifiers).map { (language, $0) }
        })
      return Configuration(
        capabilities: RecognitionBackendCapabilities(
          identifier: "apple-vision",
          displayName: "Apple Vision",
          supportedLanguages: Set(identifiers.keys),
          isLocal: true,
          supportsStreaming: false,
          availability: .available
        ),
        visionLanguageIdentifiers: identifiers
      )
    } catch {
      return Configuration(
        capabilities: RecognitionBackendCapabilities(
          identifier: "apple-vision",
          displayName: "Apple Vision",
          supportedLanguages: [],
          isLocal: true,
          supportsStreaming: false,
          availability: .unavailable("Apple Vision language discovery failed.")
        ),
        visionLanguageIdentifiers: [:]
      )
    }
  }

  private static func visionIdentifier(
    for language: RecognitionLanguage,
    in identifiers: [String]
  ) -> String? {
    let exact = identifiers.first { $0.caseInsensitiveCompare(language.rawValue) == .orderedSame }
    if exact != nil || language.isChinese { return exact }
    return identifiers.first {
      $0.split(separator: "-").first?.caseInsensitiveCompare(
        language.rawValue.split(separator: "-").first ?? ""
      ) == .orderedSame
    }
  }
}

actor EnhancedOCRAdapter {
  private let trocr = TrOCRCoreMLAdapter()

  func recognize(imageData: Data) async throws -> RecognitionResult? {
    try await trocr.recognize(imageData: imageData)
  }
}

enum TextSanitizer {
  static func normalize(_ input: String) -> String {
    let trimmed = input.precomposedStringWithCanonicalMapping.trimmingCharacters(
      in: .whitespacesAndNewlines)
    return trimmed.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
  }
}
