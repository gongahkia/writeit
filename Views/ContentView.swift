import SwiftUI

enum MainSection: String, CaseIterable, Identifiable {
  case capture
  case history
  case models
  case cleanup
  case privacy

  var id: String { rawValue }
  var title: String { rawValue.capitalized }
  var icon: String {
    switch self {
    case .capture: "pencil.and.scribble"
    case .history: "clock.arrow.circlepath"
    case .models: "cpu"
    case .cleanup: "sparkles"
    case .privacy: "lock.shield"
    }
  }
}

struct ContentView: View {
  @ObservedObject var capture: CaptureCoordinator
  @ObservedObject var preferences: Preferences
  @ObservedObject var onboarding: OnboardingStore
  @ObservedObject var history: HistoryStore
  @ObservedObject var models: ModelStore
  @ObservedObject var customModelSource: CustomHTTPSModelSourceStore
  @ObservedObject var dataDeletion: LocalDataDeletionController
  @ObservedObject var diagnostics: DiagnosticEventStore
  @ObservedObject var metrics: AnonymousMetricsQueue
  @ObservedObject var configurationImport: ConfigurationImportController
  @ObservedObject var cloudProviders: CloudOCRProviderStore
  @ObservedObject var profiles: AppProfileStore
  let profileCreator: CurrentAppProfileCreator
  let recognitionRegistry: RecognitionBackendRegistry
  @Binding var section: MainSection

  var body: some View {
    if onboarding.isActive {
      OnboardingView(
        onboarding: onboarding,
        capture: capture,
        preferences: preferences,
        models: models,
        customModelSource: customModelSource,
        recognitionRegistry: recognitionRegistry
      )
    } else {
      mainContent
    }
  }

  private var mainContent: some View {
    NavigationSplitView {
      List(selection: $section) {
        ForEach(MainSection.allCases) { item in
          Label(item.title, systemImage: item.icon).tag(item).accessibilityIdentifier("main.\(item.id)")
        }
      }
      .listStyle(.sidebar)
      .navigationTitle("WriteIt")
    } detail: {
      switch section {
      case .capture:
        CaptureDashboard(
          capture: capture,
          preferences: preferences,
          recognitionRegistry: recognitionRegistry,
          onOpenModels: { section = .models }
        )
      case .history:
        CaptureHistoryView(
          history: history, preferences: preferences, onCleanup: capture.cleanupHistory,
          onRetryCapture: capture.retryCapture)
      case .models:
        ModelCatalogView(
          preferences: preferences,
          models: models,
          customModelSource: customModelSource,
          cloudProviders: cloudProviders,
          profiles: profiles,
          profileCreator: profileCreator,
          registry: recognitionRegistry
        )
      case .cleanup:
        CleanupSettingsView(capture: capture, preferences: preferences)
      case .privacy:
        PrivacySettingsView(
          capture: capture,
          preferences: preferences,
          history: history,
          dataDeletion: dataDeletion,
          diagnostics: diagnostics,
          metrics: metrics,
          configurationImport: configurationImport,
          profiles: profiles,
          cloudProviders: cloudProviders
        )
      }
    }
  }
}

private struct CaptureDashboard: View {
  @Environment(\.openWindow) private var openWindow
  @ObservedObject var capture: CaptureCoordinator
  @ObservedObject var preferences: Preferences
  let recognitionRegistry: RecognitionBackendRegistry
  let onOpenModels: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      VStack(alignment: .leading, spacing: 6) {
        Text("Write anywhere").font(.system(size: 30, weight: .bold))
        Text("Handwrite a thought, then send it to the text field you were using.")
          .foregroundStyle(.secondary)
      }
      HStack(spacing: 16) {
        Button(action: capture.beginCapture) {
          Label("Start writing", systemImage: "pencil.tip")
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("capture.start")
        .disabled(readiness.canStartCapture == false)
        Text(preferences.shortcut.displayName).font(.title3.monospaced()).foregroundStyle(
          .secondary)
        Button("Open Scratchpad", systemImage: "note.text") {
          openWindow(id: ScratchpadView.windowID)
        }
        Button("Open PDF Review", systemImage: "doc.text") {
          openWindow(id: PDFReviewView.windowID)
        }
      }
      .controlSize(.large)
      if UITestConfiguration.isEnabled {
        Button("UI Test: Review capture", action: capture.presentUITestReview)
          .accessibilityIdentifier("capture.testReview")
        Button("UI Test: Open models", action: onOpenModels)
          .accessibilityIdentifier("capture.openModels")
      }

      GroupBox("Readiness") {
        VStack(alignment: .leading, spacing: 10) {
          if readiness.accessibilityGranted {
            Label("Accessibility enabled", systemImage: "checkmark.shield.fill")
              .foregroundStyle(.green)
          } else {
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Label("Accessibility needed for shortcuts and direct delivery", systemImage: "exclamationmark.shield.fill")
                  .foregroundStyle(.orange)
                Text("You can still start a clipboard-only capture from this window.")
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
              Spacer()
              Button("Enable Accessibility", action: capture.requestAccessibility)
            }
          }
          if let backend = readiness.selectedBackend {
            Label("Recognition ready: \(backend.displayName)", systemImage: "checkmark.circle.fill")
              .foregroundStyle(.green)
          } else {
            HStack {
              Label(
                "Selected recognizer is unavailable: \(preferences.recognitionBackendID)",
                systemImage: "exclamationmark.triangle.fill"
              )
              .foregroundStyle(.orange)
              Spacer()
              Button("Open Models", action: onOpenModels)
            }
          }
          if readiness.isFullyReady {
            Label("Ready to capture", systemImage: "checkmark.circle.fill")
              .foregroundStyle(.green)
          }
        }
        .padding(4)
      }

