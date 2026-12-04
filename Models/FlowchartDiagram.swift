import CoreGraphics
import Foundation

enum DiagramExportFormat: String, CaseIterable, Identifiable {
  case ascii
  case mermaid
  case excalidraw
  case svg

  var id: String { rawValue }
  var title: String {
    switch self {
    case .ascii: "ASCII"
    case .mermaid: "Mermaid"
    case .excalidraw: "Excalidraw JSON"
    case .svg: "SVG"
    }
  }
  var fileExtension: String {
    switch self {
    case .ascii: "txt"
    case .mermaid: "mmd"
    case .excalidraw: "excalidraw"
    case .svg: "svg"
    }
  }
}

enum FlowchartDirection: String, CaseIterable, Codable, Identifiable {
  case leftToRight
  case topToBottom
  case bottomToTop
  case rightToLeft

  var id: String { rawValue }
  var title: String {
    switch self {
    case .leftToRight: "Left to right (LR)"
    case .topToBottom: "Top to bottom (TD)"
    case .bottomToTop: "Bottom to top (BT)"
    case .rightToLeft: "Right to left (RL)"
    }
  }
  var mermaidKeyword: String {
    switch self {
    case .leftToRight: "LR"
    case .topToBottom: "TD"
    case .bottomToTop: "BT"
    case .rightToLeft: "RL"
    }
  }
}

enum DiagramExportError: LocalizedError, Equatable {
  case noDiagram
  case encodingFailed

  var errorDescription: String? {
    switch self {
    case .noDiagram: "No flowchart was detected in this capture."
    case .encodingFailed: "WriteIt could not encode this flowchart."
    }
  }
}

struct FlowchartNode: Equatable, Identifiable {
  let id: String
  var label: String
  let bounds: CGRect
  var shape: FlowchartNodeShape = .rectangle
  var strokeIDs: [UUID] = []
}

struct FlowchartEdge: Equatable {
  let sourceID: String
  let destinationID: String
  var label: String?
}

struct FlowchartDiagram: Equatable {
  static let minimumConfidence = 0.85

  var nodes: [FlowchartNode]
  let edges: [FlowchartEdge]
  let confidence: Double

  var isQualified: Bool {
    confidence >= Self.minimumConfidence && nodes.count >= 2 && !edges.isEmpty
  }
}

enum FlowchartDiagramAnalyzer {
  private struct TextRegion {
    let text: String
    let bounds: CGRect
    var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
  }

  private struct Connector {
    let source: FlowchartNode
    let destination: FlowchartNode
    let points: [CGPoint]

    func distance(to point: CGPoint) -> CGFloat {
      let segments = zip(points, points.dropFirst())
      return segments.map { start, end in
        FlowchartInk.distance(point, toSegmentFrom: start, to: end)
      }.min() ?? .infinity
    }
  }

  static func analyze(
    strokes: [InkStroke], canvasSize: CGSize, recognizedText: String, lines: [RecognizedTextLine] = []
  ) -> FlowchartDiagram? {
    guard canvasSize.width > 0, canvasSize.height > 0 else { return nil }
    let traces = strokes.compactMap { stroke -> FlowchartInk.Trace? in
      guard stroke.points.count >= 2 else { return nil }
      return FlowchartInk.Trace(stroke.points.map { CGPoint(x: $0.x, y: $0.y) }, strokeIDs: [stroke.id])
    }
    let outlines = FlowchartInk.outlines(from: traces)
    guard outlines.count >= 2 else { return nil }
    let regions = textRegions(lines, canvasSize: canvasSize)
    let fallback = recognizedText
      .split(whereSeparator: { $0 == "\n" || $0 == "→" })
      .map { TextSanitizer.normalize(String($0)) }.filter { !$0.isEmpty }
    let nodes = outlines.enumerated().map { index, outline in
      let ids = outline.trace.strokeIDs.sorted { $0.uuidString < $1.uuidString }
      let label = regions.isEmpty && fallback.count == outlines.count ? fallback[index] : "Step \(index + 1)"
      return FlowchartNode(
        id: ids.map(\.uuidString).joined(separator: "-"), label: label, bounds: outline.trace.bounds,
        shape: outline.shape, strokeIDs: ids)
    }
    let nodeStrokes = Set(nodes.flatMap(\.strokeIDs))
    let connectorInk = traces.filter { !nodeStrokes.contains($0.strokeIDs[0]) }
    let heads = connectorInk.compactMap(arrowhead)
    var connectors: [Connector] = []
    for trace in connectorInk {
      guard let connector = connector(for: trace, nodes: nodes, heads: heads),
        !connectors.contains(where: {
          $0.source.id == connector.source.id && $0.destination.id == connector.destination.id
        })
      else { continue }
      connectors.append(connector)
    }
    guard !connectors.isEmpty else { return nil }
    return labeledDiagram(nodes: nodes, connectors: connectors, regions: regions)
  }

