# Try handwritten PDF review in WriteIt

**Status** — Accepted as an experiment, December 2, 2026

## Decision

Try an opt-in PDF review mode in the macOS app. The default workflow is system-wide handwriting-to-text. Press a shortcut, write with a mouse or stylus, then review, copy, or insert the recognized text into the focused app. The product baseline for this decision is `9e2df0a5edfb9765a569a91a03fdd038bf1fd382`.

## First experiment

1. Open an agent-generated PDF and circle a passage or region, or drag a highlighter over selectable words. One box can cross a page gap. Its page-level targets share one annotation ID. Text selection is available for precise quotes.
2. Handwrite a comment across one or more pages. Reuse WriteIt’s on-device Apple Vision pipeline to read the comment ink in page order and show the transcription for correction. Undo restores the previous annotation state. Erase removes a stroke or an entire marked comment.
3. Hand off the confirmed text to the agent working on the source. Include the document name, PDF fingerprint, annotation ID, and each page’s enclosed quote or marked position. Keep the ink and page images on the Mac.

The mark identifies the target. A circle or highlight captures a quote or region. An arrow points to a mark, word, or page location. Nearby handwriting can be linked to a clear match in the PDF text layer, with explicit marking available when several passages are close. The written comment supplies the instruction. WriteIt resolves these links on-device and hands off text and positions so the model can act without interpreting a rendered page.

Encrypted reviews are saved by exact PDF fingerprint, independently of the PDF file name. When carrying confirmed feedback to a revision, WriteIt reattaches excerpts with an unambiguous text match and keeps unresolved anchors tied to their original PDF. Drafts and freehand ink remain recoverable on the original revision.

MagicTeX documents a similar feedback loop using typed comments. AnnotateGPT’s study found that marks without an explicit instruction were harder to interpret. Together these support trying anchored handwritten comments with a text-only handoff. [MagicTeX comment workflow](https://github.com/ZoeLinUTS/MagicTeX-mcp/blob/main/docs/USER-GUIDE.md#the-comment-loop-review-on-the-pdf-claude-edits-the-source) · [AnnotateGPT study](https://vialab.github.io/AnnotateGPT/)

## How we’ll decide

Try real agent-generated drafts and compare the full handwriting flow with typing anchored comments. Check whether the transcription preserves the intended instruction, how much correction it takes, and whether the agent revises the intended source passage without clarification. Expand the mode if handwriting feels faster or more comfortable and the revisions reliably match the feedback.

## Revert path

Give PDF review its own entry point and keep its integration in independently revertible commits. Reuse the existing OCR and ink capture while keeping PDF review data separate from handwriting settings and history. If the experiment adds more friction than value, remove the PDF review entry point and revert the experiment commits. The existing shortcut, capture, review, and delivery flow remains available throughout, so returning to the baseline requires no reset of settings or history.
