#!/usr/bin/env python3
"""App translations, one file per language.

Xcode builds from the String Catalogs (*.xcstrings). translations/<language>.json holds the
same texts for one language, to review and correct them without Xcode:

  python3 tools/l10n.py export                 write translations/*.json from the catalogs
  python3 tools/l10n.py import de              show what translations/de.json would change
  python3 tools/l10n.py import de --apply      write these changes into the catalogs
  python3 tools/l10n.py import file.json       the same for a file from somewhere else
  python3 tools/l10n.py check                  files up to date, nothing missing, placeholders match

Import only changes translations of keys that exist. It never adds or removes keys, never
empties a translation, skips texts whose English changed since the file was made, and
refuses translations whose placeholders differ from the English text.
"""

import json
import os
import re
import sys
import tempfile
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FOLDER = ROOT / "translations"
CATALOGS = [
    "LocSim/Localizable.xcstrings",
    "LocSimWidgets/Localizable.xcstrings",
    "LocSim/InfoPlist.xcstrings",
]
PLACEHOLDER = re.compile(r"%(?:\d+\$)?[-+ #0]*\d*(?:\.\d+)?(?:ll|l|hh|h)?([@dDuUxXoOfeEgGcCsSpaA%])")


def dump_catalog(data):
    # The way Xcode writes catalogs, so a write only shows the changed values in a diff.
    return json.dumps(data, ensure_ascii=False, indent=2, separators=(",", " : "))


def load_catalogs():
    catalogs = {}
    for name in CATALOGS:
        raw = (ROOT / name).read_text(encoding="utf-8")
        data = json.loads(raw)
        if dump_catalog(data) != raw:
            sys.exit(f"{name}: not in the format Xcode writes; open and save it in Xcode first")
        catalogs[name] = data
    return catalogs


def unit(entry, language):
    value = entry.get("localizations", {}).get(language, {}).get("stringUnit", {}).get("value")
    return value if isinstance(value, str) else None


def texts(catalogs):
    """(catalog, key, english, comment, entry) for every text that is translated."""
    for name, data in catalogs.items():
        for key, entry in data["strings"].items():
            if entry.get("shouldTranslate") is False:
                continue
            yield name, key, unit(entry, "en") or key, entry.get("comment"), entry


def languages(catalogs):
    found = set()
    for data in catalogs.values():
        for entry in data["strings"].values():
            found |= set(entry.get("localizations", {}))
    found.discard("en")
    return sorted(found)


def placeholders(text):
    # Positions (%1$@) may change order between languages, the kinds may not.
    return Counter(m.group(1) for m in PLACEHOLDER.finditer(text) if m.group(1) != "%")


def language_file(catalogs, language):
    entries = []
    for name, key, english, comment, entry in texts(catalogs):
        item = {"catalog": name}
        if key != english:
            item["key"] = key
        item["english"] = english
        if comment:
            item["comment"] = comment
        item["translation"] = unit(entry, language)
        entries.append(item)
    return json.dumps({"language": language, "texts": entries}, ensure_ascii=False, indent=2) + "\n"


def write_atomic(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
        os.chmod(tmp, path.stat().st_mode & 0o777 if path.exists() else 0o644)
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise


def export():
    catalogs = load_catalogs()
    for language in languages(catalogs):
        path = FOLDER / f"{language}.json"
        text = language_file(catalogs, language)
        if not path.exists() or path.read_text(encoding="utf-8") != text:
            write_atomic(path, text)
            print(f"wrote {path.relative_to(ROOT)}")


def check():
    catalogs = load_catalogs()
    problems = []
    langs = languages(catalogs)
    for language in langs:
        path = FOLDER / f"{language}.json"
        if not path.exists() or path.read_text(encoding="utf-8") != language_file(catalogs, language):
            problems.append(f"translations/{language}.json is out of date: run python3 tools/l10n.py export")
    for name, key, english, _, entry in texts(catalogs):
        for language in langs:
            value = unit(entry, language)
            if not value:
                problems.append(f"{name}: {language} missing for {key!r}")
            elif placeholders(value) != placeholders(english):
                problems.append(f"{name}: {language} placeholders differ for {key!r}")
    for file in sorted(FOLDER.glob("*.json")):
        if file.stem not in langs:
            problems.append(f"translations/{file.name} has no language in the catalogs")
    for problem in problems:
        print(problem)
    if problems:
        sys.exit(1)
    print(f"ok: {len(langs)} languages")


def import_file(argument, apply):
    path = Path(argument) if argument.endswith(".json") else FOLDER / f"{argument}.json"
    data = json.loads(path.read_text(encoding="utf-8"))
    language = data.get("language")
    catalogs = load_catalogs()
    if language not in languages(catalogs):
        sys.exit(f"{path}: language {language!r} is not in the catalogs")
    changed, skipped = set(), 0
    for item in data.get("texts", []):
        name = item.get("catalog")
        english = item.get("english")
        key = item.get("key", english)
        value = item.get("translation")
        entry = catalogs.get(name, {}).get("strings", {}).get(key)
        if entry is None or entry.get("shouldTranslate") is False:
            print(f"skipped, no such text (its English may have changed): {name}: {key!r}")
            skipped += 1
            continue
        current_english = unit(entry, "en") or key
        old = unit(entry, language)
        if not isinstance(value, str) or not value.strip() or value == old:
            continue
        if english != current_english:
            print(f"skipped, the English text changed: {name}: {key!r}")
            skipped += 1
            continue
        if placeholders(value) != placeholders(current_english):
            print(f"skipped, placeholders differ from the English text: {name}: {key!r}")
            skipped += 1
            continue
        print(f"{name}: {key!r}\n  - {old!r}\n  + {value!r}")
        entry.setdefault("localizations", {})[language] = {"stringUnit": {"state": "translated", "value": value}}
        changed.add(name)
    if not changed:
        print(f"nothing to change ({skipped} skipped)")
        return
    if not apply:
        print(f"\nnot written; run again with --apply ({skipped} skipped)")
        return
    for name in sorted(changed):
        write_atomic(ROOT / name, dump_catalog(catalogs[name]))
        print(f"wrote {name}")
    print("now run python3 tools/l10n.py export")


def main():
    args = sys.argv[1:]
    if args == ["export"]:
        export()
    elif args == ["check"]:
        check()
    elif len(args) in (2, 3) and args[0] == "import" and args[2:] in ([], ["--apply"]):
        import_file(args[1], apply=args[2:] == ["--apply"])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
