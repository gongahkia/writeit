import SwiftUI

struct ScratchpadSettingsView: View {
  @ObservedObject var model: ScratchpadModel
  @ObservedObject var preferences: Preferences
  let languages: [RecognitionLanguage]
  @State private var confirmsDeletion = false
  @State private var deletionError: String?

  var body: some View {
    Form {
      Section("Handwriting") {
        RecognitionLanguagePicker(
          title: "Primary language", selection: $preferences.recognitionLanguage, languages: languages)
        SecondaryRecognitionLanguagePicker(
          selection: $preferences.secondaryRecognitionLanguage,
          primary: preferences.recognitionLanguage, onDeviceLanguages: languages)
      }
      Section("Scratchpad") {
        Button("Delete All Pages…") { confirmsDeletion = true }
        if let deletionError {
          Text(deletionError).foregroundStyle(.secondary)
        }
      }
    }
    .formStyle(.grouped)
    .padding(.vertical, 8)
    .frame(width: 440)
    .alert("Delete all Scratchpad pages?", isPresented: $confirmsDeletion) {
      Button("Cancel", role: .cancel) {}
      Button("Delete All Pages", role: .destructive) {
        do {
          try model.eraseNotebook()
          deletionError = nil
        } catch {
          deletionError = error.localizedDescription
        }
      }
    } message: {
      Text("This permanently deletes your saved ink and transcription corrections.")
    }
  }
}
