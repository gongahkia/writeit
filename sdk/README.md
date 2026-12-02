# Agent handwriting SDK

An agent can propose handwritten comments on a PDF with the standard-library Python CLI or module. Open the same PDF in WriteIt and choose **Import → Agent Marks…**. The PDF review window previews the proposed marks in purple. Accept, edit and accept, or dismiss each suggestion. Accepted notes appear in Feedback and export as plain text with `author: "agent"` in `feedback.json`.

For a layout pass, use the bundled [PDF Visual QA skill](skills/pdf-visual-qa/SKILL.md). Its macOS renderer creates page images locally, and its Python helper turns observed defects into proposed marks. The reviewed PDF and its render manifest stay paired by SHA-256.

## Create a handwritten note

```sh
python3 sdk/agent_marks.py review.pdf \
  --page 1 --target 36 420 180 40 \
  --text 'Move the caption closer to the figure.' \
  --output agent-marks.json
```

Use the actual coordinates of the passage, figure, or area being reviewed. Each suggestion targets one page, and page numbers start at 1. Target bounds use `(x, y, width, height)` in the PDF's unrotated page coordinates, in points from the lower-left. This is the same coordinate space as `boundsInPDFPoints` in `feedback.json`. The target and all stroke points must fit inside the page crop box. A stroke can extend outside the target rectangle to add an arrow in the margin.

## Supply pen paths from an agent script

Run from the repository root or copy `agent_marks.py` into the agent's tooling.

```python
from sdk.agent_marks import proposal, write_agent_marks

mark = proposal(
    page=1,
    target=(36, 420, 180, 40),
    text="Move the caption closer to the figure.",
    strokes=[[(230, 470), (216, 450)], [(226, 452), (216, 450), (217, 460)]],
    annotation_id="22f98e31-89aa-488b-890a-16551f1d8acc",
)
write_agent_marks("review.pdf", [mark])
```

Omit `strokes` to show the note itself in a handwriting style. With supplied strokes, the canvas shows those paths with an Agent label and the sidebar keeps the full text. Editing a suggestion regenerates its handwriting from the updated text. Pending suggestions stay with their original PDF revision. Accepted suggestions can carry forward with other feedback, with handwriting drawn from text at the new anchor once matched or manually re-anchored.

## JSON format

Tools in other languages can emit the same versioned file. The SDK computes `pdfSHA256` from the PDF's exact bytes.

```json
{
  "version": 1,
  "pdfSHA256": "<lowercase SHA-256 of the PDF>",
  "proposals": [
    {
      "annotationID": "22f98e31-89aa-488b-890a-16551f1d8acc",
      "page": 1,
      "target": {"x": 36, "y": 420, "width": 180, "height": 40},
      "text": "Move the caption closer to the figure.",
      "strokes": [[{"x": 230, "y": 470}, {"x": 216, "y": 450}]]
    }
  ]
}
```

Use 1–100 unique annotation UUIDs per file, up to 8,000 UTF-8 bytes of text and 4,096 stroke points per mark. Each stroke needs at least two points. The file limit is 2 MiB. Keep the same UUID when retrying a delivery so accepted or dismissed suggestions stay resolved. Give a new suggestion its own UUID.
