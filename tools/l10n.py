#!/usr/bin/env python3
"""App translations, one file per language.

Xcode builds from the String Catalogs (*.xcstrings). translations/<language>.json holds the
same texts for one language, to review and correct them without Xcode:

  python3 tools/l10n.py export                 write translations/*.json from the catalogs
  python3 tools/l10n.py export --discard       the same, dropping translations that differ
  python3 tools/l10n.py import de              show what translations/de.json would change
  python3 tools/l10n.py import de --apply      write these changes into the catalogs
  python3 tools/l10n.py import file.json       the same for a file from somewhere else
  python3 tools/l10n.py check                  files up to date, nothing missing, placeholders match

Export writes new files, new texts and changed English texts without asking. When a file has
a translation that differs from the catalogs, export lists it and writes nothing: import the
file first to keep it, or run export --discard to drop it (e.g. after a correction in Xcode).

Import only changes translations of keys that exist. It never adds or removes keys, never
empties a translation, skips texts whose English changed since the file was made and texts
with plural or device variations (edit those in Xcode), and refuses translations whose
placeholders differ from the English text. Placeholders count in order (%@, %lld) or by
their number (%2$@); each one has to come exactly once and with the same kind.
"""

import json
import os
import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FOLDER = ROOT / "translations"
CATALOGS = [
    "LocSim/Localizable.xcstrings",
    "LocSimWidgets/Localizable.xcstrings",
    "LocSim/InfoPlist.xcstrings",
]
PLACEHOLDER = re.compile(r"%(?:(\d+)\$)?[-+ #0]*\d*(?:\.\d+)?(?:ll|l|hh|h)?([@dDuUxXoOfeEgGcCsSpaA%])")
KEEP = "to take them into the catalogs: python3 tools/l10n.py import {} --apply, then python3 tools/l10n.py export"
DROP = "to drop them (e.g. after a correction in Xcode): python3 tools/l10n.py export --discard"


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


def has_variations(entry, language):
    # Plural or device forms. The files hold one text per language, so these stay with Xcode.
    found = entry.get("localizations", {}).get(language, {})
    return "variations" in found or "substitutions" in found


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
    """Argument number to kind, e.g. {1: "d", 2: "@"}, or None when the numbering is broken.

    Without numbers the arguments count in order. With numbers (%2$@ … %1$@) the order may
    change, but every argument has to come exactly once.
    """
    found = [(m.group(1), m.group(2)) for m in PLACEHOLDER.finditer(text) if m.group(2) != "%"]
    if all(number is None for number, _ in found):
        return {i: kind for i, (_, kind) in enumerate(found, 1)}
    kinds = {}
    for number, kind in found:
        if number is None or int(number) in kinds:
            return None
        kinds[int(number)] = kind
    return kinds if sorted(kinds) == list(range(1, len(kinds) + 1)) else None


def same_placeholders(text, english):
    kinds = placeholders(text)
    return kinds is not None and kinds == placeholders(english)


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


def read_language_file(path):
    """(text, data, error); error says why the file cannot be used."""
    try:
        raw = path.read_text(encoding="utf-8")
        data = json.loads(raw)
    except ValueError as error:
        return None, None, f"is not valid JSON ({error})"
    if not (isinstance(data, dict) and isinstance(data.get("texts"), list)
            and all(isinstance(item, dict) for item in data["texts"])):
        return raw, None, "is not a translations file"
    return raw, data, None


def file_text(catalogs, item):
    """(catalog, key, english, translation, entry) of a text in a file; entry is None if it is gone."""
    name = item.get("catalog")
    english = item.get("english")
    key = item.get("key", english)
    entry = None
    if isinstance(name, str) and isinstance(key, str):
        entry = catalogs.get(name, {}).get("strings", {}).get(key)
        if entry is not None and entry.get("shouldTranslate") is False:
            entry = None
    return name, key, english, item.get("translation"), entry


