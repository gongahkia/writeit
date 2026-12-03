import Foundation

enum InlineMathInk {
  indirect enum Piece {
    case ink(Part)
    case symbol(String)
    case radical([Piece])
    case fraction(numerator: [Piece], denominator: [Piece])
    case script(Script, [Piece])
  }

  enum Script: String {
    case superscript = "^"
    case subscriptText = "_"
  }

  struct Part {
    let strokes: [InkStroke]
    let bounds: CGRect

    var isSingleCross: Bool {
      guard strokes.count == 2 else { return false }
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
    structuredPieces(strokes.compactMap(Mark.init))
  }

  private static func structuredPieces(_ marks: [Mark]) -> [Piece]? {
    fraction(in: marks) ?? radicals(in: marks) ?? script(in: marks)
  }

  private static func piecesOrOCR(_ marks: [Mark]) -> [Piece] {
    structuredPieces(marks) ?? ordinaryPieces(marks)
  }

  private static func radicals(in marks: [Mark]) -> [Piece]? {
    let radicals = marks.compactMap { mark in
      mark.radicandBounds.map { (id: mark.stroke.id, bounds: $0) }
    }.sorted { $0.bounds.minX < $1.bounds.minX }
    guard let first = radicals.first else { return nil }
    let rootIDs = Set(radicals.map(\.id))
    let operands = marks.filter { !rootIDs.contains($0.stroke.id) }
    // Each radical row shares the same vertical band.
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
      result += piecesOrOCR(prefix)
      let inside = operands.filter { $0.bounds.midX >= bounds.minX && $0.bounds.midX <= bounds.maxX }
      guard !inside.isEmpty else { return nil }
      result.append(.radical(piecesOrOCR(inside)))
      left = bounds.maxX
    }
    result += piecesOrOCR(operands.filter { $0.bounds.midX > left })
    return result
  }

  private static func fraction(in marks: [Mark]) -> [Piece]? {
    let bars = marks.filter { $0.bounds.width >= 16 && isHorizontal($0.bounds) }
      .sorted { $0.bounds.width > $1.bounds.width }
    for bar in bars {
      let bounds = bar.bounds
      let horizontalTolerance = bounds.width * 0.08
      let verticalReach = max(26, bounds.width * 0.9)
      let nearby = marks.filter { mark in
        mark.stroke.id != bar.stroke.id
          && mark.bounds.midX >= bounds.minX - horizontalTolerance
          && mark.bounds.midX <= bounds.maxX + horizontalTolerance
          && abs(mark.bounds.midY - bounds.midY) <= verticalReach
      }
      let margin = max(2, bounds.height / 2)
      let above = nearby.filter { $0.bounds.maxY < bounds.midY - margin }
      let below = nearby.filter { $0.bounds.minY > bounds.midY + margin }
      guard let numerator = boundsOf(above), let denominator = boundsOf(below),
        above.count + below.count == nearby.count,
        numerator.height >= 5, denominator.height >= 5,
        bounds.midY - numerator.maxY <= max(10, numerator.height * 0.8),
        denominator.minY - bounds.midY <= max(10, denominator.height * 0.8)
      else { continue }

      let consumed = Set(nearby.map { $0.stroke.id } + [bar.stroke.id])
      let other = marks.filter { !consumed.contains($0.stroke.id) }
      guard other.allSatisfy({ abs($0.bounds.midX - bounds.midX) > bounds.width / 2 }),
        other.allSatisfy({ abs($0.bounds.midY - bounds.midY) <= verticalReach })
      else { continue }
      return piecesOrOCR(other.filter { $0.bounds.midX < bounds.midX })
        + [.fraction(numerator: piecesOrOCR(above), denominator: piecesOrOCR(below))]
        + piecesOrOCR(other.filter { $0.bounds.midX > bounds.midX })
    }
    return nil
  }

