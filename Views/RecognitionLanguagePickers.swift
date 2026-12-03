import SwiftUI

struct RecognitionLanguagePicker: View {
  let title: String
  @Binding var selection: RecognitionLanguage
  let languages: [RecognitionLanguage]

  var body: some View {
    Picker(title, selection: $selection) {
      if !languages.contains(selection) {
        Text("\(selection.displayName) (unavailable)").tag(selection).disabled(true)
      }
      ForEach(languages) { Text($0.displayName).tag($0) }
    }
  }
}

struct SecondaryRecognitionLanguagePicker: View {
  @Binding var selection: RecognitionLanguage?
  let primary: RecognitionLanguage
  let onDeviceLanguages: [RecognitionLanguage]

  var body: some View {
    let choices = onDeviceLanguages.filter { primary.canPairInVision(with: $0) }
    Picker("Second language (on-device)", selection: $selection) {
      Text("None").tag(RecognitionLanguage?.none)
      if let selection, !choices.contains(selection) {
        Text("\(selection.displayName) (unavailable for this pair)").tag(Optional(selection)).disabled(true)
      }
      ForEach(choices) { Text($0.displayName).tag(Optional($0)) }
    }
  }
}
