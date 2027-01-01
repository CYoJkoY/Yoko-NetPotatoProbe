import csv
import hashlib
import json
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parent.parent
LOCALES = ["en", "zh", "zh_TW", "fr", "de", "es", "it", "pt", "ru", "pl", "tr", "ja", "ko"]
CATALOG = ROOT / "translations" / "NetPotatoProbe.csv"


def check():
    with CATALOG.open(encoding="utf-8-sig", newline="") as source:
        rows = list(csv.reader(source))
    assert rows[0] == ["key", *LOCALES], "Expected one key column and thirteen ordered locales"
    keys = set()
    for number, row in enumerate(rows[1:], 2):
        assert len(row) == 14, f"Invalid column count on row {number}"
        assert re.fullmatch(r"NETP_[A-Z_]+", row[0]), f"Invalid key on row {number}"
        assert row[0] not in keys, f"Duplicate key: {row[0]}"
        keys.add(row[0])
        parameters = re.findall(r"%(?:s|d|f)", row[1])
        for locale, value in zip(LOCALES, row[1:]):
            assert value.strip(), f"Missing {locale} translation: {row[0]}"
            assert re.findall(r"%(?:s|d|f)", value) == parameters, f"Format mismatch: {row[0]} / {locale}"
    paths = [ROOT / "mod_main.gd"]
    for directory in ["extensions", "run", "session", "ui"]:
        paths.extend((ROOT / directory).rglob("*.gd"))
        paths.extend((ROOT / directory).rglob("*.tscn"))
    used = set()
    for path in paths:
        content = path.read_text(encoding="utf-8-sig")
        used.update(re.findall(r'"(NETP_[A-Z_]+)"', content))
        assert not re.search(r"[\u3400-\u9fff]", content), f"Inline translation: {path.relative_to(ROOT)}"
        assert not re.search(r'get_locale\(\).*\bbegins_with\(', content), f"Locale branch: {path.relative_to(ROOT)}"
        if path.parent.name == "ui" and path.suffix == ".gd":
            for line in content.splitlines():
                if line.lstrip().startswith("#") or re.search(r'^\s*(?:push_error|push_warning|print|ModLoaderLog\.\w+)\(', line):
                    continue
                for value in re.findall(r'"([^"\n]*)"', line):
                    assert not re.search(r"[A-Za-z]{2,}\s+[A-Za-z]{2,}", value), f"Inline UI prose: {path.relative_to(ROOT)}: {value}"
        if path.suffix == ".tscn":
            for value in re.findall(r'^(?:text|hint_tooltip|placeholder_text|window_title) = "([^"]*)"', content, re.M):
                assert not value or value in keys or not re.search("[A-Za-z]", value), f"Inline UI text: {value}"
    assert not used - keys, f"Missing translation keys: {sorted(used - keys)}"
    snapshot = json.loads((ROOT / "verification" / "translation_resources.json").read_text(encoding="utf-8"))
    expected = {"translations/NetPotatoProbe.csv"}
    expected.update(f"translations/NetPotatoProbe.{locale}.translation" for locale in LOCALES)
    assert set(snapshot) == expected, "Translation resource inventory differs"
    for relative, digest in snapshot.items():
        assert hashlib.sha256((ROOT / relative).read_bytes()).hexdigest() == digest, f"Rebuild translations: {relative}"
    print(f"NetPotatoProbe: {len(keys)} keys / thirteen complete locales / runtime keys / resource hashes passed")


if __name__ == "__main__":
    check()
