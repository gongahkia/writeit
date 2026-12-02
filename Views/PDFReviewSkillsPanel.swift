import SwiftUI

extension Preferences {
  var pdfAssistantConnection: PDFReviewAssistantConnection {
    PDFReviewAssistantConnection(endpoint: aiBaseURL, model: aiModel)
  }
}

struct PDFReviewSkillsPanel: View {
  @ObservedObject var review: PDFReviewModel
  @ObservedObject var preferences: Preferences
  @State private var showsAudience = false
  @State private var audience = ""
  @State private var confirmsDiscard = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if preferences.pdfSocraticTutorEnabled, review.isTutorOpen, let session = review.tutorSession {
        tutor(session)
      } else if !review.isRunningAssistant && review.reanchor == nil {
        actions
      }
      if review.isRunningAssistant {
        HStack {
          ProgressView().controlSize(.small)
          Text("Waiting for the model…").font(.callout)
          Spacer()
          Button("Cancel Request", action: review.cancelAssistant).controlSize(.small)
        }
      }
      if let message = review.assistantMessage {
        Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
      }
    }
    .alert("Who will read this?", isPresented: $showsAudience) {
      TextField("Audience", text: $audience)
      Button("Run Reader Check") { run(.readerTesting) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Leave blank for a first-time reader.")
    }
    .confirmationDialog("Discard the saved tutoring session?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
      Button("Discard Session", role: .destructive, action: review.discardTutor)
    }
  }

  @ViewBuilder private var actions: some View {
    if review.hasSkillPassage || (preferences.pdfSocraticTutorEnabled && review.tutorSession != nil) {
      Menu {
        if preferences.pdfSocraticTutorEnabled {
          if review.tutorSession != nil {
            Button("Resume Socratic Tutor", action: review.resumeTutor).disabled(review.draft != nil)
            Button("Discard Tutor Session…", role: .destructive) { confirmsDiscard = true }
          } else {
            Button("Learn this") { Task { await review.startTutor(connection: preferences.pdfAssistantConnection) } }
              .disabled(!review.canStartTutor)
          }
        }
        if preferences.pdfReaderToolsEnabled {
          Button("Discernment Nudge") { run(.discernmentNudge) }.disabled(!review.hasSkillPassage)
          Button("Reader Check…") {
            audience = ""
            showsAudience = true
          }
          .disabled(!review.hasSkillPassage)
        }
      } label: {
        Label("Skills", systemImage: "sparkles")
      }
      .menuStyle(.borderlessButton)
      .fixedSize()
      .disabled(review.isTranscribing)
      .help("Send the selected passage and confirmed text to your configured chat endpoint")
    }
  }

  private func run(_ action: PDFReaderAction) {
    guard preferences.pdfReaderToolsEnabled else { return }
    let audience = action == .readerTesting ? audience : ""
    Task { await review.runReaderAction(action, audience: audience, connection: preferences.pdfAssistantConnection) }
  }

  private func tutor(_ session: PDFTutorSession) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label("Socratic Tutor", systemImage: "lightbulb").font(.headline)
        Spacer()
        if session.current.phase == .complete {
          Button("Close", action: review.pauseTutor).controlSize(.small)
        }
      }
      Text(phaseTitle(session.current.phase)).font(.caption).foregroundStyle(.secondary)
      if let feedback = session.current.feedback, !feedback.isEmpty { Text(feedback).font(.callout).textSelection(.enabled) }
      if let question = session.current.question { Text(question).font(.body.weight(.medium)).textSelection(.enabled) }
      if !session.current.skills.isEmpty {
        DisclosureGroup("Skills progress") {
          ForEach(session.current.skills) { skill in
            LabeledContent(skill.name, value: "\(skill.level)/5").monospacedDigit()
          }
          .font(.caption)
        }
      }
      if !session.answered.isEmpty {
        DisclosureGroup("Previous answers") {
          ForEach(session.answered.indices, id: \.self) { index in
            let turn = session.answered[index]
            VStack(alignment: .leading, spacing: 4) {
              Text(turn.reply.question ?? "").fontWeight(.medium)
              Text(turn.answer).foregroundStyle(.secondary)
            }
            .font(.callout).textSelection(.enabled)
            .padding(.vertical, 3)
          }
        }
      }
    }
  }

  private func phaseTitle(_ phase: PDFTutorReply.Phase) -> String {
    switch phase {
    case .diagnostic: "Diagnostic"
    case .practice: "Practice"
    case .assessment: "Final check"
    case .complete: "Session complete"
    }
  }
}
