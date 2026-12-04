# WriteIt

WriteIt is a local-first, open-source macOS utility for turning handwriting into text. Press a global shortcut, write with a mouse or tablet stylus, then send the recognized result to the text field that was focused when capture began.

The repository also contains an in-development [Windows 11 MVP](Windows/README.md). It is a separate native WinUI 3 implementation with local OCR, encrypted history, and best-effort paste delivery; it does not yet have feature parity with macOS.

## Source beta

WriteIt is currently distributed as a source-first beta for Apple Silicon. It is not signed or notarized, and this repository does not provide downloadable OCR models or configured cloud OCR providers.

## Features

- Bottom-of-screen handwriting capture with mouse, tablet, and pressure input
- Resizable Scratchpad with live on-device recognition, undo, and a stroke eraser
- On-device Apple Vision OCR with runtime-discovered languages and an optional second language per capture
- English fallback when the selected local language is unavailable
- Paste, Accessibility replacement, or clipboard-only delivery
- Editable review, retry, cancellation, undo, and no-ink feedback
- Encrypted local history; new installs retain text only for seven days
- Optional OpenAI-compatible text cleanup; only recognized text is sent
- Optional local LaTeX or MathJax output for supported handwritten symbols and math phrases
- Deterministic flowchart export as ASCII, Mermaid, Excalidraw JSON, or SVG
- Deterministic UML class, sequence, state, and use-case diagram export; use-case diagrams export as PlantUML, SVG, or Excalidraw because Mermaid has no native UML use-case syntax
- Optional AI diagram fallback with explicit image-and-text consent

## Privacy

Apple Vision recognition runs on-device. WriteIt does not collect screen context, URLs, clipboard contents, raw ink, or recognized text in diagnostics.

Structured diagnostic events contain fixed lifecycle codes only, stay local, and retain at most 200 events from the last seven days. Turn off **Retain diagnostic logs** to delete them immediately and prevent new retained events. Diagnostic export contains event codes and timestamps only; it excludes text, ink, screenshots, identifiers, and credentials.

Anonymous metrics are off by default. When enabled, fixed lifecycle codes are queued locally and are not sent by this build. Optional AI cleanup is also off by default; when enabled, it sends recognized text to the endpoint and model selected by the user. Optional AI diagram fallback is separately off by default; when enabled with current consent, it can send the rendered capture image and recognized text to that endpoint only after local diagram translation does not qualify. API keys stay in Keychain.

Configured Google Cloud Vision and Azure AI Vision providers can read ink with explicit consent. Scratchpad live recognition and PDF comment transcription use Apple Vision on-device.

---

## Requirements

- macOS 15+
- Apple Silicon is the current supported development target
- Accessibility permission for the global shortcut and insertion

## Getting started

1. Build and open WriteIt.
2. Enable Accessibility when prompted.
3. Set a shortcut in Settings.
4. Focus a text field in another app.
5. Press the shortcut, write, then press it again to recognize.
6. Retry, review, or use the copied result if direct delivery is unavailable.

Use the menu bar pencil to start or cancel a capture, copy your last saved transcript, switch the default recognizer or language, or open Scratchpad, PDF Review, History, and Settings. **Copy Last Transcript** is available when History is enabled and contains a transcript. **Check for Updates** opens the repository releases page.

To write in two languages, choose a primary and **Second language (on-device)** in the menu bar’s **Language** menu or in Capture settings. Apple Vision uses the pair for Quick Record, Scratchpad, and PDF handwriting. The picker exposes the languages the installed Vision revision reports, including additional scripts when available. Try English with French or Chinese. Vision pairs Chinese with English or the other Chinese script and gives Chinese priority when paired with English.

### Try the Scratchpad

Choose **Open Scratchpad**, write or draw on the canvas, and pause briefly to see the live output. Scratchpad automatically saves ink and accepted review results in encrypted local storage. **New Page** opens a blank page in the same window. Use the page controls to return to earlier pages. WriteIt remembers the last open page and regenerates its live transcript. **Copy** and **Export** share the current page’s output.