  private static func labeledDiagram(
    nodes: [FlowchartNode], connectors: [Connector], regions: [TextRegion]
  ) -> FlowchartDiagram {
    var nodeLabels: [String: [String]] = [:]
    var edgeLabels: [Int: [String]] = [:]
    for region in regions {
      if let node = nodes.filter({ $0.shape.path(in: $0.bounds).contains(region.center) })
        .min(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height })
      {
        nodeLabels[node.id, default: []].append(region.text)
      } else {
        let distances: [(index: Int, distance: CGFloat)] = connectors.enumerated().map { index, connector in
          (index, connector.distance(to: region.center))
        }
        let nearest = distances.sorted { $0.distance < $1.distance }
        if let match = nearest.first, match.1 <= min(28, max(12, region.bounds.height * 1.8)),
          nearest.count == 1 || nearest[1].1 - match.1 > 4
        {
          edgeLabels[match.0, default: []].append(region.text)
        }
      }
    }
    let nodes = nodes.map { node in
      var result = node
      if let label = nodeLabels[node.id] { result.label = label.joined(separator: " ") }
      return result
    }
    let edges = connectors.enumerated().map { index, connector in
      FlowchartEdge(
        sourceID: connector.source.id, destinationID: connector.destination.id,
        label: edgeLabels[index]?.joined(separator: " "))
    }
    return FlowchartDiagram(nodes: nodes, edges: edges, confidence: 1)
  }

  private static func textRegions(_ lines: [RecognizedTextLine], canvasSize: CGSize) -> [TextRegion] {
    lines.flatMap { line -> [TextRegion] in
      if !line.words.isEmpty {
        let characters = Array(line.text)
        return line.words.compactMap { word in
          guard word.range.lowerBound >= 0, word.range.upperBound <= characters.count, !word.range.isEmpty else { return nil }
          return TextRegion(
            text: String(characters[word.range]),
            bounds: ScratchpadInkGeometry.canvasRect(word.bounds, canvasSize: canvasSize))
        }
      }
      guard let box = line.bounds else { return [] }
      return [TextRegion(text: line.text, bounds: ScratchpadInkGeometry.canvasRect(box, canvasSize: canvasSize))]
    }
  }

  private struct Arrowhead {
    let tip: CGPoint
    let back: CGPoint

    func pointsToward(_ end: CGPoint, from start: CGPoint) -> Bool {
      guard FlowchartInk.distance(tip, end) <= 12 else { return false }
      let dot = (tip.x - back.x) * (end.x - start.x) + (tip.y - back.y) * (end.y - start.y)
      return dot >= FlowchartInk.distance(tip, back) * FlowchartInk.distance(end, start) * 0.7
    }
  }

  private static func arrowhead(_ trace: FlowchartInk.Trace) -> Arrowhead? {
    guard (8...60).contains(trace.length) else { return nil }
    let points = FlowchartInk.simplified(trace.points, tolerance: 2)
    guard points.count == 3, FlowchartInk.distance(points[0], points[1]) >= 4,
      FlowchartInk.distance(points[1], points[2]) >= 4,
      FlowchartInk.distance(points[0], points[2]) >= 5 else { return nil }
    let back = CGPoint(x: (points[0].x + points[2].x) / 2, y: (points[0].y + points[2].y) / 2)
    let tip = points[1]
    let depth = FlowchartInk.distance(back, tip)
    guard depth >= 4, depth >= FlowchartInk.distance(points[0], points[2]) * 0.35 else { return nil }
    return Arrowhead(tip: tip, back: back)
  }

  private static func connector(
    for trace: FlowchartInk.Trace, nodes: [FlowchartNode], heads: [Arrowhead]
  ) -> Connector? {
    guard !trace.isClosed, trace.length >= 18 else { return nil }
    var points = FlowchartInk.simplified(trace.points, tolerance: 2.5)
    let forward = removingArrowWing(points)
    let backward = forward == nil ? removingArrowWing(Array(points.reversed())) : nil
    if let shaft = forward ?? backward { points = shaft }
    guard let start = points.first, let end = points.last, start != end,
      let source = nearestNode(to: start, nodes: nodes), let destination = nearestNode(to: end, nodes: nodes),
      source.id != destination.id
    else { return nil }
    let startHead = heads.contains { $0.pointsToward(start, from: points[1]) }
    let endHead = heads.contains { $0.pointsToward(end, from: points[points.count - 2]) }
    if forward == nil, backward == nil, startHead, !endHead {
      return Connector(source: destination, destination: source, points: Array(points.reversed()))
    }
    return Connector(source: source, destination: destination, points: points)
  }

  private static func removingArrowWing(_ points: [CGPoint]) -> [CGPoint]? {
    guard points.count >= 3, let wing = points.last else { return nil }
    let tip = points[points.count - 2]
    let previous = points[points.count - 3]
    let shaft = FlowchartInk.distance(previous, tip)
    let length = FlowchartInk.distance(wing, tip)
    let dot = (wing.x - tip.x) * (previous.x - tip.x) + (wing.y - tip.y) * (previous.y - tip.y)
    guard (4...22).contains(length), shaft >= length * 2.4,
      (0.32...0.98).contains(dot / (shaft * length)) else { return nil }
    return Array(points.dropLast())
  }

  private static func nearestNode(to point: CGPoint, nodes: [FlowchartNode]) -> FlowchartNode? {
    let distances: [(node: FlowchartNode, distance: CGFloat)] = nodes.map { node in
      let box = node.bounds
      let nearest = CGPoint(x: max(box.minX, min(point.x, box.maxX)), y: max(box.minY, min(point.y, box.maxY)))
      return (node, FlowchartInk.distance(point, nearest))
    }
    return distances.filter { $0.distance <= 28 }.min { $0.distance < $1.distance }?.node
  }
}

