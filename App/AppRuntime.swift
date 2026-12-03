import Foundation

@MainActor
final class AppRuntime {
  let preferences: Preferences
  let history: HistoryStore
  let models: ModelStore
  let customModelSource: CustomHTTPSModelSourceStore
  let dataDeletion: LocalDataDeletionController
  let onboarding: OnboardingStore
  let diagnostics: DiagnosticEventStore
  let metrics: AnonymousMetricsQueue
  let configurationImport: ConfigurationImportController
  let cloudProviders: CloudOCRProviderStore
  let recognitionRegistry: RecognitionBackendRegistry
  let profiles: AppProfileStore
  let profileCreator: CurrentAppProfileCreator
  let session: CaptureSession
  let recognition: RecognitionService
  let pdfReview: PDFReviewModel
  let capture: CaptureCoordinator
  let scratchpad: ScratchpadModel

  init(defaults: UserDefaults = .standard) {
    let runtimeDefaults = UITestConfiguration.defaults(fallback: defaults)
    preferences = Preferences(defaults: runtimeDefaults)
    onboarding = OnboardingStore(defaults: runtimeDefaults)
    let historyStore = HistoryStore()
    let modelStore = ModelStore()
    let customModelSourceStore = CustomHTTPSModelSourceStore(defaults: runtimeDefaults)
    let diagnosticStore = DiagnosticEventStore(retainsLocalLogs: preferences.retainsLocalLogs)
    let metricsQueue = AnonymousMetricsQueue(hasConsent: preferences.allowsAnonymousMetrics)
    let recognitionService = RecognitionService()
    let review = PDFReviewModel(recognition: recognitionService,
                                store: UITestConfiguration.isEnabled ? nil : PDFReviewStore())
    history = historyStore
    models = modelStore
    customModelSource = customModelSourceStore
    diagnostics = diagnosticStore
    metrics = metricsQueue
    let cloudProviderStore = CloudOCRProviderStore(defaults: defaults)
    let backendRegistry = RecognitionBackendRegistry(
      localRecognizer: UITestConfiguration.isEnabled ? UITestRecognitionBackend() : recognitionService,
      cloudProviders: cloudProviderStore
    )
    let profileStore = AppProfileStore(defaults: runtimeDefaults)
    let foregroundApplicationResolver = ForegroundApplicationBundleIdentifierResolver()
    let profileOverrideResolver = AppProfileOverrideResolver(profiles: profileStore)
    profiles = profileStore
    configurationImport = ConfigurationImportController(
      state: ConfigurationStateStore(
        preferences: preferences,
        profiles: profileStore,
        cloudProviders: cloudProviderStore
      ))
    profileCreator = CurrentAppProfileCreator(
      profiles: profileStore,
      foregroundApplicationResolver: foregroundApplicationResolver
    )
    session = CaptureSession()
    cloudProviders = cloudProviderStore
    recognitionRegistry = backendRegistry
    recognition = recognitionService
    pdfReview = review
    capture = CaptureCoordinator(
      preferences: preferences,
      history: history,
      session: session,
      shortcutMonitor: UITestConfiguration.isEnabled ? UITestShortcutMonitor() : GlobalShortcutMonitor(),
      delivery: UITestConfiguration.isEnabled ? UITestAccessibilityDelivery() : AccessibilityTextDelivery(),
      recognitionRegistry: backendRegistry,
      regexReplacer: RegexReplacementService(),
      enhancer: AIEnhancer(),
      diagramTranslator: AIDiagramTranslator(),
      overlay: CaptureOverlayController.shared,
      loginItem: LoginItemService(),
      historyRetentionScheduler: HistoryRetentionScheduler(),
      foregroundApplicationResolver: foregroundApplicationResolver,
      profileOverrideResolver: profileOverrideResolver
    )
    let scratchpadModel = ScratchpadModel(
      recognition: capture.recognitionPipeline,
      store: UITestConfiguration.isEnabled ? nil : ScratchpadStore())
    scratchpad = scratchpadModel
    dataDeletion = LocalDataDeletionController(
      eraser: LocalDataEraser(
        history: historyStore,
        models: modelStore,
        diagnostics: diagnosticStore,
        metrics: metricsQueue,
        erasePDFReviews: review.eraseLocalReviews,
        eraseScratchpad: scratchpadModel.eraseNotebook
      ))
  }

  func start() {
    diagnostics.record(.runtimeStarted)
    metrics.enqueue(.runtimeStarted)
    AppLog.app.info("runtime_started")
    capture.start()
  }

  func stop() {
    scratchpad.flush()
    diagnostics.record(.runtimeStopped)
    metrics.enqueue(.runtimeStopped)
    AppLog.app.info("runtime_stopped")
    capture.stop()
  }
}
