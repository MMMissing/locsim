#!/usr/bin/env python3
"""Summary of the survey answers.

Input is the JSON that `wrangler d1 execute ... --json` writes (see docs/RELEASING.md).
Prints counts per question and the free texts; writes nothing.

    python3 tools/survey-report.py answers.json
"""

import json
import sys
from collections import Counter

QUESTIONS = [
    ("uses", "What do you use LocSim for? (several)"),
    ("setup", "How did the setup go?"),
    ("hardest", "Hardest part of the setup"),
    ("price", "Would you pay in the App Store?"),
    ("wish", "What would you like most?"),
]
RATED = ["setLocation", "background", "routes", "favorites", "gpx", "widgets"]
RATINGS = ["good", "okay", "poor", "unused"]


def rows_from(data):
    # wrangler prints a list of results, each with its own rows.
    if isinstance(data, list):
        return [row for part in data for row in part.get("results", [])]
    return data.get("results", [])


def table(title, counter, total):
    print(f"\n{title}")
    for key, count in counter.most_common():
        share = 100 * count / total if total else 0
        print(f"  {key:<16} {count:>5}  {share:5.1f} %")


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    with open(sys.argv[1], encoding="utf-8") as f:
        rows = rows_from(json.load(f))
    answers = []
    for row in rows:
        try:
            answers.append((row, json.loads(row["answers"])))
        except (KeyError, TypeError, ValueError):
            continue
    total = len(answers)
    print(f"{total} answers")
    if not total:
        return

    for field in ("app", "ios", "language", "device"):
        table(field, Counter(row.get(field) or "?" for row, _ in answers), total)

    for key, title in QUESTIONS:
        counter = Counter()
        for _, a in answers:
            value = a.get(key)
            if isinstance(value, list):
                counter.update(value)
            elif value:
                counter[value] += 1
        table(title, counter, total)

    print("\nHow well does it work? (good / okay / poor / unused)")
    for item in RATED:
        counter = Counter(a.get("ratings", {}).get(item) for _, a in answers)
        cells = "  ".join(f"{counter.get(r, 0):>4}" for r in RATINGS)
        print(f"  {item:<12} {cells}")

    texts = [(row.get("received", ""), a.get("feedback", "").strip()) for row, a in answers]
    texts = [t for t in texts if t[1]]
    print(f"\nFree texts ({len(texts)})")
    for day, text in sorted(texts):
        print(f"\n  {day}")
        for line in text.splitlines():
            print(f"    {line}")


if __name__ == "__main__":
    main()
