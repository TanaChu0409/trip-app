"""Summarize only application source lines present in Flutter's LCOV report."""
from pathlib import Path
import sys


def count_lines(report: str, app: Path) -> tuple[int, int]:
    lib = (app / "lib").resolve()
    source = None
    hits = {}
    for entry in report.splitlines():
        if entry.startswith("SF:"):
            candidate = (app / entry[3:]).resolve()
            source = candidate if candidate.is_relative_to(lib) else None
        elif entry == "end_of_record":
            source = None
        elif source is not None and entry.startswith("DA:"):
            fields = entry[3:].split(",")
            line, count = int(fields[0]), int(fields[1])
            if line <= 0 or count < 0:
                raise ValueError("invalid LCOV line or execution count")
            key = source, line
            hits[key] = hits.get(key, False) or count > 0
    if not hits:
        raise ValueError("no executable lines under app/lib in Flutter LCOV")
    return sum(hits.values()), len(hits)


def main() -> None:
    app = Path(__file__).resolve().parents[1] / "app"
    report = app / "coverage" / "lcov.info"
    try:
        hit, total = count_lines(report.read_text(encoding="utf-8"), app)
    except (OSError, ValueError, IndexError) as error:
        sys.exit(f"Cannot summarize Flutter LCOV: {error}")
    print("### Flutter unit/widget line coverage")
    print(f"Flutter line coverage: {100 * hit / total:.2f}% ({hit}/{total} lines)")
    print()
    print("Counts only executable lines from app/lib present in the LCOV report.")
    print("Unreported files, database policy checks, and Chromium E2E are not included.")
    print("This is a baseline, not a minimum percentage gate.")


if __name__ == "__main__":
    main()
