import Foundation

enum InlineMathInk {
  enum Piece {
    case ink(Part)
    case plus
  }

  struct Part {
    let strokes: [InkStroke]
    let bounds: CGRect
    let isRadicand: Bool

    var isSingleCross: Bool {
      guard isRadicand, strokes.count == 2 else { return false }
      let diagonals = strokes.compactMap { stroke -> (CGRect, CGFloat)? in
        guard let mark = Mark(stroke), let start = mark.points.first, let end = mark.points.last,
          mark.bounds.width >= 4, mark.bounds.height >= 4,
          abs(end.x - start.x) >= mark.bounds.width * 0.85,
          abs(end.y - start.y) >= mark.bounds.height * 0.85
        else { return nil }
        let length = zip(mark.points, mark.points.dropFirst()).reduce(CGFloat.zero) { length, points in
          length + hypot(points.0.x - points.1.x, points.0.y - points.1.y)
        }
        guard length <= hypot(end.x - start.x, end.y - start.y) * 1.15 else { return nil }
        return (mark.bounds, (end.x - start.x) * (end.y - start.y))
      }
      guard diagonals.count == 2 else { return false }
      let (first, slope) = diagonals[0]
      let (second, otherSlope) = diagonals[1]
      let overlap = first.intersection(second)
      return slope * otherSlope < 0
        && overlap.width >= min(first.width, second.width) * 0.55
        && overlap.height >= min(first.height, second.height) * 0.55
    }
  }

  private struct Mark {
    let stroke: InkStroke
    let points: [CGPoint]
    let bounds: CGRect

    init?(_ stroke: InkStroke) {
      let points = stroke.points.map { CGPoint(x: $0.x, y: $0.y) }
      guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
        let minY = points.map(\.y).min(), let maxY = points.map(\.y).max()
      else { return nil }
      self.stroke = stroke
      self.points = points
      bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    var radicandBounds: CGRect? {
      let height = bounds.height
      guard height >= 12, bounds.width >= 10, points.count >= 4,
        let first = points.first, let last = points.last,
        let lowIndex = points.firstIndex(where: { $0.y == bounds.maxY }),
        lowIndex > 0, lowIndex < points.count - 2
      else { return nil }
      let low = points[lowIndex]
      let topBand = bounds.minY + height * 0.15
      guard first.x <= bounds.minX + height * 0.15,
        first.y > bounds.minY + height * 0.3, low.y - first.y > height * 0.14,
        first.x < low.x,
        let riseIndex = points.indices.dropFirst(lowIndex + 1).first(where: { points[$0].y <= topBand }),
        points[riseIndex].x > low.x,
        last.x - points[riseIndex].x >= height * 0.25,
        points[riseIndex...].allSatisfy({ $0.y <= topBand + height * 0.1 })
      else { return nil }
      let rise = points[riseIndex]
      return CGRect(
        x: rise.x, y: bounds.minY, width: last.x - rise.x, height: height * 1.20
      )
    }
  }

  static func pieces(in strokes: [InkStroke]) -> [Piece]? {
    let marks = strokes.compactMap(Mark.init)
    let radicals = marks.compactMap { mark in
      mark.radicandBounds.map { (id: mark.stroke.id, bounds: $0) }
    }.sorted { $0.bounds.minX < $1.bounds.minX }
    guard let first = radicals.first else { return nil }
    let rootIDs = Set(radicals.map(\.id))
    let operands = marks.filter { !rootIDs.contains($0.stroke.id) }
    // Geometry applies to one line. Leave multi-line or nested expressions to OCR.
    let row = first.bounds.insetBy(dx: 0, dy: -first.bounds.height * 0.35)
    guard operands.allSatisfy({ $0.bounds.midY >= row.minY && $0.bounds.midY <= row.maxY }),
      radicals.allSatisfy({ $0.bounds.midY >= row.minY && $0.bounds.midY <= row.maxY })
    else { return nil }

    var result: [Piece] = []
    var left = -CGFloat.infinity
    for radical in radicals {
      let bounds = radical.bounds
      guard bounds.minX > left else { return nil }
      let prefix = operands.filter { $0.bounds.midX > left && $0.bounds.midX < bounds.minX }
      result += ordinaryPieces(prefix)
      let inside = operands.filter { $0.bounds.midX >= bounds.minX && $0.bounds.midX <= bounds.maxX }
      guard let part = part(inside, isRadicand: true) else { return nil }
      result.append(.ink(part))
      left = bounds.maxX
    }
    result += ordinaryPieces(operands.filter { $0.bounds.midX > left })
    return result
  }

  // Vision can drop punctuation at the ends of fragments next to a radical.
  private static func ordinaryPieces(_ marks: [Mark]) -> [Piece] {
    var remaining = marks.sorted { $0.bounds.midX < $1.bounds.midX }
    let leadingPlus = remaining.count >= 2 && isPlus(remaining[0], remaining[1])
    if leadingPlus { remaining.removeFirst(2) }
    let trailingPlus = remaining.count >= 2 && isPlus(remaining[remaining.count - 2], remaining[remaining.count - 1])
    if trailingPlus { remaining.removeLast(2) }
    var pieces: [Piece] = []
    if leadingPlus { pieces.append(.plus) }
    if let part = part(remaining, isRadicand: false) { pieces.append(.ink(part)) }
    if trailingPlus { pieces.append(.plus) }
    return pieces
  }

  private static func isPlus(_ first: Mark, _ second: Mark) -> Bool {
    let (horizontal, vertical) = first.bounds.width >= second.bounds.width
      ? (first.bounds, second.bounds) : (second.bounds, first.bounds)
    guard horizontal.width >= 7, vertical.height >= 7,
      horizontal.height <= horizontal.width * 0.23, vertical.width <= vertical.height * 0.23
    else { return false }
    return abs(horizontal.midX - vertical.midX) <= horizontal.width * 0.25
      && abs(horizontal.midY - vertical.midY) <= vertical.height * 0.25
  }

  private static func part(_ marks: [Mark], isRadicand: Bool) -> Part? {
    guard !marks.isEmpty else { return nil }
    let bounds = marks.reduce(CGRect.null) { $0.union($1.bounds) }
    return Part(strokes: marks.map(\.stroke), bounds: bounds, isRadicand: isRadicand)
  }
}
