import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  let runtime = AppRuntime()

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    runtime.start()
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    runtime.capture.refreshAccessibility()
  }

  func applicationWillTerminate(_ notification: Notification) {
    runtime.stop()
  }
}

struct WriteItApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @State private var section: MainSection = .capture

  var body: some Scene {
    WindowGroup("WriteIt", id: "main") {
      ContentView(
        capture: appDelegate.runtime.capture,
        preferences: appDelegate.runtime.preferences,
        onboarding: appDelegate.runtime.onboarding,
        history: appDelegate.runtime.history,
        models: appDelegate.runtime.models,
        customModelSource: appDelegate.runtime.customModelSource,
        dataDeletion: appDelegate.runtime.dataDeletion,
        diagnostics: appDelegate.runtime.diagnostics,
        metrics: appDelegate.runtime.metrics,
        configurationImport: appDelegate.runtime.configurationImport,
        cloudProviders: appDelegate.runtime.cloudProviders,
        profiles: appDelegate.runtime.profiles,
        profileCreator: appDelegate.runtime.profileCreator,
        recognitionRegistry: appDelegate.runtime.recognitionRegistry,
        section: $section
      )
      .frame(minWidth: 820, minHeight: 560)
    }
    .defaultSize(width: 1000, height: 680)

    Window("Scratchpad", id: ScratchpadView.windowID) {
      ScratchpadView(model: appDelegate.runtime.scratchpad, preferences: appDelegate.runtime.preferences)
        .frame(minWidth: 620, minHeight: 360)
    }
    .defaultSize(width: 960, height: 600)

    Window("PDF Review", id: PDFReviewView.windowID) {
      PDFReviewView(review: appDelegate.runtime.pdfReview, preferences: appDelegate.runtime.preferences)
        .frame(minWidth: 720, minHeight: 500)
    }
    .defaultSize(width: 1080, height: 760)

    Settings {
      TabView {
        Tab("Capture", systemImage: "pencil.and.scribble") {
          CaptureSettingsView(capture: appDelegate.runtime.capture, preferences: appDelegate.runtime.preferences)
        }
        Tab("AI & PDF Skills", systemImage: "sparkles") {
          CleanupSettingsView(capture: appDelegate.runtime.capture, preferences: appDelegate.runtime.preferences)
        }
      }
      .frame(width: 650, height: 570)
    }

    MenuBarExtra("WriteIt", systemImage: "pencil.and.scribble") {
      MenuBarContent(
        capture: appDelegate.runtime.capture,
        session: appDelegate.runtime.session,
        preferences: appDelegate.runtime.preferences,
        history: appDelegate.runtime.history,
        cloudProviders: appDelegate.runtime.cloudProviders,
        recognitionRegistry: appDelegate.runtime.recognitionRegistry,
        section: $section
      )
    }
    .menuBarExtraStyle(.menu)
  }
}

@main
enum WriteItMain {
  static func main() {
    if CommandLine.arguments.contains(RegexReplacementWorker.argument) {
      RegexReplacementWorker.run()
      return
    }
    WriteItApp.main()
  }
}
