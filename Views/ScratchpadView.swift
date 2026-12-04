import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ScratchpadView: View {
  static let windowID = "scratchpad"

  @ObservedObject var model: ScratchpadModel
  @ObservedObject var preferences: Preferences
  @State private var tool = ScratchpadTool.pen
  @State private var format = ScratchpadOutputFormat.plainText
  @State private var exportMessage: String?
  @State private var reviewingFlowchart = false
  @AppStorage("scratchpad.preservesLineBreaks") private var preservesLineBreaks = true

  var body: some View {
    VStack(spacing: 0) {
      pageControls.disabled(!model.isNotebookReady)
      if let message = model.storageMessage {
        HStack {
          Text(message).font(.callout)
          Spacer()
          Button(model.isNotebookReady ? "Retry Autosave" : "Retry Opening", action: model.retryStorage)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary)
        .accessibilityIdentifier("scratchpad.storage")
      }
      Divider()
      HSplitView {
        ScratchpadCanvas(session: model.session, model: model, style: preferences.inkStyle, tool: tool)
          .id(model.activePageID)
          .allowsHitTesting(model.isNotebookReady)
          .frame(minWidth: 300, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
        outputPane
          .frame(minWidth: 280, idealWidth: 330, maxHeight: .infinity)
      }
    }
    .onAppear(perform: model.openNotebook)
    .onDisappear(perform: model.flush)
    .toolbar {
      Picker("Drawing tool", selection: $tool) {
        Label("Pen", systemImage: "pencil.tip").tag(ScratchpadTool.pen)
        Label("Eraser", systemImage: "eraser").tag(ScratchpadTool.eraser)
        Label("Review Ink", systemImage: "viewfinder").tag(ScratchpadTool.review)
      }
      .pickerStyle(.segmented)
      Button("Undo", systemImage: "arrow.uturn.backward", action: model.undo)
        .keyboardShortcut("z", modifiers: .command)
        .disabled(!model.canUndo)
      Button("Clear", systemImage: "trash", action: model.clear)
        .disabled(model.session.strokes.isEmpty)
    }
    .sheet(item: Binding(get: { model.inkReview }, set: { if $0 == nil { model.dismissInkReview() } })) { review in
      ScratchpadInkReviewSheet(model: model, reviewID: review.id) {
        if format.isDiagram { format = .richText }
        model.resolveInkReview(asImage: true)
      }
    }
    .sheet(isPresented: $reviewingFlowchart) {
      ScratchpadFlowchartReview(model: model)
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
    .onChange(of: model.activePageID) { _, _ in exportMessage = nil }
    .onChange(of: format) { _, _ in exportMessage = nil }
    .onChange(of: format.mathFormat != .plainText, initial: true) { _, enabled in
      model.setMathRecognition(enabled)
    }
    .onChange(of: preferences.recognitionLanguage) { _, _ in model.refresh() }
    .onChange(of: preferences.secondaryRecognitionLanguage) { _, _ in model.refresh() }
    .onChange(of: preferences.recognitionBackendID) { _, _ in model.refresh() }
  }

  private var pageControls: some View {
    let position = model.pages.firstIndex(of: model.activePageID) ?? 0
    return HStack(spacing: 8) {
      Button("Previous Page", systemImage: "chevron.left") {
        if position > 0 { model.openPage(model.pages[position - 1]) }
      }
      .labelStyle(.iconOnly)
      .disabled(position == 0)
      .help("Previous page")
      Menu("Page \(position + 1) of \(model.pages.count)") {
        Picker("Page", selection: Binding(get: { model.activePageID }, set: { model.openPage($0) })) {
          ForEach(Array(model.pages.enumerated()), id: \.element) { offset, page in
            Text("Page \(offset + 1)").tag(page)
          }
        }
        .pickerStyle(.inline)
      }
      .fixedSize()
      .monospacedDigit()
      Button("Next Page", systemImage: "chevron.right") {
        if position + 1 < model.pages.count { model.openPage(model.pages[position + 1]) }
      }
      .labelStyle(.iconOnly)
      .disabled(position + 1 >= model.pages.count)
      .help("Next page")
      Spacer()
      Button("New Page", systemImage: "plus", action: model.addPage)
        .accessibilityIdentifier("scratchpad.newPage")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
  }

  private var outputPane: some View {
    let data = outputData
    let source = format == .richText ? nil : data.map { String(decoding: $0, as: UTF8.self) }
    return VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("Live output").font(.headline)
          Spacer(minLength: 8)
          Picker("Output format", selection: $format) {
            ForEach(formats) { item in Text(item.title).tag(item) }
          }
          .labelsHidden()
          .fixedSize()
        }
        if !format.isDiagram || model.flowchart != nil {
          HStack {
            if !format.isDiagram {
              Toggle("Line breaks", isOn: $preservesLineBreaks)
                .toggleStyle(.checkbox)
                .help("Keep the handwritten rows in the preview, copied text, and exports")
            }
            Spacer()
            if model.flowchart != nil {
              Button("Review Flowchart…") { reviewingFlowchart = true }
                .disabled(model.isUpdating)
            }
          }
          .controlSize(.small)
        }
      }
      .padding(12)
      Divider()
      if format == .richText, data != nil {
        ScrollView {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(model.document.richTextBlocks(preservesLineBreaks: preservesLineBreaks).enumerated()), id: \.offset) { _, block in
              switch block {
              case .line(let line):
                Text(AttributedString(line.richText())).textSelection(.enabled)
              case .attachment(let attachment):
                if let image = NSImage(data: attachment.png) {
                  Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 140)
                    .accessibilityLabel("Handwriting image")
                }
              }
            }
          }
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
      if let target = model.needsReview, !model.isUpdating {
        Button("Review Unreadable Ink", systemImage: "viewfinder") { model.reviewInk(in: target) }
          .padding([.horizontal, .top], 12)
      }
      HStack {
        Button("Copy") {
          if format == .richText, let data {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            exportMessage = pasteboard.setData(data, forType: embedsInk ? .rtfd : .rtf) ? "Copied" : "Copy failed"
          } else if let source {
            exportMessage = SystemAccessibilityDeliveryOperations().copy(source) ? "Copied" : "Copy failed"
          }
        }
        .disabled(data == nil || model.isUpdating || usesImageFiles)
        .help(usesImageFiles ? "Export to include the referenced ink images." : "Copy the output")
        Button("Export…") {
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
    if tool == .review { return "Drag around the ink to review." }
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
      guard let diagram = model.flowchart else { return nil }
      return try? FlowchartDiagramExportCodec.encode(diagram, format: output, direction: preferences.flowchartDirection)
    case .uml(let output):
      guard let diagram = model.diagrams?.uml else { return nil }
      return try? UMLDiagramExportCodec.encode(diagram, format: output)
    case .richText:
      let text = model.document.richText(preservesLineBreaks: preservesLineBreaks)
      guard text.length > 0 else { return nil }
      return try? text.data(
        from: NSRange(location: 0, length: text.length),
        documentAttributes: [.documentType: embedsInk ? NSAttributedString.DocumentType.rtfd : .rtf])
    case .plainText, .markdownMath, .markdown, .org, .latex:
      guard model.document.hasContent, let textFormat = format.textFormat else { return nil }
      return Data(model.document.source(as: textFormat, preservesLineBreaks: preservesLineBreaks).utf8)
    }
  }

  private var embedsInk: Bool { format == .richText && !model.document.attachments.isEmpty }
  private var usesImageFiles: Bool { format.textFormat != nil && !model.document.attachments.isEmpty }

  private func save(_ data: Data, as format: ScratchpadOutputFormat) {
    let images = usesImageFiles ? model.document.attachments : []
    let rich = embedsInk ? model.document.richText(preservesLineBreaks: preservesLineBreaks) : nil
    let panel = NSSavePanel()
    panel.allowedContentTypes = [embedsInk ? .rtfd : format.contentType]
    panel.nameFieldStringValue = "WriteIt Scratchpad.\(embedsInk ? "rtfd" : format.fileExtension)"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      if let rich {
        let package = try rich.fileWrapper(
          from: NSRange(location: 0, length: rich.length),
          documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        try package.write(to: url, options: .atomic, originalContentsURL: nil)
      } else {
        try ScratchpadDocument.save(data, to: url, attachments: images)
      }
      exportMessage = "Saved \(url.lastPathComponent)"
    } catch {
      exportMessage = "Couldn’t save the output."
    }
  }
}

private enum ScratchpadTool {
  case pen, eraser, review
}

private struct ScratchpadCanvas: View {
  @ObservedObject var session: CaptureSession
  let model: ScratchpadModel
  let style: InkStyle
  let tool: ScratchpadTool
  @GestureState private var selection: CGRect?

  var body: some View {
    GeometryReader { viewport in
      ScrollView([.horizontal, .vertical]) {
        canvas
      }
      .task(id: viewport.size) { model.fitCanvas(to: viewport.size) }
    }
  }

  private var canvas: some View {
    let erase: (([CGPoint]) -> Void)? = tool == .eraser ? { model.erase($0) } : nil
    return InkCanvas(session: session, style: style, inkColor: .primary, resizesInk: false, erase: erase)
      .allowsHitTesting(tool != .review)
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
      .overlay {
        if tool == .review {
          Color.clear.contentShape(Rectangle())
            .overlay(alignment: .topLeading) {
              if let selection {
                Rectangle()
                  .strokeBorder(Color.accentColor, lineWidth: 1)
                  .background(Color.accentColor.opacity(0.10))
                  .frame(width: selection.width, height: selection.height)
                  .offset(x: selection.minX, y: selection.minY)
              }
            }
            .gesture(
              DragGesture(minimumDistance: 3)
                .updating($selection) { drag, bounds, _ in bounds = reviewRect(drag) }
                .onEnded { model.reviewInk(in: reviewRect($0)) }
            )
            .accessibilityLabel("Select ink to review")
        }
      }
      .background(Color(nsColor: .textBackgroundColor))
      .accessibilityIdentifier("scratchpad.canvas")
  }

  private func reviewRect(_ drag: DragGesture.Value) -> CGRect {
    CGRect(
      x: min(drag.startLocation.x, drag.location.x), y: min(drag.startLocation.y, drag.location.y),
      width: abs(drag.translation.width), height: abs(drag.translation.height))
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
