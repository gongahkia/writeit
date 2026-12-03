import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ScratchpadView: View {
  static let windowID = "scratchpad"

  @ObservedObject var model: ScratchpadModel
  @ObservedObject var preferences: Preferences
  @State private var isErasing = false
  @State private var format = ScratchpadOutputFormat.plainText
  @State private var exportMessage: String?

  var body: some View {
    HSplitView {
      ScratchpadCanvas(session: model.session, model: model, style: preferences.inkStyle, isErasing: isErasing)
        .frame(minWidth: 300, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
      outputPane
        .frame(minWidth: 280, idealWidth: 330, maxHeight: .infinity)
    }
    .toolbar {
      Picker("Drawing tool", selection: $isErasing) {
        Label("Pen", systemImage: "pencil.tip").tag(false)
        Label("Eraser", systemImage: "eraser").tag(true)
      }
      .pickerStyle(.segmented)
      .help("Choose the pen or stroke eraser")
      Button("Undo", systemImage: "arrow.uturn.backward", action: model.undo)
        .keyboardShortcut("z", modifiers: .command)
        .disabled(!model.canUndo)
      Button("Clear", systemImage: "trash", action: model.clear)
        .disabled(model.session.strokes.isEmpty)
    }
    .onChange(of: formats, initial: true) { previous, current in
      if !current.contains(format) { format = .plainText }
      if current.count > ScratchpadOutputFormat.textFormats.count,
        previous.count == ScratchpadOutputFormat.textFormats.count,
        model.text.isEmpty,
        let firstDiagram = current.dropFirst(ScratchpadOutputFormat.textFormats.count).first
      {
        format = firstDiagram
      }
    }
    .onChange(of: model.isUpdating) { _, updating in
      if updating { exportMessage = nil }
    }
    .onChange(of: format) { _, _ in exportMessage = nil }
    .onChange(of: format.mathFormat != .plainText, initial: true) { _, enabled in
      model.setMathRecognition(enabled)
    }
    .onChange(of: preferences.recognitionLanguage) { _, _ in model.refresh() }
    .onChange(of: preferences.recognitionBackendID) { _, _ in model.refresh() }
  }

  private var outputPane: some View {
    let data = outputData
    let source = format == .richText ? nil : data.map { String(decoding: $0, as: UTF8.self) }
    return VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("Live output").font(.headline)
        Spacer(minLength: 8)
        Picker("Output format", selection: $format) {
          ForEach(formats) { item in Text(item.title).tag(item) }
        }
        .labelsHidden()
        .fixedSize()
      }
      .padding(12)
      Divider()
      if format == .richText, data != nil {
        ScrollView {
          Text(AttributedString(model.document.richText()))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .accessibilityIdentifier("scratchpad.output")
      } else if let source {
        ScrollView(format.isDiagram ? [.horizontal, .vertical] : .vertical) {
          Text(source)
            .font(.system(.body, design: .monospaced))
            .foregroundStyle(model.isUpdating ? .secondary : .primary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .accessibilityIdentifier("scratchpad.output")
      } else {
        Text(model.isUpdating ? "Reading ink…" : "Your transcript will appear here.")
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      Divider()
      HStack {
        Button("Copy") {
          if format == .richText, let data {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            exportMessage = pasteboard.setData(data, forType: .rtf) ? "Copied" : "Copy failed"
          } else if let source {
            exportMessage = SystemAccessibilityDeliveryOperations().copy(source) ? "Copied" : "Copy failed"
          }
        }
        .disabled(data == nil || model.isUpdating)
        Button("Save…") {
          if let data { save(data, as: format) }
        }
        .disabled(data == nil || model.isUpdating)
        Spacer()
        Button("Refresh", systemImage: "arrow.clockwise") { model.refresh(immediately: true) }
          .labelStyle(.iconOnly)
          .help("Recognize the current ink again")
          .disabled(model.session.strokes.isEmpty || model.isUpdating)
      }
      .padding([.horizontal, .top], 12)
      Text(status)
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding([.horizontal, .bottom], 12)
        .padding(.top, 6)
        .frame(minHeight: 38, alignment: .topLeading)
    }
  }

  private var status: String {
    if model.isUpdating { return "Updating on this Mac…" }
    if let message = exportMessage ?? model.message { return message }
    if let uml = model.diagrams?.uml { return "UML \(uml.title) detected" }
    if model.diagrams?.flowchart != nil { return "Flowchart detected" }
    return "On-device recognition"
  }

  private var formats: [ScratchpadOutputFormat] {
    let text = ScratchpadOutputFormat.textFormats
    if let uml = model.diagrams?.uml { return text + uml.availableExportFormats.map(ScratchpadOutputFormat.uml) }
    if model.diagrams?.flowchart != nil { return text + DiagramExportFormat.allCases.map(ScratchpadOutputFormat.flowchart) }
    return text
  }

  private var outputData: Data? {
    switch format {
    case .flowchart(let output):
      guard let diagram = model.diagrams?.flowchart else { return nil }
      return try? FlowchartDiagramExportCodec.encode(diagram, format: output, direction: preferences.flowchartDirection)
    case .uml(let output):
      guard let diagram = model.diagrams?.uml else { return nil }
      return try? UMLDiagramExportCodec.encode(diagram, format: output)
    case .richText:
      let text = model.document.richText()
      guard text.length > 0 else { return nil }
      return try? text.data(
        from: NSRange(location: 0, length: text.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    case .plainText, .markdownMath, .markdown, .org, .latex:
      guard !model.text.isEmpty, let textFormat = format.textFormat else { return nil }
      return Data(model.document.source(as: textFormat).utf8)
    }
  }

  private func save(_ data: Data, as format: ScratchpadOutputFormat) {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [format.contentType]
    panel.nameFieldStringValue = "WriteIt Scratchpad.\(format.fileExtension)"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try InkExportFileStore.write(data, to: url)
      exportMessage = "Saved \(url.lastPathComponent)"
    } catch {
      exportMessage = "Couldn’t save the output."
    }
  }
}

private struct ScratchpadCanvas: View {
  @ObservedObject var session: CaptureSession
  let model: ScratchpadModel
  let style: InkStyle
  let isErasing: Bool

  var body: some View {
    GeometryReader { viewport in
      ScrollView([.horizontal, .vertical]) {
        canvas
      }
      .task(id: viewport.size) { model.fitCanvas(to: viewport.size) }
    }
  }

  private var canvas: some View {
    let erase: (([CGPoint]) -> Void)? = isErasing ? { model.erase($0) } : nil
    return InkCanvas(session: session, style: style, inkColor: .primary, resizesInk: false, erase: erase)
      .overlay(alignment: .topLeading) {
        if session.strokes.isEmpty {
          Text("Write or draw here")
            .foregroundStyle(.secondary)
            .padding(16)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
      .frame(width: session.canvasSize.width, height: session.canvasSize.height)
      .background(Color(nsColor: .textBackgroundColor))
      .accessibilityIdentifier("scratchpad.canvas")
  }
}

private enum ScratchpadOutputFormat: Hashable, Identifiable {
  case plainText, richText, markdownMath, markdown, org, latex
  case flowchart(DiagramExportFormat)
  case uml(UMLDiagramExportFormat)

  static let textFormats: [Self] = [.plainText, .richText, .markdownMath, .markdown, .org, .latex]
  var id: Self { self }

  var title: String {
    switch self {
    case .plainText: "Plain text"
    case .richText: "Rich Text"
    case .markdown: "Markdown"
    case .org: "Org"
    case .latex: "LaTeX"
    case .markdownMath: "Markdown + MathJax"
    case .flowchart(let format): format.title
    case .uml(let format): format.title
    }
  }

  var fileExtension: String {
    switch self {
    case .plainText: "txt"
    case .richText: "rtf"
    case .markdown, .markdownMath: "md"
    case .org: "org"
    case .latex: "tex"
    case .flowchart(let format): format.fileExtension
    case .uml(let format): format.fileExtension
    }
  }

  var mathFormat: MathematicalNotationFormat {
    switch self {
    case .latex: .latex
    case .markdownMath: .mathJax
    default: .plainText
    }
  }

  var isDiagram: Bool { !Self.textFormats.contains(self) }

  var textFormat: ScratchpadDocument.TextFormat? {
    switch self {
    case .plainText: .plainText
    case .markdown: .markdown
    case .markdownMath: .markdownMath
    case .org: .org
    case .latex: .latex
    case .richText, .flowchart, .uml: nil
    }
  }

  var contentType: UTType {
    switch self {
    case .flowchart(let format): format.contentType
    case .uml(let format): format.contentType
    default: UTType(filenameExtension: fileExtension, conformingTo: .plainText) ?? .plainText
    }
  }
}