enum FlowchartDiagramExportCodec {
  static func encode(
    _ diagram: FlowchartDiagram,
    format: DiagramExportFormat,
    direction: FlowchartDirection = .leftToRight
  ) throws -> Data {
    guard diagram.isQualified else { throw DiagramExportError.noDiagram }
    return switch format {
    case .ascii: Data(ascii(diagram).utf8)
    case .mermaid: Data(mermaid(diagram, direction: direction).utf8)
    case .excalidraw: try excalidraw(diagram)
    case .svg: Data(svg(diagram).utf8)
    }
  }

  static func ascii(_ diagram: FlowchartDiagram) -> String {
    let names = Dictionary(uniqueKeysWithValues: diagram.nodes.map { ($0.id, $0.label) })
    return diagram.edges.compactMap { edge in
      guard let source = names[edge.sourceID], let destination = names[edge.destinationID] else { return nil }
      return "[\(source)] --> [\(destination)]"
    }.joined(separator: "\n")
  }

  static func mermaid(_ diagram: FlowchartDiagram, direction: FlowchartDirection) -> String {
    let identifiers = Dictionary(uniqueKeysWithValues: diagram.nodes.enumerated().map {
      ($0.element.id, "n\($0.offset + 1)")
    })
    var lines = ["flowchart \(direction.mermaidKeyword)"]
    for node in diagram.nodes {
      guard let identifier = identifiers[node.id] else { continue }
      lines.append("  " + node.shape.mermaid(id: identifier, label: "\"\(escapeMermaid(node.label))\""))
    }
    for edge in diagram.edges {
      guard let source = identifiers[edge.sourceID], let destination = identifiers[edge.destinationID]
      else { continue }
      let label = edge.label.map { "|\"\(escapeMermaid($0))\"|" } ?? ""
      lines.append("  \(source) -->\(label) \(destination)")
    }
    return lines.joined(separator: "\n")
  }

