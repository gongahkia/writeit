# WriteIt

WriteIt opens a local macOS Scratchpad for turning handwriting into text. Write with a mouse or tablet stylus and read the live transcript beside your ink.

The repository also contains an in-development [Windows 11 MVP](Windows/README.md) with its own capture and delivery workflow.

## Getting started

Build and open WriteIt on macOS 15 or later. The Scratchpad opens on launch and restores your last page.

- Write on the canvas and pause briefly to see the transcript. Use the divider to resize the writing or output area.
- Use **New Page** for a blank page and the page controls to return to earlier ink. Pages and accepted corrections autosave in encrypted local storage.
- Choose **Copy** or **Export** to share the current page's output. The **Line breaks** toggle controls whether detected rows stay separate or join with spaces.
- Use **Review Ink** and drag around a sample to compare the crop with the suggested transcript. Edit the text and choose **Use Text** to save the correction. When comparing good and bad results, keep the original ink and the expected text handy.
- Choose **WriteIt → Settings** to set a primary or second recognition language. Use **Delete All Pages** there to erase the notebook.

## Transcription formats

- **Plain text, Markdown, Org, and Rich Text** are available for notes. A straight underline or strike-through can carry through to formats that support emphasis.
- **Markdown + MathJax** and **LaTeX** preserve supported mathematical notation such as stacked fractions, roots, brackets, and scripts.
- **Keep as Image** in ink review embeds an unreadable crop in Rich Text or saves a companion image for text exports.

Live transcription uses Apple Vision on the Mac. The crop review can retry with a qualified local TrOCR model if it is already installed.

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

The [backlog](TODO.md) tracks the current transcription work and the workflows to revisit. The [PDF review guide](docs/pdf-review-workflow.md) and [handwritten PDF review decision](docs/decisions/0001-pdf-review-experiment.md) preserve the earlier PDF and tutoring workflows.

## License

WriteIt is licensed under the [MIT License](LICENSE). Copyright © 2026 Gabriel Ong Zhe Mian.
