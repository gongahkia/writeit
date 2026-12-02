---
name: pdf-visual-qa
description: Inspect the rendered pages of a PDF for visible layout defects and return optional, anchored WriteIt review marks. Use after generating or revising a PDF or when asked to check its layout.
---

# PDF visual QA for WriteIt

Inspect the exact PDF the reviewer will open. Run these commands from the WriteIt repository root or use the corresponding absolute paths from its SDK.

1. Render the complete PDF with `swift sdk/render_pdf_for_qa.swift draft.pdf qa-render`. Choose a fresh render directory. Read `qa-render/manifest.json` for the page list and open each PNG at a size where small text is legible.
2. Inspect edges, tables, charts, headings, captions, and page transitions. Look for clipping, overlaps, broken tables, missing or poorly cropped figures, stray headers or footers, orphaned captions, awkward page breaks, and placeholders. Record a finding only after seeing the defect on a rendered page. If any page could not be inspected, identify that page in the report.
3. Save `findings.json` as an array. Use the manifest's one-based page number and a tight rectangle measured on the original PNG in pixels from its top-left corner. Express each defect in one actionable sentence.

```json
[
  {"page": 2, "box": [42, 380, 360, 56], "text": "Move the caption up so the final line fits on this page."}
]
```

4. Run `python3 sdk/pdf_visual_qa.py draft.pdf qa-render/manifest.json findings.json --output agent-marks.json`. The converter checks that the render and PDF revisions match and converts each rectangle to WriteIt's PDF coordinates. Use `[]` for a pass with no findings. The command prints a status and leaves the marks file absent in a fresh output location.
5. Give the reviewer the PDF and marks file. In WriteIt choose **Import → Agent Marks…** to review the suggestions. If the PDF is regenerated, render that revision and repeat the checks against the new pages.

The inspection checklist is adapted from [OpenAI's PDF export visual QA reference](https://github.com/openai/plugins/blob/main/plugins/google-drive/skills/google-docs/references/reference-pdf-export-visual-qa.md).
