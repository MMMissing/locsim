#!/usr/bin/env python3
"""Summary of the survey answers.

Input is the JSON that `wrangler d1 execute ... --json` writes (see docs/RELEASING.md).
Prints counts per question and the free texts; writes nothing. Test answers (from builds run
from Xcode) are left out, or shown alone with --test.

    python3 tools/survey-report.py answers.json
    python3 tools/survey-report.py answers.json --test
"""

import json
import sys
from collections import Counter

QUESTIONS = [
    ("uses", "What do you use LocSim for? (several)"),
    ("setup", "How did the setup go?"),
    ("hardest", "Hardest part of the setup"),
    ("price", "Would you pay in the App Store?"),
    ("wishes", "What would you like? (several)"),
]
RATED = ["setLocation", "background", "routes", "favorites", "gpx", "widgets"]


# Own words after a choice, then the last question.
TEXTS = [
    ("usesOther", "Uses: something else"),
    ("setupHelp", "Setup: what they needed help with"),
    ("wishLanguages", "Wishes: which languages"),
    ("wishOther", "Wishes: what else"),
    ("feedback", "Free texts"),
]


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
    # A text the server let through must not stop the report halfway.
    sys.stdout.reconfigure(errors="backslashreplace")
    arguments = sys.argv[1:]
    tests = "--test" in arguments
    files = [a for a in arguments if a != "--test"]
    if len(files) != 1 or len(arguments) - len(files) > 1:
        sys.exit(__doc__)
    with open(files[0], encoding="utf-8") as f:
        rows = rows_from(json.load(f))
    answers = []
    for row in rows:
        if bool(row.get("test")) != tests:
            continue
        try:
            answers.append((row, json.loads(row["answers"])))
        except (KeyError, TypeError, ValueError):
            continue
    total = len(answers)
    print(f"{total} test answers" if tests else f"{total} answers")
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

    print("\nHow well does it work? (answers with 1 to 5 stars, average, not used)")
    print(f"  {'':<12} {'1':>4}  {'2':>4}  {'3':>4}  {'4':>4}  {'5':>4}   avg  not used")
    for item in RATED:
        given = [a.get("ratings", {}).get(item) for _, a in answers]
        stars = [v for v in given if isinstance(v, int) and 1 <= v <= 5]
        counter = Counter(stars)
        cells = "  ".join(f"{counter.get(n, 0):>4}" for n in range(1, 6))
        average = f"{sum(stars) / len(stars):.1f}" if stars else "–"
        print(f"  {item:<12} {cells}  {average:>4}  {given.count(0):>8}")

    for key, title in TEXTS:
        texts = [(row.get("received", ""), str(a.get(key, "")).strip()) for row, a in answers]
        texts = [t for t in texts if t[1]]
        if not texts:
            continue
        print(f"\n{title} ({len(texts)})")
        for day, text in sorted(texts):
            print(f"\n  {day}")
            for line in text.splitlines():
                print(f"    {line}")


if __name__ == "__main__":
    main()
