import CoreGraphics
import Foundation

enum FlowchartNodeShape: String, Codable, CaseIterable, Identifiable {
  case rectangle, diamond, capsule, circle, cylinder, parallelogram, trapezoid, hexagon, triangle, document, cloud

  var id: Self { self }

  var title: String {
    switch self {
    case .rectangle: "Process"
    case .diamond: "Decision"
    case .capsule: "Start or End"
    case .circle: "Circle"
    case .cylinder: "Database"
    case .parallelogram: "Input or Output"
    case .trapezoid: "Trapezoid"
    case .hexagon: "Hexagon"
    case .triangle: "Triangle"
    case .document: "Document"
    case .cloud: "Cloud"
    }
  }

  func mermaid(id: String, label: String) -> String {
    let expandedName = self == .triangle ? "tri" : self == .document ? "doc" : "cloud"
    return switch self {
    case .rectangle: "\(id)[\(label)]"
    case .diamond: "\(id){\(label)}"
    case .capsule: "\(id)([\(label)])"
    case .circle: "\(id)((\(label)))"
    case .cylinder: "\(id)[(\(label))]"
    case .parallelogram: "\(id)[/\(label)/]"
    case .trapezoid: "\(id)[/\(label)\\]"
    case .hexagon: "\(id){{\(label)}}"
    case .triangle, .document, .cloud: "\(id)@{ shape: \(expandedName), label: \(label) }"
    }
  }

  func path(in rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
    }
    func polygon(_ points: [(CGFloat, CGFloat)]) {
      path.addLines(between: points.map { point($0.0, $0.1) })
      path.closeSubpath()
    }
    switch self {
    case .rectangle: path.addRect(rect)
    case .diamond: polygon([(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)])
    case .capsule:
      let radius = min(rect.width, rect.height) / 2
      path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
    case .circle: path.addEllipse(in: rect)
    case .cylinder:
      let cap = min(0.27, rect.width / rect.height * 0.22)
      path.move(to: point(0, cap / 2))
      path.addLine(to: point(0, 1 - cap / 2))
      path.addQuadCurve(to: point(1, 1 - cap / 2), control: point(0.5, 1 + cap / 2))
      path.addLine(to: point(1, cap / 2))
      path.addEllipse(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * cap))
    case .parallelogram: polygon([(0.18, 0), (1, 0), (0.82, 1), (0, 1)])
    case .trapezoid: polygon([(0.19, 0), (0.81, 0), (1, 1), (0, 1)])
    case .hexagon: polygon([(0.2, 0), (0.8, 0), (1, 0.5), (0.8, 1), (0.2, 1), (0, 0.5)])
    case .triangle: polygon([(0.5, 0), (1, 1), (0, 1)])
    case .document:
      path.addLines(between: [point(0, 0), point(1, 0), point(1, 0.84)])
      path.addCurve(to: point(0, 0.92), control1: point(0.66, 1.15), control2: point(0.3, 0.7))
      path.closeSubpath()
    case .cloud:
      path.move(to: point(0.2, 0.85))
      path.addQuadCurve(to: point(0.16, 0.34), control: point(-0.12, 0.65))
      path.addQuadCurve(to: point(0.48, 0.19), control: point(0.23, 0))
      path.addQuadCurve(to: point(0.78, 0.3), control: point(0.72, -0.09))
      path.addQuadCurve(to: point(0.78, 0.85), control: point(1.22, 0.5))
      path.addQuadCurve(to: point(0.2, 0.85), control: point(0.5, 1.1))
      path.closeSubpath()
    }
    return path
  }
}

enum FlowchartInk {
  struct Trace {
    let points: [CGPoint]
    let strokeIDs: [UUID]
    let bounds: CGRect
    let length: CGFloat

    init(_ points: [CGPoint], strokeIDs: [UUID]) {
      self.points = points
      self.strokeIDs = strokeIDs
      bounds = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
      length = zip(points, points.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
    }

    var start: CGPoint { points[0] }
    var end: CGPoint { points[points.count - 1] }
    var isClosed: Bool {
      distance(start, end) <= max(7, min(18, min(bounds.width, bounds.height) * 0.18))
    }

    func appending(_ trace: Trace, reversed: Bool) -> Trace {
      Trace(points + (reversed ? Array(trace.points.reversed()) : trace.points), strokeIDs: strokeIDs + trace.strokeIDs)
    }
  }

  struct Outline {
    let trace: Trace
    let shape: FlowchartNodeShape
  }

