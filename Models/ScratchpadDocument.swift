import AppKit

struct ScratchpadDocument {
  enum TextFormat {
    case plainText, markdown, markdownMath, org, latex
  }

  struct Line {
    enum Emphasis: String {
      case underline, strikeThrough
    }

    struct Mark {
      let range: Range<Int>
      let emphasis: Emphasis
    }

    let text: String
    var bounds: CGRect?
    var marks: [Mark] = []

    var runs: [(text: String, emphasis: Set<Emphasis>)] {
      let count = text.count
      let boundaries = Set([0, count] + marks.flatMap { [$0.range.lowerBound, $0.range.upperBound] }).sorted()
      return zip(boundaries, boundaries.dropFirst()).map { start, end in
        let lower = text.index(text.startIndex, offsetBy: start)
        let upper = text.index(lower, offsetBy: end - start)
        let emphasis = Set(marks.filter { $0.range.contains(start) }.map(\.emphasis))
        return (String(text[lower..<upper]), emphasis)
      }
    }

    func source(as format: TextFormat) -> String {
      if format == .plainText { return text }
      if format == .markdownMath {
        let math = MathematicalNotationFormatter.markdown(text)
        if math != text {
          if marks.isEmpty { return math }
          return "$\(markedTeX(strike: "cancel"))$"
        }
      }
      if format == .latex {
        return marks.isEmpty ? MathematicalNotationFormatter.format(text, as: .latex) : markedTeX(strike: "sout")
      }
      return runs.map { run in
        var value = run.text
        switch format {
        case .markdown, .markdownMath:
          if !run.emphasis.isEmpty {
            value = value.replacingOccurrences(of: "&", with: "&amp;")
              .replacingOccurrences(of: "<", with: "&lt;")
              .replacingOccurrences(of: ">", with: "&gt;")
          }
          if run.emphasis.contains(.underline) { value = "<u>\(value)</u>" }
          if run.emphasis.contains(.strikeThrough) { value = "<del>\(value)</del>" }
        case .org:
          if run.emphasis.contains(.underline) { value = "_\(value)_" }
          if run.emphasis.contains(.strikeThrough) { value = "+\(value)+" }
        case .latex, .plainText: break
        }
        return value
      }.joined()
    }

    private func markedTeX(strike: String) -> String {
      runs.map { run in
        var value = MathematicalNotationFormatter.format(run.text, as: .latex)
        if run.emphasis.contains(.underline) { value = "\\underline{\(value)}" }
        if run.emphasis.contains(.strikeThrough) { value = "\\\(strike){\(value)}" }
        return value
      }.joined()
    }
  }

  struct Attachment {
    let id: UUID
    let bounds: CGRect
    let png: Data

    var filename: String { "writeit-ink-\(id.uuidString.lowercased()).png" }

    fileprivate func link(as format: TextFormat) -> String {
      switch format {
      case .plainText: "[Handwriting image: \(filename)]"
      case .markdown, .markdownMath: "![Handwriting](\(filename))"
      case .org: "[[file:\(filename)]]"
      case .latex: "\\includegraphics{\(filename)}"
      }
    }
  }

  enum Block {
    case line(Line)
    case attachment(Attachment)

    fileprivate var bounds: CGRect? {
      switch self {
      case .line(let line): line.bounds
      case .attachment(let image): image.bounds
      }
    }
  }

  var lines: [Line] = []
  private(set) var attachments: [Attachment] = []

  init(
    text: String = "", recognition: [RecognizedTextLine] = [],
    strokes: [InkStroke] = [], canvasSize: CGSize = .zero
  ) {
    guard !text.isEmpty else { return }
    guard !recognition.isEmpty else {
      lines = text.components(separatedBy: "\n").map { Line(text: $0) }
      return
    }
    let strokes = strokes.compactMap(ScratchpadInkGeometry.horizontalMark)
    lines = recognition.map { line in
      let bounds = line.bounds.map { ScratchpadInkGeometry.canvasRect($0, canvasSize: canvasSize) }
      if line.isStructuredMath { return Line(text: line.text, bounds: bounds) }
      let words = line.words.isEmpty
        ? line.bounds.map { [RecognizedTextLine.Word(range: 0..<line.text.count, bounds: $0)] } ?? []
        : line.words
      let marks = strokes.flatMap { stroke -> [Line.Mark] in
        Line.Emphasis.all.compactMap { emphasis in
          let covered = words.filter { word in
            let box = ScratchpadInkGeometry.canvasRect(word.bounds, canvasSize: canvasSize)
            return Self.emphasizes(box, with: stroke, as: emphasis)
          }
          guard let first = covered.first, let last = covered.last else { return nil }
          return Line.Mark(range: first.range.lowerBound..<last.range.upperBound, emphasis: emphasis)
        }
      }
      return Line(text: line.text, bounds: bounds, marks: marks)
    }
  }

  var hasContent: Bool { !lines.isEmpty || !attachments.isEmpty }

