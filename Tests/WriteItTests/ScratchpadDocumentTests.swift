import AppKit
import Testing

@testable import WriteIt

@MainActor
struct ScratchpadDocumentTests {
  @Test("ink emphasis follows the recognized word in rich text and markup")
  func recognizesEmphasis() {
    let words = [
      RecognizedTextLine.Word(range: 0..<4, bounds: CGRect(x: 0.1, y: 0.6, width: 0.2, height: 0.2)),
      RecognizedTextLine.Word(range: 5..<9, bounds: CGRect(x: 0.4, y: 0.6, width: 0.2, height: 0.2)),
    ]
    let line = RecognizedTextLine(
      text: "café noir", confidence: 0.9, bounds: CGRect(x: 0.1, y: 0.6, width: 0.5, height: 0.2),
      words: words)
    func stroke(x: CGFloat, to end: CGFloat, y: CGFloat) -> InkStroke {
      InkStroke(points: [
        InkPoint(x: x, y: y, pressure: 0.5, timestamp: 0),
        InkPoint(x: end, y: y + 1, pressure: 0.5, timestamp: 1),
      ])
    }
    let document = ScratchpadDocument(
      text: line.text, recognition: [line],
      strokes: [stroke(x: 9, to: 31, y: 42), stroke(x: 39, to: 61, y: 30)],
      canvasSize: CGSize(width: 100, height: 100))

    #expect(document.source(as: .plainText) == "café noir")
    #expect(document.source(as: .markdownMath) == "<u>café</u> <del>noir</del>")
    #expect(document.source(as: .org) == "_café_ +noir+")
    let rich = document.richText()
    #expect(rich.string == "café noir")
    #expect(rich.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue)
    #expect(rich.attribute(.strikethroughStyle, at: 5, effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue)
  }
}