  static func outlines(from traces: [Trace]) -> [Outline] {
    let closed = traces.filter(isOutline)
    let closedIDs = Set(closed.flatMap(\.strokeIDs))
    let open = traces.filter { !closedIDs.contains($0.strokeIDs[0]) && $0.length >= 14 && !$0.isClosed }
    var consumed = Set<UUID>()
    var outlines: [Outline] = []
    // A cylinder uses an oval and an open body. Both use the same contour and joining logic as the other shapes.
    let caps = traces.filter { trace in
      trace.isClosed && trace.bounds.width >= 36 && trace.bounds.height >= 6
        && trace.bounds.width >= trace.bounds.height * 1.55 && isEllipse(trace)
    }
    for cap in caps where !consumed.contains(cap.strokeIDs[0]) {
      let peers = open.filter { !consumed.contains($0.strokeIDs[0]) }
      let bodies = peers.filter { $0.bounds.intersects(cap.bounds.insetBy(dx: -12, dy: -12)) }
      for seed in bodies {
        let body = joined(seed, with: peers)
        guard isCylinderBody(body, under: cap) else { continue }
        let combined = cap.appending(body, reversed: false)
        outlines.append(Outline(trace: combined, shape: .cylinder))
        consumed.formUnion(combined.strokeIDs)
        break
      }
    }
    for trace in closed where !consumed.contains(trace.strokeIDs[0]) {
      outlines.append(Outline(trace: trace, shape: classify(trace) ?? .rectangle))
      consumed.formUnion(trace.strokeIDs)
    }
    for seed in open where !consumed.contains(seed.strokeIDs[0]) {
      let contour = joined(seed, with: open.filter { !consumed.contains($0.strokeIDs[0]) })
      guard isOutline(contour), let shape = classify(contour) else { continue }
      outlines.append(Outline(trace: contour, shape: shape))
      consumed.formUnion(contour.strokeIDs)
    }
    return outlines.sorted {
      let a = $0.trace.bounds
      let b = $1.trace.bounds
      return (a.minY, a.minX) < (b.minY, b.minX)
    }
  }

  private static func joined(_ seed: Trace, with peers: [Trace]) -> Trace {
    func extend(_ trace: Trace) -> Trace {
      var result = trace
      while !result.isClosed, result.strokeIDs.count < 8 {
        var nearest: Trace?
        var reversed = false
        var gap: CGFloat = 11
        for peer in peers where !result.strokeIDs.contains(peer.strokeIDs[0]) {
          let start = distance(result.end, peer.start)
          let end = distance(result.end, peer.end)
          guard min(start, end) < gap else { continue }
          nearest = peer
          reversed = end < start
          gap = min(start, end)
        }
        guard let nearest else { break }
        result = result.appending(nearest, reversed: reversed)
      }
      return result
    }
    let forward = extend(seed)
    guard !forward.isClosed else { return forward }
    return extend(Trace(Array(forward.points.reversed()), strokeIDs: forward.strokeIDs))
  }

  private static func isOutline(_ trace: Trace) -> Bool {
    let bounds = trace.bounds
    let perimeter = 2 * (bounds.width + bounds.height)
    return bounds.width >= 36 && bounds.height >= 24 && trace.isClosed
      && (perimeter * 0.55...perimeter * 2.4).contains(trace.length)
  }

  private static func isCylinderBody(_ body: Trace, under cap: Trace) -> Bool {
    let b = body.bounds
    let c = cap.bounds
    let tolerance = max(10, c.width * 0.16)
    guard !body.isClosed, b.maxY - c.maxY >= max(20, c.height * 0.8),
      abs(b.width - c.width) <= c.width * 0.24,
      abs(body.start.y - c.midY) <= tolerance, abs(body.end.y - c.midY) <= tolerance,
      abs(min(body.start.x, body.end.x) - c.minX) <= tolerance,
      abs(max(body.start.x, body.end.x) - c.maxX) <= tolerance,
      b.minY >= c.minY - tolerance
    else { return false }
    return body.points.contains {
      abs($0.x - c.midX) < c.width * 0.25 && $0.y >= b.maxY - c.height * 0.4
    }
  }

