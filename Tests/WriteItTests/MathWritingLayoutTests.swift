import Foundation
import Testing

@testable import WriteIt

struct MathWritingLayoutTests {
  private func pen(_ points: [(CGFloat, CGFloat)]) -> InkStroke {
    InkStroke(points: points.map { x, y in InkPoint(x: x, y: y, pressure: 0.6, timestamp: 0) })
  }

  @Test("a stacked fraction and its equals sign stay together between separate equations")
  func groupsRowsAroundAFraction() throws {
    let strokes = [
      pen([(10, 117), (64, 149)]), pen([(61, 90), (17, 166)]),
      pen([(98, 113), (118, 109)]), pen([(89, 127), (124, 116)]),
      pen([(161, 101), (151, 129), (191, 123)]), pen([(179, 99), (177, 137), (182, 151)]),
      pen([(33, 255), (85, 282)]), pen([(79, 231), (39, 299)]),
      pen([(39, 322), (64, 322), (103, 319), (124, 316)]),
      pen([(79, 353), (91, 366), (103, 378)]), pen([(128, 352), (114, 367), (102, 380), (93, 410)]),
      pen([(157, 283), (201, 283)]), pen([(161, 331), (202, 330)]),
      pen([(243, 260), (270, 267), (275, 277), (265, 301), (258, 305), (282, 305)]),
      pen([(165, 437), (193, 468)]), pen([(207, 428), (191, 469), (173, 513)]),
      pen([(228, 455), (267, 453)]), pen([(243, 472), (285, 472)]),
      pen([(312, 399), (341, 405), (352, 415), (319, 440)]), pen([(324, 470)]),
    ]
    let rows = try #require(InlineMathInk.structuredRows(in: strokes))
    #expect(rows.count == 3)
    let middle = try #require(rows.dropFirst().first)
    guard case .fraction(let numerator, let denominator)? = middle.pieces.first,
      case .ink(let top)? = numerator.first, case .ink(let bottom)? = denominator.first
    else {
      Issue.record("Expected a fraction with a readable numerator and denominator in the middle row")
      return
    }
    #expect(top.isSingleCross)
    #expect(bottom.isSingleFork)
    #expect(middle.pieces.contains { if case .symbol("=") = $0 { true } else { false } })
    if case .ink(let right)? = middle.pieces.last {
      #expect(right.isSingleTwo)
    } else {
      Issue.record("Expected the two on the right of the equals sign")
    }
    #expect(rows.last?.strokes.contains(strokes[strokes.count - 1]) == true)
  }

  @Test("a straight zigzag is not the fallback glyph for two")
  func ignoresStraightZigs() {
    let stroke = pen([(0, 0), (20, 0), (35, 0), (18, 20), (0, 40), (35, 40)])
    let part = InlineMathInk.Part(strokes: [stroke], bounds: CGRect(x: 0, y: 0, width: 35, height: 40))
    #expect(!part.isSingleTwo)
  }

  @Test("paired parentheses, square brackets, and braces enclose the ink between them")
  func groupsDelimiters() throws {
    let examples: [([(CGFloat, CGFloat)], String, String)] = [
      ([(20, 0), (7, 9), (0, 20), (7, 31), (20, 40)], "(", ")"),
      ([(14, 0), (0, 0), (0, 40), (14, 40)], "[", "]"),
      ([(20, 0), (9, 5), (9, 14), (0, 20), (9, 26), (9, 35), (20, 40)], #"\{"#, #"\}"#),
    ]
    for (path, opening, closing) in examples {
      let strokes = [
        pen(path), pen([(42, 10), (58, 32)]), pen([(58, 10), (42, 32)]),
        pen(path.map { (100 - $0.0, $0.1) }),
      ]
      let pieces = try #require(InlineMathInk.pieces(in: strokes))
      guard case .group(let bracket, let body)? = pieces.first, case .ink(let part)? = body.first else {
        Issue.record("Expected one bracketed operand")
        return
      }
      #expect(bracket.opening == opening)
      #expect(bracket.closing == closing)
      #expect(part.isSingleCross)
    }
  }

  @Test("Vision fragments share a row and keep word ranges in reading order")
  func mergesFragmentsOnTheSameBaseline() {
    let fragments: [RecognizedTextLine] = [
      .init(text: "world", confidence: 0.88, bounds: CGRect(x: 0.55, y: 0.70, width: 0.30, height: 0.10)),
      .init(text: "next line", confidence: 0.82, bounds: CGRect(x: 0.10, y: 0.31, width: 0.25, height: 0.09)),
      .init(text: "Hello", confidence: 0.91, bounds: CGRect(x: 0.10, y: 0.68, width: 0.32, height: 0.10)),
    ]
    let rows = VisionWritingLayout.rows(from: fragments, rightToLeft: false)
    #expect(rows.map(\.text) == ["Hello world", "next line"])
    #expect(rows.first?.words.map(\.range) == [0..<5, 6..<11])
  }
}
