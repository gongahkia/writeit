import AppKit
import SwiftUI

@MainActor
final class ScratchpadAppDelegate: NSObject, NSApplicationDelegate {
  let preferences: Preferences
  let languages: [RecognitionLanguage]
  let scratchpad: ScratchpadModel

  override init() {
    let defaults = UITestConfiguration.defaults(fallback: .standard)
    let preferences = Preferences(defaults: defaults)
    let localRecognizer: any TextRecognizing = UITestConfiguration.isEnabled
      ? UITestRecognitionBackend() : RecognitionService()
    self.preferences = preferences
    languages = RecognitionLanguage.allCases.filter(localRecognizer.capabilities.supports)
    scratchpad = ScratchpadModel(
      recognition: CaptureRecognitionPipeline(
        preferences: preferences,
        recognitionRegistry: RecognitionBackendRegistry(localRecognizer: localRecognizer),
        regexReplacer: RegexReplacementService(),
        enhancer: AIEnhancer(),
        diagramTranslator: AIDiagramTranslator(),
        profileOverrideResolver: AppProfileOverrideResolver(profiles: AppProfileStore(defaults: defaults))),
      store: UITestConfiguration.isEnabled ? nil : ScratchpadStore(),
      recognizesDiagrams: false)
    super.init()
  }

  func applicationWillTerminate(_ notification: Notification) {
    scratchpad.flush()
  }
}

struct WriteItApp: App {
  @NSApplicationDelegateAdaptor(ScratchpadAppDelegate.self) private var appDelegate

  var body: some Scene {
    Window("Scratchpad", id: ScratchpadView.windowID) {
      ScratchpadView(model: appDelegate.scratchpad, preferences: appDelegate.preferences)
        .frame(minWidth: 620, minHeight: 360)
    }
    .defaultSize(width: 960, height: 600)
    .defaultLaunchBehavior(.presented)
    .restorationBehavior(.disabled)
    .commands {
      CommandGroup(replacing: .newItem) {
        OpenScratchpadButton()
      }
    }

    Settings {
      ScratchpadSettingsView(
        model: appDelegate.scratchpad, preferences: appDelegate.preferences, languages: appDelegate.languages)
    }
  }
}

private struct OpenScratchpadButton: View {
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Button("Open Scratchpad") { openWindow(id: ScratchpadView.windowID) }
      .keyboardShortcut("n", modifiers: .command)
  }
}

@main
enum WriteItMain {
  static func main() {
    if CommandLine.arguments.contains(RegexReplacementWorker.argument) {
      RegexReplacementWorker.run()
    } else if UITestConfiguration.usesCaptureWorkspace {
      CaptureWorkspaceApp.main()
    } else {
      WriteItApp.main()
    }
  }
}
