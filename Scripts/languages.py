#!/usr/bin/env python3
"""Checks the translations in App/Languages and packs them for the app (docs/adr/0013).

  languages.py todo CODE          prints the texts that CODE lacks, ready to fill in
  languages.py check              looks for mistakes in all languages; CI runs it
  languages.py pack RESOURCES     writes the packed languages into the app's Resources folder
  languages.py size               says how large each language is, packed and as ordinary tables
"""
# JSON is the format of the catalogs and the translations.
import json
# LZMA packs them; macOS can read it.
import lzma
# Property lists are what macOS looks texts up in.
import plistlib
# Regular expressions find placeholders.
import re
# Arguments and exit codes.
import sys
# Folders and files.
from pathlib import Path

# The repository.
ROOT = Path(__file__).resolve().parent.parent
# The translations, one file per language.
LANGUAGES = ROOT / "App/Languages"
# A placeholder: %@, %lld, %.1f, %2$@ or %%. A space isn't part of one, or "80% up" would hold a number.
PLACEHOLDER = re.compile(r"%(?:(\d+)\$)?([-+0#]*\d*(?:\.\d+)?)(@|lld|llu|ld|lf|d|u|f|%)")
# Key combinations in a sentence, like ⌃⌥⌘K.
KEYS = re.compile(r"[⌃⌥⇧⌘⎋]+[A-Z0-9+−]|[⌃⌥⇧⌘⎋]{2,}")
# The languages that are read from the right.
FROM_THE_RIGHT = {"ar", "ckb", "dv", "fa", "he", "ps", "sd", "ug", "ur", "yi"}
# A text about a password with its translation on the same line: tools that look for secrets take it for one.
LIKE_A_SECRET = re.compile(r"""(?i)((?:password|passwd|secret|api[_-]?key)["']?\s*[:=])\s*(?=["'])""")
# The plural forms that a language can have.
FORMS = {"zero", "one", "two", "few", "many", "other"}


def read(path):
    """Reads a JSON file."""
    # Always UTF-8.
    return json.loads(path.read_text(encoding="utf-8"))


def catalogs():
    """The English texts: {module: {text: comment}}; "App" is the app itself."""
    # The app's own few texts, and one catalog per module.
    paths = [ROOT / "App/Resources/Localizable.xcstrings"]
    # In a fixed order.
    paths += sorted((ROOT / "Packages").glob("*/Sources/*/Resources/Localizable.xcstrings"))
    # Collected.
    found = {}
    for path in paths:
        # The app's catalog isn't in a module.
        module = "App" if "Sources" not in path.parts else path.parts[-3]
        # Texts that are gone from the code, or that nobody should translate, don't count.
        found[module] = {
            key: entry.get("comment", "")
            for key, entry in read(path)["strings"].items()
            if entry.get("extractionState") != "stale" and entry.get("shouldTranslate", True) and key.strip()
        }
    return found


def reasons():
    """Why the app asks for each permission: {Info.plist key: English text}."""
    # Most of them are build settings.
    text = (ROOT / "project.yml").read_text(encoding="utf-8")
    # Every purpose, with its text in quotes.
    found = dict(re.findall(r'INFOPLIST_KEY_(NS\w+UsageDescription): "(.*)"', text))
    # The rest are in the property list.
    plist = plistlib.loads((ROOT / "App/Info.plist").read_bytes())
    # Only purposes.
    found.update({key: value for key, value in plist.items() if key.endswith("UsageDescription")})
    return found


def placeholders(text):
    """The kinds of a text's arguments, by position: {1: "@", 2: "lld"}."""
    # Those without a number count up.
    found, position = {}, 0
    for number, _, kind in PLACEHOLDER.findall(text):
        # A percent sign.
        if kind == "%":
            continue
        # The next one, unless it says which.
        position += 0 if number else 1
        # Only the kind matters: a wrong one would crash.
        found[int(number) if number else position] = kind
    return found


def variants(value):
    """All forms of a translation: one, or one per plural form."""
    # A plain text, or every form of a plural.
    return [value] if isinstance(value, str) else [value[form] for form in FORMS & value.keys()]


