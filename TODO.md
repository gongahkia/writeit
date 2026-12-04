# WriteIt backlog

## Current priority — Scratchpad transcription

Open directly to one Scratchpad. Write with a mouse or tablet, see the live transcript beside the ink, and copy or export it. Keep transcription on the Mac. Use the saved pages to compare what was written, what WriteIt read, and what the text should have been.

- [ ] Build a small set of real handwriting samples with the original ink, the observed transcript, and the expected text. Keep examples of what works alongside misses, including crowded lines, edits, bilingual writing, and handwritten math.
- [ ] Fix the recurring failures in those samples. Check that rapid pen edits, erase and undo, resizing, switching pages, and quitting while recognition is running keep both ink and accepted edits recoverable.
- [ ] Make it easy to share a selected example with permission so the reported result can be reproduced without sharing a whole notebook.

## Parked workflows

PDF editing and review, the Socratic Tutor and other PDF skills, Quick Record and insertion into other apps, and diagram conversion stay in the repository with their existing data formats. The [parked workspace](App/CaptureWorkspaceApp.swift) remains available to its UI tests. Revisit these workflows once Scratchpad transcription is reliable across the real samples above.

- [ ] **PDF-first review.** Open to a full-width PDF viewer with markup tools and a collapsed Comments pane. Save strokes as the user draws, transcribe completed notes locally, and let users open a mark on the page to edit its text and target. Surface unresolved notes or targets at Share Feedback. Keep comment search, replies, and revision re-anchoring accessible from Comments.
- [ ] **PDF emphasis and note linking.** Treat standalone highlights and underlines as emphasis on exact text spans. Support circles around figures and margin brackets beside paragraphs as region anchors with page coordinates and any enclosed text. Link handwritten notes to labels at arrow tips. Let a single note refer to multiple marked passages across pages. Preserve strikeouts and confirm intent before exporting them as deletion requests. Try the full workflow on a real review with a highlight, a handwritten note, and an arrow to a second passage.
- [ ] **HTML and webpage annotation.** Start with an HTML preview in the macOS review window so an agent can hand off a page and receive anchored feedback. Capture the URL or source file, a stable element identity, a text quote, and geometry in the viewport. Test reattachment across refreshed pages and viewport changes. Evaluate a browser extension for reviewing an existing tab once the in-app flow works.
- [ ] **PowerPoint annotation.** Start by pairing a rendered slide deck with its editable `.pptx` and mapping PDF pages to slide IDs. Return transcribed feedback with the source deck and slide identity so an agent can edit the deck and return a revision. Evaluate shape-level anchors and direct `.pptx` review after the paired-deck workflow is usable.
