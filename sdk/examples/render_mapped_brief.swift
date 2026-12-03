import AppKit
import CoreText
import Foundation

struct Section {
  let heading: String
  let line: Int
  var body: [String] = []
}

struct RenderError: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

func render(_ source: URL, to pdf: URL) throws {
  guard pdf.pathExtension.lowercased() == "pdf", source.resolvingSymlinksInPath() != pdf.resolvingSymlinksInPath() else {
    throw RenderError("Choose a PDF output separate from the brief.")
  }
  var sections: [Section] = []
  let text = try String(contentsOf: source, encoding: .utf8)
  for (index, line) in text.components(separatedBy: .newlines).enumerated() {
    if line.hasPrefix("## ") {
      let heading = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
      guard !heading.isEmpty else { throw RenderError("Section headings must have text.") }
      sections.append(Section(heading: heading, line: index + 1))
    } else if !sections.isEmpty {
      sections[sections.count - 1].body.append(line)
    }
  }
  guard !sections.isEmpty else { throw RenderError("Write at least one section starting with ##.") }

  var media = CGRect(x: 0, y: 0, width: 612, height: 792)
  let contentBounds = media.insetBy(dx: 52, dy: 56)
  let data = NSMutableData()
  guard let sink = CGDataConsumer(data: data as CFMutableData),
    let context = CGContext(consumer: sink, mediaBox: &media, nil) else {
    throw RenderError("Could not prepare the PDF renderer.")
  }
  var regions: [[String: Any]] = []
  for (index, section) in sections.enumerated() {
    let content = NSMutableAttributedString(string: section.heading + "\n\n", attributes: [.font: NSFont.boldSystemFont(ofSize: 24)])
    content.append(NSAttributedString(string: section.body.joined(separator: "\n"),
                                      attributes: [.font: NSFont.systemFont(ofSize: 15)]))
    let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(content),
      CFRange(location: 0, length: 0), CGPath(rect: contentBounds, transform: nil), nil)
    guard CTFrameGetVisibleStringRange(frame).length == content.length else {
      throw RenderError("Each section in this example must fit on one page.")
    }
    context.beginPDFPage(nil)
    CTFrameDraw(frame, context)
    context.endPDFPage()
    regions.append([
      "page": index + 1,
      "boundsInPDFPoints": ["x": contentBounds.minX, "y": contentBounds.minY,
                             "width": contentBounds.width, "height": contentBounds.height],
      "source": ["path": source.lastPathComponent, "sectionID": section.heading, "line": section.line],
    ])
  }
  context.closePDF()
  try (data as Data).write(to: pdf, options: .atomic)
  FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: regions, options: [.prettyPrinted, .sortedKeys]))
}

do {
  guard CommandLine.arguments.count == 3 else {
    throw RenderError("Usage: swift sdk/examples/render_mapped_brief.swift <brief.md> <brief.pdf>")
  }
  try render(URL(fileURLWithPath: CommandLine.arguments[1]), to: URL(fileURLWithPath: CommandLine.arguments[2]))
} catch {
  FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
  exit(1)
}
