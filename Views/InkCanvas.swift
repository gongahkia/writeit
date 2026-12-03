import AppKit
import SwiftUI

struct InkCanvas: View {
  @ObservedObject var session: CaptureSession
  var style: InkStyle
  var inkColor: Color = .white
  var resizesInk = true
  var erase: (([CGPoint]) -> Void)?

  var body: some View {
    GeometryReader { proxy in
      ZStack {
        Canvas { context, _ in
          for stroke in session.strokes {
            if let dot = stroke.dot {
              let diameter = style.lineWidth(for: dot.pressure)
              let circle = CGRect(
                x: dot.x - diameter / 2, y: dot.y - diameter / 2, width: diameter, height: diameter)
              context.fill(Path(ellipseIn: circle), with: .color(inkColor))
              continue
            }
            for (previous, point) in zip(stroke.points, stroke.points.dropFirst()) {
              var path = Path()
              path.move(to: CGPoint(x: previous.x, y: previous.y))
              path.addLine(to: CGPoint(x: point.x, y: point.y))
              context.stroke(
                path,
                with: .color(inkColor),
                style: StrokeStyle(
                  lineWidth: style.lineWidth(for: (previous.pressure + point.pressure) / 2),
                  lineCap: .round,
                  lineJoin: .round
                )
              )
            }
          }
        }
        InkInputView(session: session, style: style, erase: erase)
      }
      .task(id: proxy.size) {
        if resizesInk { session.resizeCanvas(to: proxy.size) }
      }
    }
  }
}

private struct InkInputView: NSViewRepresentable {
  @ObservedObject var session: CaptureSession
  var style: InkStyle
  var erase: (([CGPoint]) -> Void)?

  func makeNSView(context: Context) -> InkInputNSView {
    InkInputNSView(session: session, style: style, erase: erase)
  }

  func updateNSView(_ nsView: InkInputNSView, context: Context) {
    nsView.session = session
    nsView.style = style
    nsView.erase = erase
  }
}

private final class InkInputNSView: NSView {
  weak var session: CaptureSession?
  var style: InkStyle
  var erase: (([CGPoint]) -> Void)?
  private var activeEraser: (([CGPoint]) -> Void)?
  private var eraserPoints: [CGPoint] = []
  private var isTrackingStroke = false
  private var activeInputSource: InkInputSource = .mouse
  override var isFlipped: Bool { true }

  init(session: CaptureSession, style: InkStyle, erase: (([CGPoint]) -> Void)?) {
    self.session = session
    self.style = style
    self.erase = erase
    super.init(frame: .zero)
  }

  required init?(coder: NSCoder) { nil }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    isTrackingStroke = true
    activeEraser = erase
    activeInputSource = InkInputNormalizer.source(for: event.pointingDeviceType)
    if activeEraser != nil {
      eraserPoints = [convert(event.locationInWindow, from: nil)]
    } else {
      session?.beginStroke(at: point(from: event, source: activeInputSource))
    }
  }

  override func mouseDragged(with event: NSEvent) {
    track(event)
  }

  override func mouseUp(with event: NSEvent) {
    guard isTrackingStroke else { return }
    track(event)
    isTrackingStroke = false
    if let activeEraser {
      activeEraser(eraserPoints)
      self.activeEraser = nil
      eraserPoints = []
    } else {
      session?.finishStroke()
    }
  }

  override func tabletPoint(with event: NSEvent) {
    guard event.type == .tabletPoint else { return }
    activeInputSource = .stylus
    track(event)
  }

  private func track(_ event: NSEvent) {
    guard isTrackingStroke else { return }
    if activeEraser != nil {
      let location = convert(event.locationInWindow, from: nil)
      if eraserPoints.last != location { eraserPoints.append(location) }
    } else {
      session?.append(point: point(from: event, source: activeInputSource), style: style)
    }
  }

  private func point(from event: NSEvent, source: InkInputSource) -> InkPoint {
    let location = convert(event.locationInWindow, from: nil)
    return InkPoint(
      x: location.x,
      y: location.y,
      pressure: InkInputNormalizer.pressure(CGFloat(event.pressure)),
      timestamp: event.timestamp,
      inputSource: source
    )
  }
}