def problems(key, value):
    """What's wrong with one translation."""
    # A plural needs the form that every language has.
    if not isinstance(value, str) and "other" not in value:
        return ["has no form “other”"]
    # The arguments of the English text.
    expected = placeholders(key)
    found = []
    for text in variants(value):
        # An empty text would leave a hole.
        if not text.strip():
            found.append("is empty")
        # A plural form may leave out its number ("one song"), but nothing may be new or of another kind.
        actual = placeholders(text)
        if actual != expected and (isinstance(value, str) or not actual.items() <= expected.items()):
            found.append(f"has the placeholders {actual} instead of {expected}")
    return found


def keep_keys(value):
    """Keeps key combinations in their order: in a sentence that's read from the right, ⌘K would become K⌘."""
    # Two invisible marks around them say that this part is read from the left.
    if isinstance(value, str):
        return KEYS.sub("\u2066\\g<0>\u2069", value)
    # A whole table, or the forms of a plural; the position of a plural's number stays a number.
    return {key: keep_keys(inner) if isinstance(inner, (str, dict)) else inner for key, inner in value.items()}


def languages():
    """The translations: {code: file}."""
    # One file each.
    found = {path.stem: read(path) for path in sorted(LANGUAGES.glob("*.json"))}
    for code, language in found.items():
        # "ar-EG" is read like "ar".
        if code.split("-")[0] in FROM_THE_RIGHT:
            # Everything that people read; the keys are the English texts, which stay as they are.
            language.update({part: keep_keys(language[part]) for part in ("texts", "modules") if part in language})
    return found


def translated(language, module, key):
    """A text's translation in a module, or None."""
    # The module's own meaning, or everybody's.
    return language.get("modules", {}).get(module, {}).get(key, language["texts"].get(key))


def todo(code):
    """Prints what a language lacks."""
    path = LANGUAGES / f"{code}.json"
    # A new language starts empty.
    language = read(path) if path.exists() else {"texts": {}, "infoPlist": {}}
    # Each English text once, with an empty translation.
    texts = {key: "" for module, keys in catalogs().items() for key in keys if translated(language, module, key) is None}
    # The purposes, with the English text as a start.
    plist = {key: text for key, text in reasons().items() if key not in language.get("infoPlist", {})}
    lines = json.dumps({"infoPlist": plist, "texts": dict(sorted(texts.items()))}, ensure_ascii=False, indent=2)
    # A translation that could look like a secret gets a line of its own.
    print(LIKE_A_SECRET.sub(r"\1\n      ", lines))


def check():
    """Looks for mistakes in all languages."""
    english = catalogs()
    # Every text, wherever it's used.
    everything = {key for keys in english.values() for key in keys}
    failed = False
    for code, language in languages().items():
        found = []
        # Where a translation can be.
        places = {"texts": language["texts"], **{f"modules/{m}": t for m, t in language.get("modules", {}).items()}}
        for place, texts in places.items():
            # A module that doesn't exist.
            if place != "texts" and place.split("/")[1] not in english:
                found.append(f"{place}: there's no such module")
                continue
            # The texts that make sense there.
            known = everything if place == "texts" else english[place.split("/")[1]].keys()
            for key, value in texts.items():
                # The English text changed or is gone.
                if key not in known:
                    found.append(f"{place}: “{key}” isn't in the app any more")
                found += [f"{place}: “{key}” {problem}" for problem in problems(key, value)]
        # Purposes that macOS doesn't know.
        found += [f"infoPlist: {key} isn't used" for key in language.get("infoPlist", {}).keys() - reasons().keys()]
        # Nothing that looks like a password in the source, line by line as such tools read it.
        for number, line in enumerate((LANGUAGES / f"{code}.json").read_text(encoding="utf-8").splitlines(), 1):
            if LIKE_A_SECRET.search(line):
                found.append(f"line {number}: put the translation on a line of its own, it looks like a password")
        if language.get("origin") not in ("machine", "people"):
            found.append("“origin” must be “machine” or “people”")
        # Said for each language.
        print(f"{code}: {share(language, english):.1%} translated, {len(found)} mistakes")
        for line in found:
            print(f"  {line}")
        failed = failed or bool(found)
    return 1 if failed else 0