Erase individual strokes or use **Undo** to reverse changes on the current page. You can resize the window and drag the divider. To remove the saved notebook, choose **Privacy → Delete local data → Scratchpad**.

- **Text.** Write a short phrase, erase a word, and write a replacement. Compare the updated output in Plain text, Markdown, and Org. These formats save the transcript as `.txt`, `.md`, or `.org`.
- **Emphasis.** Draw a straight line under a word or through its middle. Choose **Rich Text** to see and keep the underline or strike-through in an RTF file, or save the corresponding markup in Markdown or Org. Plain text preserves the words.
- **Unreadable ink.** Choose **Review Ink** and drag a box around the complete strokes. The sheet checks a detailed crop with on-device OCR. Check the suggested text, retry with the qualified local TrOCR model or a configured cloud OCR provider, or choose **Keep as Image**. Cloud OCR requires confirmation for the displayed crop. Rich Text embeds the image in an RTFD document. Markdown and Org link to a PNG saved alongside the document. Plain text references that file, and LaTeX uses an `\includegraphics` reference.
- **Line breaks.** Scratchpad keeps detected handwritten rows in the live output, clipboard, and exports by default. Turn off **Line breaks** to join the rows with spaces.
- **Math.** Choose **Markdown + MathJax** for a `.md` file with prose and dollar-delimited math lines, or **LaTeX** for a `.tex` fragment. Write each equation on its own row. A stacked fraction stays in one equation with its numerator and denominator, and simple slash fractions such as `(x+1)/(y-1)` also convert to TeX. Draw matching parentheses, square brackets, or braces in continuous strokes around a group. Write exponents and subscripts smaller next to their base. For a square root, draw the hook and bar as one stroke. Recognized comparisons, percentages, functions such as `sin(x)`, and symbols such as `∑` and `∫` also have TeX equivalents.
- **Diagrams.** Scratchpad exports detected flowcharts and UML class, sequence, and state diagrams as Mermaid. Draw and connect shapes such as rectangles, diamonds, capsules, database cylinders, and parallelograms. Write node labels inside the shape and branch labels beside the arrow. Choose **Review Flowchart** to correct a shape or label before exporting. You can also choose document and cloud shapes in the review. Mermaid 11.3 or later renders these and the triangle shape. UML use-case diagrams offer PlantUML, SVG, and Excalidraw.

Scratchpad uses the same local recognition and diagram analysis as Quick Record. Live updates use an on-device backend and run local replacement rules. Copying or saving happens on demand.

## Development

Build and run:

```sh
./script/build_and_run.sh
```

Run tests:

```sh
swift test
```

Verify a source-beta checkout on macOS with Xcode installed:

```sh
./script/verify_source_beta.sh
```

It builds and tests in temporary SwiftPM scratch paths, validates release attribution, and removes the paths without modifying `.build`. See [BUILD.md](BUILD.md) for release and notarization notes.

## Project direction

The active implementation plan is tracked in this repository’s GitHub issues. Current work includes verified model manifests, profile-scoped cloud consent, delivery compatibility testing, and privacy-preserving diagnostics/export.

The [handwritten PDF review decision](docs/decisions/0001-pdf-review-experiment.md) records the macOS experiment and the path back to the current product if it falls short.

Choose **Open PDF Review** from the WriteIt menu bar. Use **Circle** to draw a loop or box, drag **Highlight** over selectable text, or drag an **Arrow** from the note toward a marked region or word on the same page. These tools can add targets to the same draft. A box can span the gap between pages and still create one comment. Use **Facing Pages** to review a spread.

With **Write**, add handwriting to a marked note or start beside PDF text. **Transcribe** reads the handwriting locally in page order and suggests a nearby text line when there is a clear match. Check that target in the sidebar, or draw a mark to choose a different one. Use **Find Nearby Text** to try linking the note before transcription. If several lines are about as close, choose a target explicitly before saving. **Erase** removes a handwriting stroke or a whole marked comment, and **Undo** restores the last annotation change.

