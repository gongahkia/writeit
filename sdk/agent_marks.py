"""Create local WriteIt agent marks for an exact PDF revision."""

import argparse
import hashlib
import json
import math
from pathlib import Path
from tempfile import TemporaryDirectory
from uuid import UUID, uuid4


def proposal(page, target, text, *, strokes=(), annotation_id=None):
    """Build a mark using a one-based page and bottom-left PDF point coordinates.

    target is (x, y, width, height), and strokes is a sequence of (x, y) paths.
    Reuse annotation_id when sending the same proposal again.
    """
    if type(page) is not int or page < 1:
        raise ValueError("page must be a one-based integer")
    x, y, width, height = target
    if not all(map(math.isfinite, (x, y, width, height))) or width <= 0 or height <= 0:
        raise ValueError("target must be a finite rectangle with positive width and height")
    text = text.strip()
    if not text or len(text.encode("utf8")) > 8000:
        raise ValueError("text must contain 1–8000 UTF-8 bytes")
    paths = [[{"x": sx, "y": sy} for sx, sy in stroke] for stroke in strokes]
    if sum(map(len, paths)) > 4096 or any(len(path) < 2 for path in paths):
        raise ValueError("each path needs at least two points, with at most 4096 points per mark")
    if any(not math.isfinite(value) for path in paths for point in path for value in point.values()):
        raise ValueError("stroke coordinates must be finite")
    mark = {
        "annotationID": str(UUID(str(annotation_id)) if annotation_id is not None else uuid4()),
        "page": page,
        "target": {"x": x, "y": y, "width": width, "height": height},
        "text": text,
    }
    if paths:
        mark["strokes"] = paths
    return mark


def pdf_sha256(pdf):
    digest = hashlib.sha256()
    with Path(pdf).open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def write_agent_marks(pdf, proposals, output="agent-marks.json", *, expected_pdf_sha256=None):
    """Write an importable file and return its path. WriteIt checks page geometry."""
    pdf, output = Path(pdf), Path(output)
    proposals = list(proposals)
    ids = {UUID(mark["annotationID"]) for mark in proposals}
    if not 1 <= len(proposals) <= 100 or len(ids) != len(proposals):
        raise ValueError("provide 1–100 proposals with unique UUIDs")
    if output.suffix.lower() != ".json" or output.resolve() == pdf.resolve():
        raise ValueError("choose a .json output separate from the PDF")
    fingerprint = pdf_sha256(pdf)
    if expected_pdf_sha256 is not None and fingerprint != expected_pdf_sha256:
        raise ValueError("the PDF changed since it was rendered")
    payload = {"version": 1, "pdfSHA256": fingerprint, "proposals": proposals}
    data = (json.dumps(payload, ensure_ascii=False, indent=2, allow_nan=False) + "\n").encode("utf8")
    if len(data) > 2 * 1024 * 1024:
        # Use compact JSON for large vector paths before enforcing the import limit.
        data = json.dumps(payload, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode("utf8")
        if len(data) > 2 * 1024 * 1024:
            raise ValueError("the marks file must be at most 2 MiB")
    with TemporaryDirectory(dir=output.parent) as directory:
        pending = Path(directory) / "marks.json"
        pending.write_bytes(data)
        pending.replace(output)
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pdf", type=Path)
    parser.add_argument("--page", required=True, type=int)
    parser.add_argument("--target", required=True, type=float, nargs=4, metavar=("X", "Y", "WIDTH", "HEIGHT"))
    parser.add_argument("--text", required=True)
    parser.add_argument("--annotation-id", type=UUID)
    parser.add_argument("--output", type=Path, default=Path("agent-marks.json"))
    args = parser.parse_args()
    try:
        mark = proposal(args.page, args.target, args.text, annotation_id=args.annotation_id)
        print(write_agent_marks(args.pdf, [mark], args.output))
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