  private static func classify(_ trace: Trace) -> FlowchartNodeShape? {
    let b = trace.bounds
    let tolerance = min(b.width, b.height) * 0.10
    let corners = corners(of: trace, tolerance: tolerance)
    let edges = Array(zip(corners, corners.dropFirst() + corners.prefix(1)))
    let horizontal = edges.filter { a, bEnd in
      abs(a.y - bEnd.y) <= tolerance && abs(a.x - bEnd.x) > b.width * 0.32
    }
    if corners.count == 4 {
      if corners.allSatisfy({
        (abs($0.x - b.midX) <= b.width * 0.18 && abs($0.y - b.midY) >= b.height * 0.34)
          || (abs($0.y - b.midY) <= b.height * 0.18 && abs($0.x - b.midX) >= b.width * 0.34)
      }) { return .diamond }
      if horizontal.count == 2 {
        let sorted = horizontal.sorted { ($0.0.y + $0.1.y) < ($1.0.y + $1.1.y) }
        let top = sorted[0]
        let bottom = sorted[1]
        let leftShift = min(top.0.x, top.1.x) - min(bottom.0.x, bottom.1.x)
        let rightShift = max(top.0.x, top.1.x) - max(bottom.0.x, bottom.1.x)
        if abs(leftShift) >= b.width * 0.11 && abs(rightShift) >= b.width * 0.11 {
          return leftShift * rightShift > 0 ? .parallelogram : .trapezoid
        }
        return .rectangle
      }
    }
    if corners.count == 3,
      horizontal.contains(where: { a, bEnd in min(a.y, bEnd.y) >= b.midY }),
      let top = corners.min(by: { $0.y < $1.y }), abs(top.x - b.midX) <= b.width * 0.25
    { return .triangle }
    if corners.count == 6, horizontal.count == 2,
      corners.filter({ abs($0.y - b.midY) <= b.height * 0.22 }).count == 2,
      horizontal.allSatisfy({ a, bEnd in abs(a.x - bEnd.x) < b.width * 0.83 }),
      trace.points.allSatisfy({ point in
        edges.contains { a, bEnd in distance(point, toSegmentFrom: a, to: bEnd) <= tolerance * 0.55 }
      })
    { return .hexagon }
    if corners.count >= 6, b.width >= b.height * 1.45,
      horizontal.filter({ a, bEnd in abs(a.x - bEnd.x) >= b.width * 0.43 }).count == 2
    { return .capsule }
    if isEllipse(trace) { return b.width > b.height * 1.25 ? .capsule : .circle }
    return nil
  }

  private static func isEllipse(_ trace: Trace) -> Bool {
    let b = trace.bounds
    guard b.width > 0, b.height > 0, trace.points.count >= 8 else { return false }
    let radii = trace.points.map { point -> CGFloat in
      let x = (point.x - b.midX) / (b.width / 2)
      let y = (point.y - b.midY) / (b.height / 2)
      return hypot(x, y)
    }
    // Curved contours also need samples between the extrema, which excludes a four-point diamond.
    return radii.filter { abs($0 - 1) <= 0.15 }.count * 10 >= radii.count * 9
      && trace.points.filter {
        abs($0.x - b.midX) > b.width * 0.14 && abs($0.y - b.midY) > b.height * 0.14
      }.count >= 4
  }

  private static func corners(of trace: Trace, tolerance: CGFloat) -> [CGPoint] {
    // Start at an extremum so the simplified outline does not depend on where the pen touched down.
    var ring = trace.points
    if ring.first == ring.last { ring.removeLast() }
    guard let pivot = ring.indices.min(by: { (ring[$0].x, ring[$0].y) < (ring[$1].x, ring[$1].y) }) else { return [] }
    ring = Array(ring[pivot...] + ring[..<pivot]) + [ring[pivot]]
    var result = Array(simplified(ring, tolerance: tolerance).dropLast())
    if result.count > 3, let first = result.first, let last = result.last,
      distance(first, toSegmentFrom: last, to: result[1]) <= tolerance
    { result.removeFirst() }
    return result
  }

  static func simplified(_ points: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
    guard points.count > 2 else { return points }
    var kept = IndexSet([0, points.count - 1])
    var sections = [(0, points.count - 1)]
    while let (start, end) = sections.popLast() {
      guard end > start + 1 else { continue }
      var largest = tolerance
      var split: Int?
      for index in (start + 1)..<end {
        let gap = distance(points[index], toSegmentFrom: points[start], to: points[end])
        if gap > largest { largest = gap; split = index }
      }
      guard let split else { continue }
      kept.insert(split)
      sections.append((start, split))
      sections.append((split, end))
    }
    return kept.map { points[$0] }
  }

  static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

  static func distance(_ point: CGPoint, toSegmentFrom start: CGPoint, to end: CGPoint) -> CGFloat {
    let x = end.x - start.x
    let y = end.y - start.y
    let square = x * x + y * y
    guard square > 0 else { return distance(point, start) }
    let fraction = max(0, min(1, ((point.x - start.x) * x + (point.y - start.y) * y) / square))
    return distance(point, CGPoint(x: start.x + x * fraction, y: start.y + y * fraction))
  }
}
