import Foundation

enum MathematicalNotationFormatter {
  static func format(_ input: String, as format: MathematicalNotationFormat) -> String {
    guard format != .plainText, isMathematical(input) else { return input }
    let tex = tex(from: input)
    return switch format {
    case .plainText: input
    case .latex: tex
    case .mathJax: "\\(\(tex)\\)"
    }
  }

  static func markdown(_ input: String) -> String {
    input.split(separator: "\n", omittingEmptySubsequences: false).map { line in
      let source = String(line)
      guard !source.contains("$"), isMathematical(source) else { return source }
      let expression = tex(from: source)
      let unescapedWords = expression.replacingOccurrences(
        of: #"\\[a-zA-Z]+"#, with: "", options: .regularExpression)
      guard unescapedWords.range(of: #"\p{L}{2,}"#, options: .regularExpression) == nil else { return source }
      return "$\(expression)$"
    }.joined(separator: "\n")
  }

  private static func isMathematical(_ input: String) -> Bool {
    symbolReplacements.contains(where: { input.contains($0.0) })
      || input.range(
      of: #"\b(?:plus|minus|times|multiplied by|divided by|over|equals|equal to|squared|cubed|square root|cube root|to the power of|less than|greater than|alpha|beta|gamma|theta|pi|sin|cos|tan|log|ln|mod)\b|\\(?:frac|sqrt|left)\b|\b\p{L}!|\|[^|]+\||[0-9=+*/^_⁰¹²³⁴⁵⁶⁷⁸⁹₀₁₂₃₄₅₆₇₈₉ⁿᵢₙ∛∜-]"#,
      options: [.regularExpression, .caseInsensitive]
    ) != nil
  }

  private static func tex(from input: String) -> String {
    var value = formatRadicals(in: slashFractions(in: TextSanitizer.normalize(input)))
    value = replacing(
      value,
      pattern: #"\b([[:alnum:]]+)\s+to\s+the\s+power\s+of\s+([[:alnum:]]+)\b"#,
      with: #"$1^{$2}"#
    )
    value = replacing(value, pattern: #"\b([[:alnum:]]+)\s+squared\b"#, with: #"$1^{2}"#)
    value = replacing(value, pattern: #"\b([[:alnum:]]+)\s+cubed\b"#, with: #"$1^{3}"#)
    value = replacing(
      value,
      pattern: #"\bsquare\s+root\s+of\s+([[:alnum:]]+)\b"#,
      with: #"\\sqrt{$1}"#
    )
    value = replacing(value, pattern: #"\bcube\s+root\s+of\s+([[:alnum:]]+)\b"#, with: #"\\sqrt[3]{$1}"#)
    value = replacing(
      value,
      pattern: #"\b([[:alnum:]]+)\s+over\s+([[:alnum:]]+)\b"#,
      with: #"\\frac{$1}{$2}"#
    )
    value = replacing(value, pattern: #"(?<=[0-9])\s*[xX]\s*(?=[0-9])"#, with: "×")
    for (pattern, replacement) in phraseReplacements {
      value = replacing(value, pattern: pattern, with: replacement)
    }
    for (pattern, replacement) in wordReplacements {
      value = replacing(value, pattern: pattern, with: replacement)
    }
    value = replacing(
      value, pattern: #"\b(sin|cos|tan|arcsin|arccos|arctan|sinh|cosh|tanh|log|ln|exp)\s*(?=\()"#,
      with: #"\\$1"#)
    value = replacing(value, pattern: #"\bmod\b"#, with: #"\\bmod"#)
    value = formatUnicodeScripts(in: value)
    value = replacing(value, pattern: #"([\^_])\(([^()]*)\)"#, with: "$1{$2}")
    value = replacing(value, pattern: #"([\^_])([+-]?[0-9]+|\p{L})"#, with: "$1{$2}")
    for (symbol, replacement) in symbolReplacements {
      value = value.replacingOccurrences(of: symbol, with: replacement)
    }
    return TextSanitizer.normalize(value)
  }

  private static func slashFractions(in input: String) -> String {
    let operand = #"(?:\([^()/]+\)|\[[^\[\]/]+\]|[0-9]+(?:\.[0-9]+)?|\p{L})"#
    guard let pattern = try? NSRegularExpression(
      pattern: #"(?<![\p{L}\p{N}_/.:])("# + operand + #")\s*/\s*("# + operand + #")(?![\p{L}\p{N}_/.:])"#
    ) else { return input }
    let matches = pattern.matches(in: input, range: NSRange(input.startIndex..., in: input))
    var result = input
    for match in matches.reversed() {
      guard let span = Range(match.range, in: result),
        let top = Range(match.range(at: 1), in: result), let bottom = Range(match.range(at: 2), in: result)
      else { continue }
      func ungroup(_ operand: Substring) -> Substring {
        if operand.first == "(" || operand.first == "[" { return operand.dropFirst().dropLast() }
        return operand
      }
      result.replaceSubrange(span, with: "\\frac{\(ungroup(result[top]))}{\(ungroup(result[bottom]))}")
    }
    return result
  }

  private static func formatRadicals(in input: String) -> String {
    var value = input
    while let radical = value.lastIndex(where: { $0 == "√" || $0 == "∛" || $0 == "∜" }) {
      let command = switch value[radical] {
      case "∛": "\\sqrt[3]"
      case "∜": "\\sqrt[4]"
      default: "\\sqrt"
      }
      let tail = value[value.index(after: radical)...]
      let operand = tail.drop(while: \.isWhitespace)
      if operand.first == "(", let close = closingParenthesis(in: operand) {
        let radicand = operand[operand.index(after: operand.startIndex)..<close]
        value.replaceSubrange(radical...close, with: "\(command){\(radicand)}")
      } else {
        let radicand = operand.prefix(while: { $0.isLetter || $0.isNumber || $0 == "." })
        value.replaceSubrange(radical..<radicand.endIndex, with: "\(command){\(radicand)}")
      }
    }
    return value
  }

  private static func formatUnicodeScripts(in source: String) -> String {
    var result = ""
    var marker: Character?
    for character in source {
      let upper = superscripts[character]
      let mapped = upper ?? subscripts[character]
      let nextMarker: Character? = upper != nil ? "^" : mapped != nil ? "_" : nil
      if nextMarker != marker {
        if marker != nil { result.append("}") }
        if let nextMarker { result += "\(nextMarker){" }
      }
      marker = nextMarker
      result.append(mapped ?? character)
    }
    if marker != nil { result.append("}") }
    return result
  }

  private static let superscripts = Dictionary(uniqueKeysWithValues: zip("⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻ⁿ", "0123456789+-n"))
  private static let subscripts = Dictionary(uniqueKeysWithValues: zip("₀₁₂₃₄₅₆₇₈₉₊₋ᵢₙ", "0123456789+-in"))

  private static func closingParenthesis(in operand: Substring) -> String.Index? {
    var depth = 0
    for index in operand.indices {
      switch operand[index] {
      case "(": depth += 1
      case ")":
        depth -= 1
        if depth == 0 { return index }
      default: break
      }
    }
    return nil
  }

  private static func replacing(_ value: String, pattern: String, with replacement: String) -> String {
    value.replacingOccurrences(
      of: pattern,
      with: replacement,
      options: [.regularExpression, .caseInsensitive]
    )
  }

  private static let phraseReplacements = [
    (#"\bless\s+than\s+or\s+equal\s+to\b"#, #"\\le"#),
    (#"\bgreater\s+than\s+or\s+equal\s+to\b"#, #"\\ge"#),
    (#"\bnot\s+equal\s+to\b"#, #"\\ne"#),
    (#"\bmultiplied\s+by\b"#, #"\\times"#),
    (#"\bdivided\s+by\b"#, #"\\div"#),
    (#"\bequal\s+to\b"#, "="),
    (#"\bless\s+than\b"#, "<"),
    (#"\bgreater\s+than\b"#, ">"),
    (#"\bopen\s+parenthesis\b"#, "("),
    (#"\bclose\s+parenthesis\b"#, ")"),
  ]

  private static let wordReplacements = [
    (#"\bzero\b"#, "0"), (#"\bone\b"#, "1"), (#"\btwo\b"#, "2"),
    (#"\bthree\b"#, "3"), (#"\bfour\b"#, "4"), (#"\bfive\b"#, "5"),
    (#"\bsix\b"#, "6"), (#"\bseven\b"#, "7"), (#"\beight\b"#, "8"),
    (#"\bnine\b"#, "9"), (#"\bten\b"#, "10"), (#"\bplus\b"#, "+"),
    (#"\bminus\b"#, "-"), (#"\btimes\b"#, #"\\times"#), (#"\bequals\b"#, "="),
    (#"\balpha\b"#, #"\\alpha"#), (#"\bbeta\b"#, #"\\beta"#),
    (#"\bgamma\b"#, #"\\gamma"#), (#"\btheta\b"#, #"\\theta"#), (#"\bpi\b"#, #"\\pi"#),
  ]

  private static let symbolReplacements = [
    ("×", #" \times "#), ("÷", #" \div "#), ("·", #" \cdot "#), ("−", "-"),
    ("±", #" \pm "#), ("≤", #" \le "#), ("≥", #" \ge "#), ("≠", #" \ne "#),
    ("≈", #" \approx "#), ("≡", #" \equiv "#), ("∝", #" \propto "#), ("∈", #" \in "#),
    ("∉", #" \notin "#), ("∞", #" \infty "#), ("∑", #" \sum "#), ("∏", #" \prod "#),
    ("∫", #" \int "#), ("∮", #" \oint "#), ("∂", #" \partial "#), ("∇", #" \nabla "#), ("°", #"^{\circ}"#),
    ("α", #"\alpha "#), ("β", #"\beta "#), ("γ", #"\gamma "#), ("δ", #"\delta "#),
    ("θ", #"\theta "#), ("λ", #"\lambda "#), ("π", #"\pi "#), ("σ", #"\sigma "#),
    ("%", #"\%"#), ("√", #"\sqrt"#),
  ]
}
