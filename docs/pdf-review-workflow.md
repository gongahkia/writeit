# Parked PDF review workflow

The macOS transcription build opens Scratchpad. This guide preserves the PDF workspace instructions for when that workflow is resumed.

Choose **Open PDF Review** from the WriteIt menu bar. Use **Circle** to draw a loop or box, drag **Highlight** over selectable text, or drag an **Arrow** from the note toward a marked region or word on the same page. These tools can add targets to the same draft. A box can span the gap between pages and still create one comment. Use **Facing Pages** to review a spread.

With **Write**, add handwriting to a marked note or start beside PDF text. **Transcribe** reads the handwriting locally in page order and suggests a nearby text line when there is a clear match. Check that target in the sidebar, or draw a mark to choose a different one. Use **Find Nearby Text** to try linking the note before transcription. If several lines are about as close, choose a target explicitly before saving. **Erase** removes a handwriting stroke or a whole marked comment, and **Undo** restores the last annotation change.

Click a feedback item or its page links to jump to its marks. With the earlier review open, use **Open Revision and Carry Feedback** to move confirmed comments to a regenerated PDF. Text that can be matched unambiguously is reattached. For a target that still shows its original page, choose **Re-anchor** and select, highlight, or circle the replacement in the current PDF.

**Share Feedback → Save to Project** creates a folder with `feedback.md` and `feedback.json` and remembers your project folder for the review. If the agent returns a revised PDF with `response.json` beside it, choose **Open Revision & Reply…** and select the PDF. WriteIt checks the reply against the PDF fingerprint and opens both together. You can also open a revision and import a reply separately. **Copy Feedback** is available from the share menu.

A generator can place a source map such as `brief.writeit-map.json` beside `brief.pdf`. Select the source project root when you save feedback. WriteIt links each target to a source file and section or line when the geometry matches unambiguously and both file fingerprints match. Other targets retain their PDF quote and coordinates, with the reason the source link needs review. [Source map SDK and Markdown example](../sdk/README.md#map-pdf-regions-to-editable-source)

The sidebar brings agent suggestions, unresolved anchors, and feedback that needs a check to the top. Select a comment to emphasize its mark on the PDF, or use **Search comments** to find words in your saved transcriptions. **Mark Verified** applies to the open PDF revision. When you carry feedback forward, the sidebar identifies verification from an earlier revision.

An agent can use the [agent handwriting SDK](../sdk/README.md) to propose a note with text and optional pen strokes. Open the same PDF, choose **Import → Agent Marks…**, then accept, edit and accept, or dismiss each suggestion. Exported feedback includes the text and agent attribution for accepted notes.

### Optional PDF skills

In **Settings → Cleanup → PDF review skills**, enable Socratic Tutor or the reader tools. They use the configured OpenAI-compatible chat completions URL and model independently of the AI cleanup toggle. A loopback endpoint can run without an API key. Hosted endpoints use the key saved above. A request sends the selected passage and any submitted answer or confirmed note. OCR runs on the Mac, and PDF pages and raw ink stay local to WriteIt.

- **Learn this.** Select or circle text and choose **Skills → Learn this** before starting a comment. The tutor asks one question at a time. Write on the PDF or type an answer, check its transcription, and choose **Submit Answer**. Pause to return to document review. Resume the saved session from **Skills** on the same PDF revision. The session and unfinished answer are stored with the encrypted PDF review.
- **Discernment Nudge.** Choose it under **Skills** to get short questions about facts, assumptions, or gaps worth checking in the marked passage or accompanying note.
- **Reader Check.** Optionally describe the intended audience. WriteIt predicts likely reader questions, then uses a fresh request to check whether the passage answers them. Both reader tools return proposed marks you can accept, edit, or dismiss.
- **PDF Visual QA.** Give your agent the [bundled skill](../sdk/skills/pdf-visual-qa/SKILL.md) to inspect a rendered PDF and return layout findings as `agent-marks.json`. The renderer runs locally and the SDK maps findings back onto the exact PDF revision.

The tutoring and reader workflows draw on [Jane Street's Socratic Tutor](https://github.com/janestreet/agent_skills/blob/master/socratic-tutor/SKILL.md), [Anthropic's Discernment Nudge](https://github.com/anthropics/skills/blob/main/skills/discernment-nudge/SKILL.md), and [Reader Testing](https://github.com/anthropics/skills/blob/main/skills/doc-coauthoring/SKILL.md#stage-3-reader-testing).

WriteIt saves drafts, ink, and feedback status in encrypted local storage. Reopen the same PDF revision to recover its review. Project exports contain the confirmed note, PDF fingerprint, annotation ID, and target text and coordinates, including arrow tips when available. For a figure or image-only page, the mark supplies a page and location. PDF images and raw handwriting stay local. Use **Privacy → Delete local data → PDF reviews** to remove the app’s saved reviews.

HTML and PowerPoint review are tracked in the [annotation backlog](../TODO.md).