  private static func excalidraw(_ diagram: FlowchartDiagram) throws -> Data {
    var elements: [[String: Any]] = []
    for (index, node) in diagram.nodes.enumerated() {
      let nodeID = node.id
      elements.append([
        "id": nodeID, "type": "rectangle", "x": node.bounds.minX, "y": node.bounds.minY,
        "width": node.bounds.width, "height": node.bounds.height, "angle": 0, "strokeColor": "#1e1e1e",
        "backgroundColor": "transparent", "fillStyle": "solid", "strokeWidth": 2,
        "strokeStyle": "solid", "roughness": 1, "opacity": 100, "groupIds": [], "frameId": NSNull(),
        "roundness": ["type": 3], "seed": index + 1, "version": 1, "versionNonce": index + 1,
        "isDeleted": false, "boundElements": [], "updated": 0, "link": NSNull(), "locked": false,
      ])
      elements.append([
        "id": "text-\(nodeID)", "type": "text", "x": node.bounds.minX + 12,
        "y": node.bounds.midY - 10, "width": max(1, node.bounds.width - 24), "height": 24,
        "angle": 0, "strokeColor": "#1e1e1e", "backgroundColor": "transparent", "fillStyle": "solid",
        "strokeWidth": 1, "strokeStyle": "solid", "roughness": 0, "opacity": 100, "groupIds": [],
        "frameId": NSNull(), "roundness": NSNull(), "seed": index + 10_001, "version": 1,
        "versionNonce": index + 10_001, "isDeleted": false, "boundElements": [], "updated": 0,
        "link": NSNull(), "locked": false, "fontSize": 20, "fontFamily": 1, "text": node.label,
        "textAlign": "center", "verticalAlign": "middle", "containerId": NSNull(), "originalText": node.label,
        "autoResize": true, "lineHeight": 1.25,
      ])
    }
    let nodes = Dictionary(uniqueKeysWithValues: diagram.nodes.map { ($0.id, $0) })
    for (index, edge) in diagram.edges.enumerated() {
      guard let source = nodes[edge.sourceID], let destination = nodes[edge.destinationID] else { continue }
      let start = CGPoint(x: source.bounds.midX, y: source.bounds.midY)
      let end = CGPoint(x: destination.bounds.midX, y: destination.bounds.midY)
      elements.append([
        "id": "edge-\(index + 1)", "type": "arrow", "x": start.x, "y": start.y,
        "width": end.x - start.x, "height": end.y - start.y, "angle": 0, "strokeColor": "#1e1e1e",
        "backgroundColor": "transparent", "fillStyle": "solid", "strokeWidth": 2, "strokeStyle": "solid",
        "roughness": 1, "opacity": 100, "groupIds": [], "frameId": NSNull(), "roundness": NSNull(),
        "seed": index + 20_001, "version": 1, "versionNonce": index + 20_001, "isDeleted": false,
        "boundElements": [], "updated": 0, "link": NSNull(), "locked": false, "points": [[0, 0], [end.x - start.x, end.y - start.y]],
        "lastCommittedPoint": NSNull(), "startBinding": NSNull(), "endBinding": NSNull(), "startArrowhead": NSNull(), "endArrowhead": "arrow",
      ])
    }
    let payload: [String: Any] = [
      "type": "excalidraw", "version": 2, "source": "https://writeit.app", "elements": elements,
      "appState": [:], "files": [:],
    ]
    guard JSONSerialization.isValidJSONObject(payload) else { throw DiagramExportError.encodingFailed }
    return try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
  }

  private static func svg(_ diagram: FlowchartDiagram) -> String {
    let width = (diagram.nodes.map { $0.bounds.maxX }.max() ?? 0) + 24
    let height = (diagram.nodes.map { $0.bounds.maxY }.max() ?? 0) + 24
    let nodes = Dictionary(uniqueKeysWithValues: diagram.nodes.map { ($0.id, $0) })
    var lines = [
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
      "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(number(width))\" height=\"\(number(height))\" viewBox=\"0 0 \(number(width)) \(number(height))\">",
      "  <defs><marker id=\"arrow\" markerWidth=\"8\" markerHeight=\"8\" refX=\"7\" refY=\"4\" orient=\"auto\"><path d=\"M 0 0 L 8 4 L 0 8 z\" fill=\"#1e1e1e\"/></marker></defs>",
    ]
    for edge in diagram.edges {
      guard let source = nodes[edge.sourceID], let destination = nodes[edge.destinationID] else { continue }
      lines.append("  <line x1=\"\(number(source.bounds.midX))\" y1=\"\(number(source.bounds.midY))\" x2=\"\(number(destination.bounds.midX))\" y2=\"\(number(destination.bounds.midY))\" stroke=\"#1e1e1e\" stroke-width=\"2\" marker-end=\"url(#arrow)\"/>")
    }
    for node in diagram.nodes {
      lines.append("  <rect x=\"\(number(node.bounds.minX))\" y=\"\(number(node.bounds.minY))\" width=\"\(number(node.bounds.width))\" height=\"\(number(node.bounds.height))\" rx=\"8\" fill=\"white\" stroke=\"#1e1e1e\" stroke-width=\"2\"/>")
      lines.append("  <text x=\"\(number(node.bounds.midX))\" y=\"\(number(node.bounds.midY))\" text-anchor=\"middle\" dominant-baseline=\"middle\" font-family=\"system-ui\" font-size=\"16\">\(escapeXML(node.label))</text>")
    }
    lines.append("</svg>")
    return lines.joined(separator: "\n")
  }

  private static func number(_ value: CGFloat) -> String {
    String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(value))
  }

  private static func escapeXML(_ value: String) -> String {
    value.replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
      .replacingOccurrences(of: "\"", with: "&quot;")
      .replacingOccurrences(of: "'", with: "&apos;")
  }

  private static func escapeMermaid(_ value: String) -> String {
    value.replacingOccurrences(of: "\"", with: "#quot;")
      .replacingOccurrences(of: "\n", with: " ")
  }
}