Click a feedback item or its page links to jump to its marks. With the earlier review open, use **Open Revision and Carry Feedback** to move confirmed comments to a regenerated PDF. Text that can be matched unambiguously is reattached. For a target that still shows its original page, choose **Re-anchor** and select, highlight, or circle the replacement in the current PDF.

**Share Feedback → Save to Project** creates a folder with `feedback.md` and `feedback.json` and remembers your project folder for the review. If the agent returns a revised PDF with `response.json` beside it, choose **Open Revision & Reply…** and select the PDF. WriteIt checks the reply against the PDF fingerprint and opens both together. You can also open a revision and import a reply separately. **Copy Feedback** is available from the share menu.

A generator can place a source map such as `brief.writeit-map.json` beside `brief.pdf`. Select the source project root when you save feedback. WriteIt links each target to a source file and section or line when the geometry matches unambiguously and both file fingerprints match. Other targets retain their PDF quote and coordinates, with the reason the source link needs review. [Source map SDK and Markdown example](sdk/README.md#map-pdf-regions-to-editable-source)

The sidebar brings agent suggestions, unresolved anchors, and feedback that needs a check to the top. Select a comment to emphasize its mark on the PDF, or use **Search comments** to find words in your saved transcriptions. **Mark Verified** applies to the open PDF revision. When you carry feedback forward, the sidebar identifies verification from an earlier revision.

An agent can use the [agent handwriting SDK](sdk/README.md) to propose a note with text and optional pen strokes. Open the same PDF, choose **Import → Agent Marks…**, then accept, edit and accept, or dismiss each suggestion. Exported feedback includes the text and agent attribution for accepted notes.

### Optional PDF skills

In **Settings → Cleanup → PDF review skills**, enable Socratic Tutor or the reader tools. They use the configured OpenAI-compatible chat completions URL and model independently of the AI cleanup toggle. A loopback endpoint can run without an API key. Hosted endpoints use the key saved above. A request sends the selected passage and any submitted answer or confirmed note. OCR runs on the Mac, and PDF pages and raw ink stay local to WriteIt.

- **Learn this.** Select or circle text and choose **Skills → Learn this** before starting a comment. The tutor asks one question at a time. Write on the PDF or type an answer, check its transcription, and choose **Submit Answer**. Pause to return to document review. Resume the saved session from **Skills** on the same PDF revision. The session and unfinished answer are stored with the encrypted PDF review.
- **Discernment Nudge.** Choose it under **Skills** to get short questions about facts, assumptions, or gaps worth checking in the marked passage or accompanying note.
- **Reader Check.** Optionally describe the intended audience. WriteIt predicts likely reader questions, then uses a fresh request to check whether the passage answers them. Both reader tools return proposed marks you can accept, edit, or dismiss.
- **PDF Visual QA.** Give your agent the [bundled skill](sdk/skills/pdf-visual-qa/SKILL.md) to inspect a rendered PDF and return layout findings as `agent-marks.json`. The renderer runs locally and the SDK maps findings back onto the exact PDF revision.

The tutoring and reader workflows draw on [Jane Street's Socratic Tutor](https://github.com/janestreet/agent_skills/blob/master/socratic-tutor/SKILL.md), [Anthropic's Discernment Nudge](https://github.com/anthropics/skills/blob/main/skills/discernment-nudge/SKILL.md), and [Reader Testing](https://github.com/anthropics/skills/blob/main/skills/doc-coauthoring/SKILL.md#stage-3-reader-testing).

WriteIt saves drafts, ink, and feedback status in encrypted local storage. Reopen the same PDF revision to recover its review. Project exports contain the confirmed note, PDF fingerprint, annotation ID, and target text and coordinates, including arrow tips when available. For a figure or image-only page, the mark supplies a page and location. PDF images and raw handwriting stay local. Use **Privacy → Delete local data → PDF reviews** to remove the app’s saved reviews.

HTML and PowerPoint review are tracked in the [annotation backlog](TODO.md).

## License

WriteIt is licensed under the [MIT License](LICENSE). Copyright © 2026 Gabriel Ong Zhe Mian.