def share(language, english):
    """How much of the app is translated, from 0 to 1."""
    # Each text in each module.
    pairs = [(module, key) for module, keys in english.items() for key in keys]
    return sum(translated(language, module, key) is not None for module, key in pairs) / max(1, len(pairs))


def compress(value):
    """Packs a value; the same value always gives the same bytes."""
    data = json.dumps(value, ensure_ascii=False, separators=(",", ":"), sort_keys=True).encode()
    # The strongest setting: it's packed once and unpacked quickly.
    return lzma.compress(data, format=lzma.FORMAT_XZ, check=lzma.CHECK_CRC32, preset=9 | lzma.PRESET_EXTREME)


def packed(language, keys):
    """A language in its compact form: the translations in the order of the English texts."""
    return compress({"texts": [language["texts"].get(key, 0) for key in keys], "modules": language.get("modules", {})})


def native(texts):
    """The app's own texts as an ordinary table; they have no plurals."""
    return plistlib.dumps({key: value for key, value in texts.items() if isinstance(value, str)}, fmt=plistlib.FMT_BINARY)


def pack(resources):
    """Writes everything into the app."""
    found, english = languages(), catalogs()
    folder = resources / "Languages"
    folder.mkdir(parents=True, exist_ok=True)
    # Whatever was there from a language that's gone.
    for old in folder.iterdir():
        old.unlink()
    # The English texts that anybody translated, once for all languages.
    keys = sorted({key for language in found.values() for key in language["texts"]})
    (folder / "keys.pack").write_bytes(compress(keys))
    # What the settings show about each language.
    index = {}
    for code, language in found.items():
        (folder / f"{code}.pack").write_bytes(packed(language, keys))
        index[code] = {"machine": language["origin"] == "machine", "share": round(share(language, english), 3)}
    (folder / "index.json").write_text(json.dumps(index, sort_keys=True), encoding="utf-8")
    # The folders that tell macOS which languages there are, with what macOS itself shows.
    for code, language in {"en": {"texts": {}, "infoPlist": reasons()}, **found}.items():
        own = resources / f"{code}.lproj"
        own.mkdir(exist_ok=True)
        (own / "InfoPlist.strings").write_bytes(native(language.get("infoPlist", {})))
        # The app's own texts; the modules' are in the pack.
        texts = {key: translated(language, "App", key) for key in english["App"]}
        # English is in the code already.
        if code != "en":
            (own / "Localizable.strings").write_bytes(native({k: v for k, v in texts.items() if v is not None}))


def size():
    """Says how large the languages are."""
    found, english = languages(), catalogs()
    keys = sorted({key for language in found.values() for key in language["texts"]})
    print(f"English texts: {len(keys)}, {len(compress(keys)) / 1000:.1f} kB packed")
    for code, language in found.items():
        # What String Catalogs would become: one table per module, each with its English texts.
        tables = blocks = 0
        for module, texts in english.items():
            table = {key: translated(language, module, key) for key in texts}
            table = {key: value for key, value in table.items() if isinstance(value, str)}
            # A module without texts has no table.
            length = len(native(table)) if table else 0
            tables += length
            # Files take whole blocks on disk.
            blocks += -(-length // 4096) * 4096
        # Side by side.
        print(
            f"{code}: {len(packed(language, keys)) / 1000:.1f} kB packed; "
            f"as ordinary tables {tables / 1000:.0f} kB, {blocks / 1000:.0f} kB on disk"
        )


def main():
    """Runs a command."""
    # The command and what comes after it.
    command, rest = (sys.argv[1] if len(sys.argv) > 1 else ""), sys.argv[2:]
    if command == "todo" and len(rest) == 1:
        todo(rest[0])
    elif command == "check" and not rest:
        return check()
    elif command == "pack" and len(rest) == 1:
        pack(Path(rest[0]))
    elif command == "size" and not rest:
        size()
    else:
        # How it's used.
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
