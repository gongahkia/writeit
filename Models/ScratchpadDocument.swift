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
        if math != text { return math }
      }
      if format == .latex && marks.isEmpty {
        return MathematicalNotationFormatter.format(text, as: .latex)
      }
      return runs.map { run in
        var value = run.text
        switch format {
        case .markdown, .markdownMath:
          if run.emphasis.contains(.underline) { value = "<u>\(value)</u>" }
          if run.emphasis.contains(.strikeThrough) { value = "<del>\(value)</del>" }
        case .org:
          if run.emphasis.contains(.underline) { value = "_\(value)_" }
          if run.emphasis.contains(.strikeThrough) { value = "+\(value)+" }
        case .latex:
          value = MathematicalNotationFormatter.format(value, as: .latex)
          if run.emphasis.contains(.underline) { value = "\\underline{\(value)}" }
          if run.emphasis.contains(.strikeThrough) { value = "\\sout{\(value)}" }
        case .plainText: break
        }
        return value
      }.joined()
    }
  }

  var lines: [Line] = []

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

  var hasEmphasis: Bool { lines.contains { !$0.marks.isEmpty } }

  func source(as format: TextFormat) -> String {
    lines.map { $0.source(as: format) }.joined(separator: "\n")
  }

  func richText() -> NSAttributedString {
    let document = NSMutableAttributedString()
    for (index, line) in lines.enumerated() {
      if index > 0 { document.append(NSAttributedString(string: "\n")) }
      for run in line.runs {
        var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13)]
        if run.emphasis.contains(.underline) { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if run.emphasis.contains(.strikeThrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        document.append(NSAttributedString(string: run.text, attributes: attributes))
      }
    }
    return document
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