def differing(catalogs, language, data):
    """Translations in a file that differ from the catalogs; writing the file would lose them."""
    found = []
    for item in data["texts"]:
        name, key, english, value, entry = file_text(catalogs, item)
        if entry is None or english != (unit(entry, "en") or key):
            continue
        old = unit(entry, language)
        if isinstance(value, str) and value.strip() and value != old:
            found.append((name, key, old, value, has_variations(entry, language)))
    return found


def listing(path, found):
    count = f"{len(found)} translation" + ("" if len(found) == 1 else "s")
    lines = [f"{path.relative_to(ROOT)} differs from the catalogs in {count}:"]
    for name, key, old, value, varied in found:
        catalog = "plural or device variations, edit it in Xcode" if varied else repr(old)
        lines += [f"  {name}: {key!r}", f"    catalog: {catalog}", f"    file:    {value!r}"]
    return lines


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


def export(discard):
    catalogs = load_catalogs()
    writes, broken, kept = [], [], []
    for language in languages(catalogs):
        path = FOLDER / f"{language}.json"
        text = language_file(catalogs, language)
        note = ""
        if path.exists():
            raw, data, error = read_language_file(path)
            if raw == text:
                continue
            found = [] if error else differing(catalogs, language, data)
            if error and not discard:
                print(f"{path.relative_to(ROOT)} {error}: correct it, or drop it with python3 tools/l10n.py export --discard")
                broken.append(language)
                continue
            if found and not discard:
                print("\n".join(listing(path, found)))
                kept.append(language)
                continue
            if error:
                note = " (replaced a file that was not valid)"
            elif found:
                note = f" (dropped {len(found)} differing translation{'' if len(found) == 1 else 's'})"
        writes.append((path, text, note))
    if broken or kept:
        print("nothing written")
        for language in kept:
            print(KEEP.format(language))
        if kept:
            print(DROP)
        sys.exit(1)
    for path, text, note in writes:
        write_atomic(path, text)
        print(f"wrote {path.relative_to(ROOT)}{note}")


def file_problems(catalogs, language):
    path = FOLDER / f"{language}.json"
    shown = path.relative_to(ROOT)
    if not path.exists():
        return [f"{shown} is missing: run python3 tools/l10n.py export"]
    raw, data, error = read_language_file(path)
    if raw == language_file(catalogs, language):
        return []
    if error:
        return [f"{shown} {error}: correct it, or make it again with python3 tools/l10n.py export --discard"]
    found = differing(catalogs, language, data)
    if not found:
        return [f"{shown} is out of date: run python3 tools/l10n.py export"]
    return listing(path, found) + ["  " + KEEP.format(language), "  " + DROP]


def check():
    catalogs = load_catalogs()
    problems = []
    langs = languages(catalogs)
    for language in langs:
        problems += file_problems(catalogs, language)
    for name, key, english, _, entry in texts(catalogs):
        numbered = placeholders(english) is not None
        if not numbered:
            problems.append(f"{name}: placeholders of the English text are numbered wrongly for {key!r}")
        for language in langs:
            if has_variations(entry, language):
                continue
            value = unit(entry, language)
            if not value:
                problems.append(f"{name}: {language} missing for {key!r}")
            elif numbered and not has_variations(entry, "en") and not same_placeholders(value, english):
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
    if not path.exists():
        sys.exit(f"{path}: no such file")
    _, data, error = read_language_file(path)
    if error:
        sys.exit(f"{path} {error}")
    language = data.get("language")
    catalogs = load_catalogs()
    if language not in languages(catalogs):
        sys.exit(f"{path}: language {language!r} is not in the catalogs")
    changed, skipped = set(), 0
    for item in data["texts"]:
        name, key, english, value, entry = file_text(catalogs, item)
        if entry is None:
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
        if has_variations(entry, language):
            print(f"skipped, has plural or device variations; edit it in Xcode: {name}: {key!r}")
            skipped += 1
            continue
        if not same_placeholders(value, current_english):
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
    if args in (["export"], ["export", "--discard"]):
        export(discard=args[1:] == ["--discard"])
    elif args == ["check"]:
        check()
    elif len(args) in (2, 3) and args[0] == "import" and args[2:] in ([], ["--apply"]):
        import_file(args[1], apply=args[2:] == ["--apply"])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
