#!/usr/bin/env python3
"""Make assets/emoji/emoji.tsv, the list behind the emoji picker.

    npm pack emojibase-data@18.0.0 && tar xzf emojibase-data-18.0.0.tgz
    tool/make_emoji_list.py package/en/data.json

Each line: group number, emoji, name and search words, skin tones.
"""
import json
import sys
from pathlib import Path

OUTPUT_FILE = Path(__file__).parent.parent / "assets/emoji/emoji.tsv"

# Loose skin tone squares and hair, which are parts and not emoji to send.
COMPONENT_GROUP = 2


def search_words(entry):
    """The emoji's name, then the other words people may look for."""
    words = [entry["label"]]
    for tag in entry.get("tags", []):
        if tag not in entry["label"]:
            words.append(tag)
    return " ".join(words).lower()


def skin_tones(entry):
    """The emoji in each of the five skin tones, or nothing."""
    tones = []
    for skin in entry.get("skins", []):
        # A list of tones is a pair of people in two different tones.
        if isinstance(skin["tone"], int):
            tones.append(skin["emoji"])
    return " ".join(tones)


def main():
    """Read emojibase's data file and write the list in emoji order."""
    entries = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    sendable = []
    for entry in entries:
        # Single flag letters have no group.
        if entry.get("group", COMPONENT_GROUP) != COMPONENT_GROUP:
            sendable.append(entry)
    sendable.sort(key=lambda entry: entry["order"])

    lines = []
    for entry in sendable:
        columns = [str(entry["group"]), entry["emoji"], search_words(entry), skin_tones(entry)]
        lines.append("\t".join(columns))
    OUTPUT_FILE.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"{len(lines)} emoji in {OUTPUT_FILE}")


if __name__ == "__main__":
    main()
