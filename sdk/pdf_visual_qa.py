"""Turn observed defects on rendered pages into exact-revision WriteIt marks."""

import argparse
import json
import math
from pathlib import Path

from agent_marks import pdf_sha256, proposal, write_agent_marks


def target_in_pdf(finding, page):
    x, y, width, height = finding["box"]
    if not all(map(math.isfinite, (x, y, width, height))) or width <= 0 or height <= 0:
        raise ValueError("each finding needs a finite image rectangle with positive width and height")
    if not (0 <= x < x + width <= page["width"] and 0 <= y < y + height <= page["height"]):
        raise ValueError("finding rectangle is outside its rendered page")
    a, b, c, d, tx, ty = page["renderToPDF"]
    corners = [(a * px + c * py + tx, b * px + d * py + ty)
               for px in (x, x + width) for py in (page["height"] - y, page["height"] - y - height)]
    xs, ys = zip(*corners)
    crop_x, crop_y, crop_width, crop_height = page["cropBox"]
    left = max(min(xs), crop_x)
    bottom = max(min(ys), crop_y)
    right = min(max(xs), crop_x + crop_width)
    top = min(max(ys), crop_y + crop_height)
    if right <= left or top <= bottom:
        raise ValueError("finding rectangle does not intersect its PDF page crop box")
    return left, bottom, right - left, top - bottom


def write_findings(pdf, manifest, findings, output):
    if manifest["version"] != 1 or manifest["pdfSHA256"] != pdf_sha256(pdf):
        raise ValueError("render manifest belongs to a different PDF revision or format")
    if not isinstance(findings, list):
        raise ValueError("findings must be a JSON array")
    if not findings:
        return None
    if len(findings) > 100:
        raise ValueError("use up to 100 findings per marks file")
    pages = {page["page"]: page for page in manifest["pages"]}
    marks = []
    for finding in findings:
        number = finding["page"]
        if type(number) is not int or number not in pages:
            raise ValueError("each finding must name a page from the manifest")
        marks.append(proposal(number, target_in_pdf(finding, pages[number]), finding["text"],
                              annotation_id=finding.get("annotationID")))
    return write_agent_marks(pdf, marks, output, expected_pdf_sha256=manifest["pdfSHA256"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pdf", type=Path)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("findings", type=Path)
    parser.add_argument("--output", type=Path, default=Path("agent-marks.json"))
    args = parser.parse_args()
    try:
        output = write_findings(args.pdf, json.loads(args.manifest.read_text(encoding="utf-8")),
                                json.loads(args.findings.read_text(encoding="utf-8")), args.output)
        print(output if output is not None else "No findings to import.")
    except (OSError, ValueError, TypeError, KeyError, AttributeError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
