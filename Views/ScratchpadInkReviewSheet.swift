import AppKit
import SwiftUI

struct ScratchpadInkReviewSheet: View {
  @ObservedObject var model: ScratchpadModel
  let reviewID: UUID
  let keepImage: () -> Void
  @State private var cloudProvider: RecognitionBackendCapabilities?
  @State private var transcript = ""

  var body: some View {
    if let review = model.inkReview, review.id == reviewID {
      VStack(alignment: .leading, spacing: 14) {
        Text("Review Ink").font(.title2.weight(.semibold))
        if let image = NSImage(data: review.png) {
          Image(nsImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: 160)
            .background(.background)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel("Selected handwriting")
        }
        HStack(spacing: 8) {
          if review.isChecking { ProgressView().controlSize(.small) }
          Text(review.status).font(.callout).foregroundStyle(.secondary)
        }
        TextEditor(text: $transcript)
          .font(.body)
          .frame(height: 94)
          .accessibilityLabel("Transcription")
          .disabled(review.isChecking)
        HStack {
          Button("Try Local Model") { model.retryInkReview(.localModel, reviewID: reviewID) }
          if !model.cloudBackends.isEmpty {
            Menu("Try Cloud OCR") {
              ForEach(model.cloudBackends, id: \.identifier) { provider in
                Button(provider.displayName) { cloudProvider = provider }
              }
            }
            .fixedSize()
          }
          Spacer()
          Button("Keep as Image", action: keepImage)
        }
        .disabled(review.isChecking)
        Divider()
        HStack {
          Button("Cancel", action: model.dismissInkReview).keyboardShortcut(.cancelAction)
          Spacer()
          Button("Use Text") { model.resolveInkReview(asImage: false, text: transcript) }
            .buttonStyle(.borderedProminent)
            .disabled(review.isChecking || transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
      .padding(20)
      .frame(width: 490)
      .onChange(of: review.suggestion, initial: true) { _, suggestion in
        if let suggestion { transcript = suggestion }
      }
      .alert(
        "Send this crop to cloud OCR?",
        isPresented: Binding(get: { cloudProvider != nil }, set: { if !$0 { cloudProvider = nil } }),
        presenting: cloudProvider
      ) { provider in
        Button("Send Crop") { model.retryInkReview(.cloud(provider.identifier), reviewID: reviewID) }
        Button("Cancel", role: .cancel) {}
      } message: { provider in
        Text("\(provider.displayName) will receive the cropped image shown here.")
      }
    }
  }
}