      GroupBox("Activity") {
        VStack(alignment: .leading, spacing: 10) {
          Text(capture.statusMessage)
          if let error = capture.error {
            CaptureErrorBanner(error: error, dismiss: capture.clearError)
          }
          if let error = preferences.error {
            CaptureErrorBanner(error: error, dismiss: preferences.clearError)
          }
        }
        .padding(4)
      }

      GroupBox("How it works") {
        VStack(alignment: .leading, spacing: 10) {
          Label("Press your shortcut to open the writing surface.", systemImage: "1.circle")
          Label("Write with a mouse or tablet stylus.", systemImage: "2.circle")
          Label("Press the shortcut again to recognize and insert.", systemImage: "3.circle")
        }
        .foregroundStyle(.secondary)
        .padding(4)
      }
      Spacer()
    }
    .padding(32)
    .navigationTitle("Capture")
  }

  private var readiness: CaptureReadiness {
    CaptureReadiness(
      accessibilityGranted: capture.accessibilityGranted,
      selectedBackendID: preferences.recognitionBackendID,
      availableBackends: recognitionRegistry.availableBackends
    )
  }
}

struct MenuBarContent: View {
  @ObservedObject var capture: CaptureCoordinator
  @ObservedObject var session: CaptureSession
  @ObservedObject var preferences: Preferences
  @ObservedObject var history: HistoryStore
  @ObservedObject var cloudProviders: CloudOCRProviderStore
  let recognitionRegistry: RecognitionBackendRegistry
  @Binding var section: MainSection
  @Environment(\.openWindow) private var openWindow
  @Environment(\.openSettings) private var openSettings

  private static let releasePage = URL(string: "https://github.com/gongahkia/writeit/releases")!

  var body: some View {
    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
      Text("WriteIt \(version)")
      Divider()
    }

    captureActions
    Button("Open Scratchpad") {
      NSApp.activate(ignoringOtherApps: true)
      openWindow(id: ScratchpadView.windowID)
    }
    Button("Copy Last Transcript") {
      if let transcript { _ = SystemAccessibilityDeliveryOperations().copy(transcript) }
    }
    .disabled(transcript == nil)
    Button("Open PDF Review") {
      NSApp.activate(ignoringOtherApps: true)
      openWindow(id: PDFReviewView.windowID)
    }
    Divider()

    Menu("Recognition (\(selectedBackend?.displayName ?? "Unavailable"))") {
      RecognitionBackendSelectionPicker(title: "Default recognizer", selection: $preferences.recognitionBackendID,
                                        backends: recognitionRegistry.availableBackends)
        .pickerStyle(.inline)
        .disabled(!canChangeCaptureDefaults)
      Divider()
      Button("Manage Models…") { openMain(.models) }
    }
    Menu("Language (\(preferences.recognitionLanguage.displayName))") {
      RecognitionLanguagePicker(
        title: "Primary language", selection: $preferences.recognitionLanguage, languages: availableLanguages)
        .pickerStyle(.inline)
      Divider()
      SecondaryRecognitionLanguagePicker(
        selection: $preferences.secondaryRecognitionLanguage,
        primary: preferences.recognitionLanguage, onDeviceLanguages: onDeviceLanguages)
    }
    .disabled(!canChangeCaptureDefaults || availableLanguages.isEmpty)
    Divider()

    Button("Open WriteIt") { showMain() }
    Button("Open History") { openMain(.history) }
    Button("Settings…") {
      NSApp.activate(ignoringOtherApps: true)
      openSettings()
    }
    .keyboardShortcut(",", modifiers: .command)
    Button("Check for Updates…") { NSWorkspace.shared.open(Self.releasePage) }
    Divider()
    Button("Quit WriteIt") { NSApp.terminate(nil) }.keyboardShortcut("q", modifiers: .command)
  }

  @ViewBuilder private var captureActions: some View {
    switch session.phase {
    case .idle, .delivered:
      Button("Start Writing", action: capture.beginCapture)
    case .drawing:
      Button("Recognize Writing", action: capture.submitCapture)
      Button("Cancel Capture", action: capture.cancelCapture)
    case .failed:
      Button("Retry Recognition", action: capture.retryRecognition)
      Button("Cancel Capture", action: capture.cancelCapture)
    case .opening, .recognizing, .reviewing, .delivering:
      Text(capture.statusMessage).lineLimit(1)
      Button("Cancel Capture", action: capture.cancelCapture)
    case .dismissing:
      Text(capture.statusMessage).lineLimit(1)
    }
  }

  private var canChangeCaptureDefaults: Bool {
    switch session.phase {
    case .idle, .delivered: true
    default: false
    }
  }

  private var transcript: String? {
    guard session.phase != .delivering else { return nil }
    return history.latestTranscript(mode: preferences.historyMode)
  }

  private var selectedBackend: RecognitionBackendCapabilities? {
    recognitionRegistry.availableBackends.first { $0.identifier == preferences.recognitionBackendID }
  }

  private var availableLanguages: [RecognitionLanguage] {
    guard let selectedBackend else { return [] }
    return RecognitionLanguage.allCases.filter(selectedBackend.supports)
  }

  private var onDeviceLanguages: [RecognitionLanguage] {
    guard let backend = recognitionRegistry.availableBackends.first(where: \.isLocal) else { return [] }
    return RecognitionLanguage.allCases.filter(backend.supports)
  }

  private func openMain(_ page: MainSection) {
    section = page
    showMain()
  }

  private func showMain() {
    NSApp.activate(ignoringOtherApps: true)
    openWindow(id: "main")
  }
}
