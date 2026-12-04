import SwiftUI

struct ScratchpadFlowchartReview: View {
  @ObservedObject var model: ScratchpadModel
  @Environment(\.dismiss) private var dismiss
  @State private var selectedID: String?
  @State private var shape: FlowchartNodeShape = .rectangle
  @State private var label = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Review Flowchart").font(.headline)
      if let diagram = model.flowchart {
        DiagramPreview(diagram: diagram, selectedID: selectedID, select: select)
          .frame(minHeight: 270)
          .background(.background, in: .rect(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
        if selectedID != nil {
          HStack {
            TextField("Node label", text: $label)
              .onSubmit(apply)
            Picker("Shape", selection: $shape) {
              ForEach(FlowchartNodeShape.allCases) { shape in
                Text(shape.title).tag(shape)
              }
            }
            .fixedSize()
            Button("Use Detected") { reset() }
            Button("Apply", action: apply)
          }
          .disabled(model.isUpdating)
        }
      }
      HStack {
        Spacer()
        Button("Done") {
          apply()
          dismiss()
        }
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(16)
    .frame(minWidth: 590, idealWidth: 680, minHeight: 380)
    .onAppear {
      if let node = model.flowchart?.nodes.first { load(node) }
    }
  }

  private func select(_ node: FlowchartNode) {
    guard node.id != selectedID else { return }
    apply()
    load(node)
  }

  private func load(_ node: FlowchartNode) {
    selectedID = node.id
    shape = node.shape
    label = node.label
  }

  private func apply() {
    guard let selectedID else { return }
    model.correctFlowchartNode(selectedID, shape: shape, label: label)
    if let node = model.flowchart?.nodes.first(where: { $0.id == selectedID }) { load(node) }
  }

  private func reset() {
    guard let selectedID else { return }
    model.correctFlowchartNode(selectedID, shape: nil, label: nil)
    if let node = model.flowchart?.nodes.first(where: { $0.id == selectedID }) { load(node) }
  }
}

private struct DiagramPreview: View {
  let diagram: FlowchartDiagram
  let selectedID: String?
  let select: (FlowchartNode) -> Void

  var body: some View {
    GeometryReader { proxy in
      let bounds = diagram.nodes.reduce(CGRect.null) { $0.union($1.bounds) }
      let scale = min(max(1, proxy.size.width - 32) / bounds.width, max(1, proxy.size.height - 32) / bounds.height)
      let boxes = Dictionary(uniqueKeysWithValues: diagram.nodes.map { node in
        let box = node.bounds
        return (node.id, CGRect(
          x: (proxy.size.width - bounds.width * scale) / 2 + (box.minX - bounds.minX) * scale,
          y: (proxy.size.height - bounds.height * scale) / 2 + (box.minY - bounds.minY) * scale,
          width: box.width * scale, height: box.height * scale))
      })
      ZStack {
        Canvas { context, _ in
          let outlines = Dictionary(uniqueKeysWithValues: diagram.nodes.compactMap { node in
            boxes[node.id].map { (node.id, node.shape.path(in: $0)) }
          })
          for edge in diagram.edges {
            guard let a = boxes[edge.sourceID], let b = boxes[edge.destinationID],
              let source = outlines[edge.sourceID], let destination = outlines[edge.destinationID]
            else { continue }
            let start = CGPoint(x: a.midX, y: a.midY)
            let end = CGPoint(x: b.midX, y: b.midY)
            let tail = boundary(of: source, from: start, toward: end)
            let tip = boundary(of: destination, from: end, toward: start)
            let length = hypot(tip.x - tail.x, tip.y - tail.y)
            guard length > 3 else { continue }
            let dx = (tip.x - tail.x) / length * 7
            let dy = (tip.y - tail.y) / length * 7
            var arrow = Path()
            arrow.move(to: tail)
            arrow.addLine(to: tip)
            arrow.move(to: CGPoint(x: tip.x - dx - dy * 0.5, y: tip.y - dy + dx * 0.5))
            arrow.addLine(to: tip)
            arrow.addLine(to: CGPoint(x: tip.x - dx + dy * 0.5, y: tip.y - dy - dx * 0.5))
            context.stroke(arrow, with: .color(.secondary), lineWidth: 1.25)
            if let label = edge.label {
              let center = CGPoint(x: (tail.x + tip.x) / 2, y: (tail.y + tip.y) / 2)
              let point = abs(dx) >= abs(dy) ? CGPoint(x: center.x, y: center.y - 10)
                : CGPoint(x: center.x + 10, y: center.y)
              context.draw(Text(label).font(.caption), at: point, anchor: abs(dx) >= abs(dy) ? .center : .leading)
            }
          }
          for node in diagram.nodes {
            guard let outline = outlines[node.id] else { continue }
            let path = Path(outline)
            let selected = node.id == selectedID
            context.fill(path, with: .color(selected ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor)))
            context.stroke(path, with: .color(selected ? .accentColor : .secondary), lineWidth: selected ? 2 : 1)
          }
        }
        .accessibilityHidden(true)
        ForEach(diagram.nodes) { node in
          if let box = boxes[node.id] {
            Button {
              select(node)
            } label: {
              Text(node.label).font(.caption)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(width: box.width, height: max(22, box.height))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(node.label), \(node.shape.title)")
            .accessibilityAddTraits(node.id == selectedID ? .isSelected : [])
            .position(x: box.midX, y: box.midY)
          }
        }
      }
    }
  }

  private func boundary(of shape: CGPath, from center: CGPoint, toward end: CGPoint) -> CGPoint {
    var inside = center
    var outside = end
    for _ in 0..<12 {
      let mid = CGPoint(x: (inside.x + outside.x) / 2, y: (inside.y + outside.y) / 2)
      if shape.contains(mid) { inside = mid }
      else { outside = mid }
    }
    return inside
  }
}
