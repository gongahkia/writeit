import Foundation

enum VisionWritingLayout {
  static func rows(from fragments: [RecognizedTextLine], rightToLeft: Bool) -> [RecognizedTextLine] {
    guard fragments.count > 1, fragments.allSatisfy({ $0.bounds != nil }) else { return fragments }
    var rows: [[RecognizedTextLine]] = []
    let ordered = fragments.sorted { ($0.bounds?.midY ?? 0) > ($1.bounds?.midY ?? 0) }
    for fragment in ordered {
      guard let bounds = fragment.bounds else { continue }
      let matchingRow = rows.indices.first { index in
        guard let anchor = rows[index].first?.bounds else { return false }
        let overlap = min(bounds.maxY, anchor.maxY) - max(bounds.minY, anchor.minY)
        return overlap >= min(bounds.height, anchor.height) * 0.55
          && abs(bounds.midY - anchor.midY) <= max(bounds.height, anchor.height) * 0.45
      }
      if let matchingRow { rows[matchingRow].append(fragment) }
      else { rows.append([fragment]) }
    }
    return rows.compactMap { row in
      let ordered = row.sorted {
        let left = $0.bounds?.minX ?? 0
        let right = $1.bounds?.minX ?? 0
        return rightToLeft ? left > right : left < right
      }
      guard let first = ordered.first else { return nil }
      guard ordered.count > 1 else { return first }
      var text = ""
      var bounds = CGRect.null
      var words: [RecognizedTextLine.Word] = []
      for fragment in ordered {
        guard let box = fragment.bounds else { continue }
        if !text.isEmpty { text += " " }
        let start = text.count
        if fragment.words.isEmpty {
          words.append(.init(range: start..<(start + fragment.text.count), bounds: box))
        } else {
          words += fragment.words.map { .init(range: $0.range.offset(by: start), bounds: $0.bounds) }
        }
        bounds = bounds.union(box)
        text += fragment.text
      }
      return RecognizedTextLine(
        text: text, confidence: ordered.map(\.confidence).min() ?? first.confidence,
        bounds: bounds, words: words)
    }
  }
}

private extension Range<Int> {
  func offset(by count: Int) -> Self { (lowerBound + count)..<(upperBound + count) }
}
