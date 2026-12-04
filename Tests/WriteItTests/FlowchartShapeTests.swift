import Foundation
import Testing

@testable import WriteIt

struct FlowchartShapeTests {
  private let canvas = CGSize(width: 500, height: 300)

  private func stroke(_ points: [(CGFloat, CGFloat)]) -> InkStroke {
    InkStroke(points: points.map { InkPoint(x: $0.0, y: $0.1, pressure: 0.6, timestamp: 0) })
  }

  private func region(_ text: String, at x: CGFloat, _ y: CGFloat) -> RecognizedTextLine {
    .init(text: text, confidence: 0.9, bounds: CGRect(
      x: (x - 10) / canvas.width, y: 1 - (y + 6) / canvas.height,
      width: 20 / canvas.width, height: 12 / canvas.height))
  }

  @Test("mixed designs preserve shapes, node labels, and the two labeled branches")
  func exportsMixedDesign() throws {
    let cap = (0...24).map { index -> (CGFloat, CGFloat) in
      let angle = CGFloat(index) * .pi / 12
      return (365 + 48 * cos(angle), 84 + 8 * sin(angle))
    }
    let strokes = [
      stroke([(210, 118), (260, 160), (210, 202)]),
      stroke([(210, 202), (160, 160), (210, 118)]),
      stroke([(20, 130), (100, 130), (100, 190), (20, 190), (20, 130)]),
      stroke(cap),
      stroke([(317, 84), (317, 123), (322, 130), (339, 136), (365, 139),
              (391, 136), (408, 130), (413, 123), (413, 84)]),
      stroke([(335, 215), (394, 215), (406, 218), (415, 227), (420, 242),
              (415, 257), (405, 266), (394, 269), (335, 269), (322, 266),
              (314, 257), (310, 242), (314, 227), (323, 218), (335, 215)]),
      stroke([(100, 160), (160, 160)]),
      // The pen starts at the destination. The separate arrowhead establishes the direction.
      stroke([(317, 106), (291, 126), (258, 155)]),
      stroke([(308, 106), (317, 106), (313, 115)]),
      stroke([(256, 163), (289, 200), (313, 231), (304, 226)]),
    ]
    let regions = [
      region("Store", at: 365, 115), region("Valid?", at: 210, 160), region("Yes", at: 282, 115),
      region("Check", at: 60, 160), region("Stop", at: 365, 241), region("No", at: 282, 211),
    ]
    let chart = try #require(FlowchartDiagramAnalyzer.analyze(
      strokes: strokes, canvasSize: canvas, recognizedText: "ignored fallback", lines: regions))
    #expect(chart.nodes.count == 4)
    let nodes = Dictionary(uniqueKeysWithValues: chart.nodes.map { ($0.label, $0) })
    let decision = try #require(nodes["Valid?"])
    let store = try #require(nodes["Store"])
    let stop = try #require(nodes["Stop"])
    #expect(nodes["Check"]?.shape == .rectangle)
    #expect(decision.shape == .diamond)
    #expect(store.shape == .cylinder)
    #expect(stop.shape == .capsule)
    #expect(chart.edges.count == 3)
    #expect(chart.edges.contains(FlowchartEdge(sourceID: decision.id, destinationID: store.id, label: "Yes")))
    #expect(chart.edges.contains(FlowchartEdge(sourceID: decision.id, destinationID: stop.id, label: "No")))
    let mermaid = FlowchartDiagramExportCodec.mermaid(chart, direction: .topToBottom)
    #expect(mermaid.contains(#"{"Valid?"}"#))
    #expect(mermaid.contains(#"[("Store")]"#))
    #expect(mermaid.contains(#"(["Stop"])"#))
    #expect(mermaid.contains(#"-->|"Yes"|"#))
    #expect(mermaid.contains(#"-->|"No"|"#))
  }

  @Test("recognizes common outlines without using the labels as hints")
  func classifiesVariedOutlines() {
    let circle = (0...24).map { index -> (CGFloat, CGFloat) in
      let angle = CGFloat(index) * .pi / 12
      return (50 + 40 * cos(angle), 50 + 40 * sin(angle))
    }
    let examples: [([(CGFloat, CGFloat)], FlowchartNodeShape)] = [
      (circle, .circle),
      ([(20, 0), (90, 0), (70, 60), (0, 60), (20, 0)], .parallelogram),
      ([(20, 0), (70, 0), (90, 60), (0, 60), (20, 0)], .trapezoid),
      ([(20, 0), (70, 0), (90, 30), (70, 60), (20, 60), (0, 30), (20, 0)], .hexagon),
      ([(45, 0), (90, 60), (0, 60), (45, 0)], .triangle),
    ]
    for (points, shape) in examples {
      let trace = FlowchartInk.Trace(points.map { CGPoint(x: $0.0, y: $0.1) }, strokeIDs: [UUID()])
      #expect(FlowchartInk.outlines(from: [trace]).map(\.shape) == [shape])
    }
  }

  @Test("manual node shapes have distinct Mermaid syntax")
  func encodesManualChoices() {
    #expect(FlowchartNodeShape.document.mermaid(id: "a", label: #""Report""#) == #"a@{ shape: doc, label: "Report" }"#)
    #expect(FlowchartNodeShape.cloud.mermaid(id: "b", label: #""Service""#) == #"b@{ shape: cloud, label: "Service" }"#)
  }
}