  var blocks: [Block] {
    var result = lines.map(Block.line)
    for image in attachments {
      let index = result.firstIndex {
        guard let bounds = $0.bounds else { return false }
        return bounds.midY > image.bounds.midY
      } ?? result.endIndex
      result.insert(.attachment(image), at: index)
    }
    return result
  }

  mutating func insert(_ line: Line) {
    let index = lines.firstIndex {
      guard let current = $0.bounds, let incoming = line.bounds else { return false }
      return current.midY > incoming.midY || (current.midY == incoming.midY && current.minX > incoming.minX)
    } ?? lines.endIndex
    lines.insert(line, at: index)
  }

  mutating func insert(_ image: Attachment) {
    attachments.append(image)
    attachments.sort { ($0.bounds.midY, $0.bounds.minX) < ($1.bounds.midY, $1.bounds.minX) }
  }

  func source(as format: TextFormat, preservesLineBreaks: Bool = true) -> String {
    blocks.map { block in
      switch block {
      case .line(let line): line.source(as: format)
      case .attachment(let image): "\n\(image.link(as: format))\n"
      }
    }.joined(separator: preservesLineBreaks ? "\n" : " ")
  }

  func richTextBlocks(preservesLineBreaks: Bool) -> [Block] {
    guard !preservesLineBreaks else { return blocks }
    var result: [Block] = []
    for block in blocks {
      if case .line(let line) = block, case .line(let previous)? = result.last {
        let offset = previous.text.count + 1
        let marks = previous.marks + line.marks.map {
          Line.Mark(range: ($0.range.lowerBound + offset)..<($0.range.upperBound + offset), emphasis: $0.emphasis)
        }
        result[result.count - 1] = .line(Line(text: previous.text + " " + line.text, marks: marks))
      } else {
        result.append(block)
      }
    }
    return result
  }

  func richText(preservesLineBreaks: Bool = true) -> NSAttributedString {
    let document = NSMutableAttributedString()
    for (index, block) in richTextBlocks(preservesLineBreaks: preservesLineBreaks).enumerated() {
      if index > 0 { document.append(NSAttributedString(string: "\n")) }
      switch block {
      case .line(let line): document.append(line.richText())
      case .attachment(let image):
        let file = FileWrapper(regularFileWithContents: image.png)
        file.preferredFilename = image.filename
        let attachment = NSTextAttachment(fileWrapper: file)
        document.append(NSAttributedString(attachment: attachment))
      }
    }
    return document
  }

  static func save(_ data: Data, to url: URL, attachments: [Attachment]) throws {
    var created: [URL] = []
    do {
      for image in attachments {
        let target = url.deletingLastPathComponent().appendingPathComponent(image.filename)
        if FileManager.default.fileExists(atPath: target.path) {
          guard (try? Data(contentsOf: target)) == image.png else { throw InkExportError.unwritableFile }
        } else {
          try image.png.write(to: target, options: .withoutOverwriting)
          created.append(target)
        }
      }
      try InkExportFileStore.write(data, to: url)
    } catch {
      for asset in created { try? FileManager.default.removeItem(at: asset) }
      throw error
    }
  }

  private static func emphasizes(_ text: CGRect, with mark: CGRect, as emphasis: Line.Emphasis) -> Bool {
    guard text.width > 0, text.height > 0 else { return false }
    let overlap = min(mark.maxX, text.maxX) - max(mark.minX, text.minX)
    guard overlap >= text.width * 0.75 else { return false }
    let relativeY = (mark.midY - text.minY) / text.height
    switch emphasis {
    case .underline: return (0.86...1.45).contains(relativeY)
    case .strikeThrough: return mark.width >= text.height * 0.9 && (0.28...0.67).contains(relativeY)
    }
  }
}

extension ScratchpadDocument.Line {
  func richText() -> NSAttributedString {
    let document = NSMutableAttributedString()
    for run in runs {
      var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13)]
      if run.emphasis.contains(.underline) { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
      if run.emphasis.contains(.strikeThrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
      document.append(NSAttributedString(string: run.text, attributes: attributes))
    }
    return document
  }
}

private extension ScratchpadDocument.Line.Emphasis {
  static var all: [Self] { [.underline, .strikeThrough] }
}

enum ScratchpadInkGeometry {
  static func bounds(of stroke: InkStroke) -> CGRect? {
    let xs = stroke.points.map(\.x)
    let ys = stroke.points.map(\.y)
    guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
    return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
  }

  static func horizontalMark(_ stroke: InkStroke) -> CGRect? {
    guard let bounds = bounds(of: stroke), let first = stroke.points.first, let last = stroke.points.last,
      bounds.width >= 15, bounds.height <= max(2.5, bounds.width * 0.08),
      abs(first.x - last.x) >= bounds.width * 0.88
    else { return nil }
    return bounds
  }

  static func canvasRect(_ rect: CGRect, canvasSize: CGSize) -> CGRect {
    CGRect(
      x: rect.minX * canvasSize.width, y: (1 - rect.maxY) * canvasSize.height,
      width: rect.width * canvasSize.width, height: rect.height * canvasSize.height)
  }
}
