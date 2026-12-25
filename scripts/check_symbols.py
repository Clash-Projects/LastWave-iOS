"""Finds SF Symbols in the Swift files that the oldest supported iOS lacks: they would show as nothing, without an error."""
import pathlib
import plistlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
LIST = "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist"
# Only shown where `LyricsTranslation.isSupported`.
GUARDED = {"translate"}


def version(text):
    return [int(part) for part in text.split(".")]


oldest = version(re.search(r'deploymentTarget:\s+iOS: "(.+?)"', (ROOT / "project.yml").read_text())[1])
known = plistlib.loads(pathlib.Path(LIST).read_bytes())
since = {name: known["year_to_release"][year]["iOS"] for name, year in known["symbols"].items()}
missing = {
    name: (since[name], path.name)
    for folder in ("LastWave", "LastWaveWidgets") for path in (ROOT / folder).rglob("*.swift")
    for name in re.findall(r'"([a-z0-9.]+)"', path.read_text()) if name in since and version(since[name]) > oldest
}
print(f"{len(since)} symbols known, newer than iOS {'.'.join(map(str, oldest))}: {missing or 'none'}")
sys.exit(bool(missing.keys() - GUARDED))