  private static func script(in marks: [Mark]) -> [Piece]? {
    guard let tallest = marks.map(\.bounds.height).max(), tallest >= 16 else { return nil }
    let ordered = marks.sorted { $0.bounds.midX < $1.bounds.midX }
    for base in ordered where base.bounds.height >= tallest * 0.72 {
      let bounds = base.bounds
      let height = bounds.height
      let candidates = ordered.filter {
        $0.bounds.midX > bounds.midX && $0.bounds.height <= height * 0.72
      }
      let raised = candidates.filter {
        $0.bounds.midY <= bounds.minY + height * 0.22 && $0.bounds.maxY <= bounds.minY + height * 0.48
      }
      let lowered = candidates.filter {
        $0.bounds.midY >= bounds.maxY - height * 0.06 && $0.bounds.minY >= bounds.minY + height * 0.62
      }
      for (kind, candidates) in [(Script.superscript, raised), (.subscriptText, lowered)] {
        guard let first = candidates.first,
          first.bounds.minX >= bounds.maxX - height * 0.22,
          first.bounds.minX <= bounds.maxX + height * 0.48
        else { continue }
        var right = first.bounds.maxX
        var scoped = [first]
        for next in candidates.dropFirst() {
          guard next.bounds.minX <= right + height * 0.22,
            abs(next.bounds.midY - first.bounds.midY) <= height * 0.3
          else { break }
          right = max(right, next.bounds.maxX)
          scoped.append(next)
        }
        guard let scope = boundsOf(scoped), scope.height >= 5 else { continue }
        let consumed = Set(scoped.map { $0.stroke.id })
        let other = ordered.filter { !consumed.contains($0.stroke.id) }
        let left = other.filter { $0.bounds.midX < first.bounds.midX }
        let after = other.filter { $0.bounds.midX >= first.bounds.midX }
        guard after.allSatisfy({ $0.bounds.midX > scope.maxX }),
          other.allSatisfy({ abs($0.bounds.midY - bounds.midY) < height })
        else { continue }
        return piecesOrOCR(left) + [.script(kind, piecesOrOCR(scoped))] + piecesOrOCR(after)
      }
    }
    return nil
  }

  // Vision can drop operators at the ends of expression fragments.
  private static func ordinaryPieces(_ marks: [Mark]) -> [Piece] {
    var remaining = marks.sorted { $0.bounds.midX < $1.bounds.midX }
    let leading = edgeOperator(Array(remaining.prefix(3)))
    if let leading { remaining.removeFirst(leading.count) }
    let trailing = edgeOperator(Array(remaining.reversed().prefix(3)))
    if let trailing { remaining.removeLast(trailing.count) }
    var pieces: [Piece] = []
    if let leading { pieces.append(.symbol(leading.symbol)) }
    if let bounds = boundsOf(remaining) {
      pieces.append(.ink(Part(strokes: remaining.map(\.stroke), bounds: bounds)))
    }
    if let trailing { pieces.append(.symbol(trailing.symbol)) }
    return pieces
  }

  private static func edgeOperator(_ marks: [Mark]) -> (symbol: String, count: Int)? {
    guard let first = marks.first else { return nil }
    if marks.count >= 3, let line = marks.first(where: { isHorizontal($0.bounds) }) {
      let dots = marks.filter { $0.stroke.id != line.stroke.id }.sorted { $0.bounds.midY < $1.bounds.midY }
      let width = line.bounds.width
      if dots.allSatisfy({
        $0.bounds.width < width * 0.25 && $0.bounds.height < width * 0.25
          && abs($0.bounds.midX - line.bounds.midX) <= width * 0.28
      }), line.bounds.midY - dots[0].bounds.midY >= 3, dots[1].bounds.midY - line.bounds.midY >= 3,
        dots[1].bounds.midY - dots[0].bounds.midY <= width * 1.5
      {
        return ("÷", 3)
      }
    }
    if marks.count >= 2 {
      let second = marks[1]
      if isPlus(first, second) { return ("+", 2) }
      if isHorizontal(first.bounds), isHorizontal(second.bounds),
        abs(first.bounds.midX - second.bounds.midX) <= first.bounds.width * 0.2,
        abs(first.bounds.width - second.bounds.width) <= first.bounds.width * 0.3,
        (3...first.bounds.width).contains(abs(first.bounds.midY - second.bounds.midY))
      {
        return ("=", 2)
      }
    }
    let neighboringStroke = marks.dropFirst().first
    let isolatedDash = neighboringStroke.map {
      abs($0.bounds.midX - first.bounds.midX) > first.bounds.width * 0.55
    } ?? true
    return isHorizontal(first.bounds) && isolatedDash ? ("−", 1) : nil
  }

  private static func isHorizontal(_ bounds: CGRect) -> Bool {
    bounds.width >= 7 && bounds.height <= bounds.width * 0.15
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

  private static func boundsOf(_ marks: [Mark]) -> CGRect? {
    guard !marks.isEmpty else { return nil }
    return marks.reduce(CGRect.null) { $0.union($1.bounds) }
  }
}
