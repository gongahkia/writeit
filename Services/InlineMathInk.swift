import Foundation

enum InlineMathInk {
  indirect enum Piece {
    case ink(Part)
    case symbol(String)
    case radical([Piece])
    case fraction(numerator: [Piece], denominator: [Piece])
    case group(Bracket, [Piece])
    case script(Script, [Piece])
  }

  enum Bracket {
    case parenthesis, square, brace

    var opening: String {
      switch self {
      case .parenthesis: "("
      case .square: "["
      case .brace: "\\{"
      }
    }

    var closing: String {
      switch self {
      case .parenthesis: ")"
      case .square: "]"
      case .brace: "\\}"
      }
    }
  }

  struct Row {
    let pieces: [Piece]
    let bounds: CGRect
    let strokes: [InkStroke]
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

    var isSingleFork: Bool {
      guard strokes.count == 2, bounds.height >= 12, bounds.width >= bounds.height * 0.40 else { return false }
      let paths = strokes.map { $0.points.map { CGPoint(x: $0.x, y: $0.y) } }
      guard paths.allSatisfy({ $0.count >= 2 }) else { return false }
      let ends = paths.flatMap { [$0.first, $0.last].compactMap { $0 } }
      let sorted = ends.sorted { $0.y < $1.y }
      let left = sorted[0].x < sorted[1].x ? sorted[0] : sorted[1]
      let right = sorted[0].x < sorted[1].x ? sorted[1] : sorted[0]
      let joint = sorted[2]
      let bottom = sorted[3]
      guard right.y <= bounds.minY + bounds.height * 0.27,
        left.y <= bounds.minY + bounds.height * 0.27,
        right.x - left.x >= bounds.width * 0.68,
        joint.y >= bounds.minY + bounds.height * 0.28,
        joint.y <= bounds.minY + bounds.height * 0.70,
        joint.x > left.x + bounds.width * 0.18,
        joint.x < right.x - bounds.width * 0.18,
        abs(bottom.x - joint.x) <= bounds.width * 0.34,
        let stem = paths.first(where: { $0.first == bottom || $0.last == bottom })
      else { return false }
      return zip(stem, stem.dropFirst()).contains { start, end in
        guard joint.y >= min(start.y, end.y), joint.y <= max(start.y, end.y), start.y != end.y else { return false }
        let x = start.x + (end.x - start.x) * (joint.y - start.y) / (end.y - start.y)
        return abs(joint.x - x) <= max(4, bounds.width * 0.16)
      }
    }

    var isSingleTwo: Bool {
      guard strokes.count == 1, let stroke = strokes.first, let mark = Mark(stroke),
        mark.points.count >= 5, let first = mark.points.first, let last = mark.points.last,
        bounds.height >= 12, (0.45...1.25).contains(bounds.width / bounds.height)
      else { return false }
      let left = bounds.minX
      let top = bounds.minY
      let width = bounds.width
      let height = bounds.height
      guard first.x <= left + width * 0.25, first.y <= top + height * 0.17,
        last.x >= left + width * 0.75, last.y >= top + height * 0.80,
        let hook = mark.points.firstIndex(where: {
          $0.x >= left + width * 0.68 && (top + height * 0.22...top + height * 0.55).contains($0.y)
        }),
        let foot = mark.points.indices.dropFirst(hook + 1).first(where: {
          mark.points[$0].x <= left + width * 0.48 && mark.points[$0].y >= top + height * 0.80
        })
      else { return false }
      // A two has a curved upper hook and then a flat foot drawn to the right.
      return mark.points[..<hook].contains { $0.x >= left + width * 0.38 && $0.y > top + height * 0.08 }
        && mark.points[foot...].allSatisfy { abs($0.y - last.y) <= height * 0.14 }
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

    var delimiter: (kind: Bracket, opens: Bool)? {
      guard bounds.height >= 14, bounds.width >= 4, bounds.width <= bounds.height * 0.57,
        let first = points.first, let last = points.last,
        abs(first.y - last.y) >= bounds.height * 0.85,
        abs(first.x - last.x) <= bounds.width * 0.35
      else { return nil }
      func x(at fraction: CGFloat) -> CGFloat? {
        let y = bounds.minY + fraction * bounds.height
        for (start, end) in zip(points, points.dropFirst()) {
          guard min(start.y, end.y) <= y, max(start.y, end.y) >= y, start.y != end.y else { continue }
          return start.x + (end.x - start.x) * (y - start.y) / (end.y - start.y)
        }
        return nil
      }
      guard let middle = x(at: 0.5), let topSpine = x(at: 0.12), let bottomSpine = x(at: 0.88),
        let upperShoulder = x(at: 0.25), let lowerShoulder = x(at: 0.75),
        let upperTip = x(at: 0.38), let lowerTip = x(at: 0.62)
      else { return nil }
      let endsX = (first.x + last.x) / 2
      guard abs(endsX - middle) >= bounds.width * 0.64 else { return nil }
      let isSquare = max(abs(topSpine - middle), abs(bottomSpine - middle)) <= bounds.width * 0.2
      let isBrace = max(abs(upperTip - upperShoulder), abs(lowerTip - lowerShoulder)) <= bounds.width * 0.14
        && min(abs(upperTip - middle), abs(lowerTip - middle)) >= bounds.width * 0.25
      return (isSquare ? .square : isBrace ? .brace : .parenthesis, endsX > middle)
    }
  }

