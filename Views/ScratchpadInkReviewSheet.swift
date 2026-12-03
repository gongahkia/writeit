import AppKit
import SwiftUI

struct ScratchpadInkReviewSheet: View {
  @ObservedObject var model: ScratchpadModel
  let reviewID: UUID
  let keepImage: () -> Void
  @State private var cloudProvider: RecognitionBackendCapabilities?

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
        if let suggestion = review.suggestion {
          ScrollView {
            Text(suggestion)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(8)
          }
          .frame(maxHeight: 90)
        }
        HStack {
          Button("Try Local Model") { model.retryInkReview(.localModel, reviewID: reviewID) }
          Menu("Try Cloud OCR") {
            ForEach(model.cloudBackends, id: \.identifier) { provider in
              Button(provider.displayName) { cloudProvider = provider }
            }
          }
          .fixedSize()
          .disabled(model.cloudBackends.isEmpty)
          .help(model.cloudBackends.isEmpty ? "Configure and validate a provider in Models." : "Choose a cloud OCR provider")
          Spacer()
          Button("Keep as Image", action: keepImage)
        }
        .disabled(review.isChecking)
        Divider()
        HStack {
          Button("Cancel", action: model.dismissInkReview).keyboardShortcut(.cancelAction)
          Spacer()
          Button("Use Text") { model.resolveInkReview(asImage: false) }
            .buttonStyle(.borderedProminent)
            .disabled(review.isChecking || review.suggestion == nil)
        }
      }
      .padding(20)
      .frame(width: 490)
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
