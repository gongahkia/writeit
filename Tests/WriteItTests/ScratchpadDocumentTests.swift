import AppKit
import Testing

@testable import WriteIt

@MainActor
struct ScratchpadDocumentTests {
  @Test("line breaks can be preserved or flattened after formatting each equation")
  func togglesLineBreaks() {
    let document = ScratchpadDocument(text: "x=4\nx/y = 2\ny=?")
    #expect(document.source(as: .latex) == "x=4\n\\frac{x}{y} = 2\ny=?")
    #expect(document.source(as: .latex, preservesLineBreaks: false) == #"x=4 \frac{x}{y} = 2 y=?"#)
    #expect(document.source(as: .markdownMath) == "$x=4$\n$\\frac{x}{y} = 2$\n$y=?$")
    #expect(document.richText(preservesLineBreaks: false).string == "x=4 x/y = 2 y=?")
    #expect(ScratchpadDocument(text: #"\left[x\right]"#).source(as: .markdownMath) == #"$\left[x\right]$"#)
    #expect(ScratchpadDocument(text: "(x+1)/(y-1)").source(as: .latex) == #"\frac{x+1}{y-1}"#)
  }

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

  @Test("an unresolved crop embeds in RTFD and saves beside Markdown")
  func savesInkImage() throws {
    let png = try #require(Data(base64Encoded:
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aN2UAAAAASUVORK5CYII="))
    let attachment = ScratchpadDocument.Attachment(
      id: UUID(), bounds: CGRect(x: 10, y: 20, width: 40, height: 30), png: png)
    var document = ScratchpadDocument()
    document.insert(.init(text: "Before", bounds: CGRect(x: 5, y: 1, width: 30, height: 14)))
    document.insert(.init(text: "After", bounds: CGRect(x: 5, y: 60, width: 30, height: 14)))
    document.insert(attachment)
    let source = document.source(as: .markdown)
    #expect(source == "Before\n\n![Handwriting](\(attachment.filename))\n\nAfter")

    let rich = document.richText()
    let range = NSRange(location: 0, length: rich.length)
    let attributes: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: NSAttributedString.DocumentType.rtfd]
    let package = try rich.fileWrapper(from: range, documentAttributes: attributes)
    #expect(package.fileWrappers?.values.contains { $0.regularFileContents == png } == true)
    #expect(try rich.data(from: range, documentAttributes: attributes).isEmpty == false)

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let output = directory.appendingPathComponent("notes.md")
    try ScratchpadDocument.save(Data(source.utf8), to: output, attachments: document.attachments)
    #expect(try Data(contentsOf: directory.appendingPathComponent(attachment.filename)) == png)
    #expect(try String(contentsOf: output, encoding: .utf8) == source)
  }
}