  static func pieces(in strokes: [InkStroke]) -> [Piece]? {
    structuredPieces(strokes.compactMap(Mark.init))
  }

  static func structuredRows(in strokes: [InkStroke]) -> [Row]? {
    let marks = strokes.compactMap(Mark.init)
    let grouped = writingRows(marks)
    let parsed = grouped.map { (marks: $0, pieces: structuredPieces($0)) }
    if parsed.contains(where: { $0.pieces != nil }) {
      return parsed.compactMap { row in
        boundsOf(row.marks).map {
          Row(pieces: row.pieces ?? ordinaryPieces(row.marks), bounds: $0, strokes: row.marks.map(\.stroke))
        }
      }
    }
    guard let pieces = structuredPieces(marks), let bounds = boundsOf(marks) else { return nil }
    return [Row(pieces: pieces, bounds: bounds, strokes: strokes)]
  }

  private static func structuredPieces(_ marks: [Mark]) -> [Piece]? {
    bracketed(in: marks) ?? fraction(in: marks) ?? radicals(in: marks) ?? script(in: marks)
  }

  private static func bracketed(in marks: [Mark]) -> [Piece]? {
    let delimiters = marks.compactMap { mark in mark.delimiter.map { (mark: mark, kind: $0.kind, opens: $0.opens) } }
      .sorted { $0.mark.bounds.midX < $1.mark.bounds.midX }
    for opening in delimiters where opening.opens {
      let bracket = opening.mark.bounds
      var depth = 0
      for closing in delimiters where closing.kind == opening.kind && closing.mark.bounds.midX > bracket.midX {
        let end = closing.mark.bounds
        guard abs(end.midY - bracket.midY) <= bracket.height * 0.28,
          (0.72...1.4).contains(end.height / bracket.height)
        else { continue }
        if closing.opens { depth += 1; continue }
        if depth > 0 { depth -= 1; continue }
        let remaining = marks.filter { $0.stroke.id != opening.mark.stroke.id && $0.stroke.id != closing.mark.stroke.id }
        guard remaining.allSatisfy({ abs($0.bounds.midY - bracket.midY) <= bracket.height * 0.70 }) else { break }
        let body = remaining.filter { $0.bounds.midX > bracket.midX && $0.bounds.midX < end.midX }
        guard !body.isEmpty else { break }
        let before = remaining.filter { $0.bounds.midX <= bracket.midX }
        let after = remaining.filter { $0.bounds.midX >= end.midX }
        return piecesOrOCR(before) + [.group(opening.kind, piecesOrOCR(body))] + piecesOrOCR(after)
      }
    }
    return nil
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

  private struct FractionLayout {
    let bar: Mark
    let above: [Mark]
    let below: [Mark]
    let height: CGFloat

    var marks: [Mark] { [bar] + above + below }
    var anchor: CGRect {
      CGRect(x: bar.bounds.minX, y: bar.bounds.midY - height * 0.6, width: bar.bounds.width, height: height * 1.2)
    }
  }

  private static func fractionLayouts(in marks: [Mark]) -> [FractionLayout] {
    let bars = marks.filter { $0.bounds.width >= 16 && isHorizontal($0.bounds) }
      .sorted { $0.bounds.width > $1.bounds.width }
    var remaining = marks
    var layouts: [FractionLayout] = []
    for bar in bars where remaining.contains(where: { $0.stroke.id == bar.stroke.id }) {
      guard let layout = fractionLayout(bar: bar, in: remaining) else { continue }
      let consumed = Set(layout.marks.map(\.stroke.id))
      remaining.removeAll { consumed.contains($0.stroke.id) }
      layouts.append(layout)
    }
    return layouts
  }

  private static func fractionLayout(bar: Mark, in marks: [Mark]) -> FractionLayout? {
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
      .sorted { $0.bounds.maxY > $1.bounds.maxY }
    let below = nearby.filter { $0.bounds.minY > bounds.midY + margin }
      .sorted { $0.bounds.minY < $1.bounds.minY }
    guard above.count + below.count == nearby.count else { return nil }
    let numerator = nearestInk(above, aboveBar: true, width: bounds.width)
    let denominator = nearestInk(below, aboveBar: false, width: bounds.width)
    guard let top = boundsOf(numerator), let bottom = boundsOf(denominator),
      top.height >= 5, bottom.height >= 5,
      top.minX >= bounds.minX - horizontalTolerance * 2,
      top.maxX <= bounds.maxX + horizontalTolerance * 2,
      bottom.minX >= bounds.minX - horizontalTolerance * 2,
      bottom.maxX <= bounds.maxX + horizontalTolerance * 2,
      bounds.midY - top.maxY <= max(10, top.height * 0.8),
      bottom.minY - bounds.midY <= max(10, bottom.height * 0.8)
    else { return nil }
    return FractionLayout(bar: bar, above: numerator, below: denominator, height: max(top.height, bottom.height))
  }

  private static func nearestInk(_ marks: [Mark], aboveBar: Bool, width: CGFloat) -> [Mark] {
    guard let first = marks.first else { return [] }
    var bound = first.bounds
    var group = [first]
    for mark in marks.dropFirst() {
      let gap = aboveBar ? bound.minY - mark.bounds.maxY : mark.bounds.minY - bound.maxY
      guard gap <= max(6, min(width * 0.15, max(bound.height, mark.bounds.height) * 0.32)) else { break }
      group.append(mark)
      bound = bound.union(mark.bounds)
    }
    return group
  }

  private static func fraction(in marks: [Mark]) -> [Piece]? {
    guard let layout = fractionLayouts(in: marks).first else { return nil }
    let bounds = layout.bar.bounds
    let consumed = Set(layout.marks.map(\.stroke.id))
    let other = marks.filter { !consumed.contains($0.stroke.id) }
    guard other.allSatisfy({
      abs($0.bounds.midX - bounds.midX) > bounds.width / 2
        && abs($0.bounds.midY - bounds.midY) <= max(26, layout.height * 0.75)
    }) else { return nil }
    return piecesOrOCR(other.filter { $0.bounds.midX < bounds.midX })
      + [.fraction(numerator: piecesOrOCR(layout.above), denominator: piecesOrOCR(layout.below))]
      + piecesOrOCR(other.filter { $0.bounds.midX > bounds.midX })
  }

  private struct WritingBand {
    let anchor: CGRect
    var marks: [Mark]

    func distance(to bounds: CGRect) -> CGFloat? {
      let height = max(anchor.height, bounds.height)
      let distance = abs(anchor.midY - bounds.midY)
      if distance <= max(6, height * 0.60) { return distance }

      // Smaller scripts can sit outside the normal line band, close to the right of their base.
      guard bounds.height <= anchor.height * 0.72, distance <= anchor.height * 0.94,
        marks.contains(where: {
          $0.bounds.height >= anchor.height * 0.6
            && bounds.minX >= $0.bounds.maxX - anchor.height * 0.18
            && bounds.minX <= $0.bounds.maxX + anchor.height * 0.44
        }) else { return nil }
      return distance
    }
  }

  private static func writingRows(_ marks: [Mark]) -> [[Mark]] {
    // Keep each stacked fraction together and use its bar as the baseline for nearby operators.
    let fractions = fractionLayouts(in: marks)
    let consumed = Set(fractions.flatMap { $0.marks.map(\.stroke.id) })
    let units = fractions.map { WritingBand(anchor: $0.anchor, marks: $0.marks) }
      + marks.filter { !consumed.contains($0.stroke.id) }.map { WritingBand(anchor: $0.bounds, marks: [$0]) }
    var bands: [WritingBand] = []
    for unit in units.sorted(by: { $0.anchor.height > $1.anchor.height }) {
      let closest = bands.indices.compactMap { index in bands[index].distance(to: unit.anchor).map { (index, $0) } }
        .min { $0.1 < $1.1 }
      if let closest { bands[closest.0].marks += unit.marks }
      else { bands.append(unit) }
    }
    return bands.sorted { $0.anchor.midY < $1.anchor.midY }.map(\.marks)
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
        (3...(first.bounds.width * 1.35)).contains(abs(first.bounds.midY - second.bounds.midY))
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
