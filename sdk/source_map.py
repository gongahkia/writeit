"""Write PDF region-to-source metadata for WriteIt from a document generator."""

import argparse
import json
import math
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

if __package__:
    from .agent_marks import pdf_sha256
else:
    from agent_marks import pdf_sha256


def write_source_map(pdf, project, regions):
    """Attach source hashes to regions from a completed PDF render."""
    pdf = Path(pdf).resolve(strict=True)
    project = Path(project).resolve(strict=True)
    if pdf.suffix.lower() != ".pdf" or not pdf.is_file() or not project.is_dir():
        raise ValueError("choose a rendered PDF and its source project directory")
    if not isinstance(regions, list) or not 1 <= len(regions) <= 5000:
        raise ValueError("provide a JSON list of 1–5000 mapped regions")

    source_digests = {}
    mapped = []
    for region in regions:
        page = region["page"]
        if type(page) is not int or page < 1:
            raise ValueError("page numbers start at 1")
        x, y, width, height = (region["boundsInPDFPoints"][key] for key in ("x", "y", "width", "height"))
        if not all(type(value) in (int, float) and math.isfinite(value) for value in (x, y, width, height)) or width <= 0 or height <= 0:
            raise ValueError("region bounds must be finite with positive width and height")
        location = region["source"]
        path = location["path"]
        if not isinstance(path, str) or not 1 <= len(path.encode("utf-8")) <= 512 or not path.isprintable() \
                or "\\" in path or ":" in path or any(part in ("", ".", "..") for part in path.split("/")):
            raise ValueError("source paths must be relative to the project")
        section = location.get("sectionID")
        line = location.get("line")
        if line is None and section is None:
            raise ValueError("provide a section ID or line for every source location")
        if line is not None and (type(line) is not int or not 1 <= line <= sys.maxsize):
            raise ValueError("source lines must be positive integers")
        if section is not None and (not isinstance(section, str) or not section.strip() or not section.isprintable()
                                    or len(section.encode("utf-8")) > 200):
            raise ValueError("section IDs must be nonempty text of at most 200 bytes")
        if path not in source_digests:
            source = (project / path).resolve(strict=True)
            if project not in source.parents or not source.is_file() or source.stat().st_size > 16 * 1024 * 1024:
                raise ValueError(f"source file is unavailable in this project: {path}")
            source_digests[path] = pdf_sha256(source)

        source = {"path": path, "sourceSHA256": source_digests[path]}
        if line is not None:
            source["line"] = line
        if section is not None:
            source["sectionID"] = section
        mapped.append({"page": page, "boundsInPDFPoints": {"x": x, "y": y, "width": width, "height": height},
                       "source": source})

    output = pdf.with_suffix(".writeit-map.json")
    data = (json.dumps({"version": 1, "pdfSHA256": pdf_sha256(pdf), "regions": mapped},
                       ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n").encode("utf-8")
    if len(data) > 2 * 1024 * 1024:
        raise ValueError("the source map must be at most 2 MiB")
    with TemporaryDirectory(dir=output.parent) as directory:
        pending = Path(directory) / output.name
        pending.write_bytes(data)
        pending.replace(output)
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pdf", type=Path)
    parser.add_argument("project", type=Path, help="root directory for source paths")
    parser.add_argument("regions", type=Path, help="region coordinates emitted during the PDF render")
    args = parser.parse_args()
    try:
        print(write_source_map(args.pdf, args.project, json.loads(args.regions.read_text(encoding="utf-8"))))
    except (OSError, ValueError, TypeError, KeyError, OverflowError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
