"""Print only changelog bullets added since the previous published tag."""
import difflib
import re
import subprocess
import sys
from pathlib import Path


def new_notes(previous, current):
    before = previous.splitlines()
    after = current.splitlines()
    notes = []
    for opcode, _, _, start, end in difflib.SequenceMatcher(
        None, before, after, autojunk=False
    ).get_opcodes():
        if opcode in ("insert", "replace"):
            for line in after[start:end]:
                if line.startswith("- ") and line not in notes:
                    notes.append(line)
    return notes


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def render_notes(tag, notes):
    title = f"## Novidades da versão {tag.removeprefix('v')}"
    if not notes:
        return f"{title}\n\nAs notas desta versão não foram publicadas."
    return f"{title}\n\n" + "\n".join(notes)


def main():
    current_tag = sys.argv[1]
    current = Path("CHANGELOG.md").read_text(encoding="utf-8")
    tags = git("tag", "--merged", "HEAD", "--sort=-version:refname").splitlines()
    previous = next(
        (tag for tag in tags if tag != current_tag and re.fullmatch(r"v1\.0\.\d+", tag)),
        None,
    )
    notes = new_notes(git("show", f"{previous}:CHANGELOG.md"), current) if previous else []
    print(render_notes(current_tag, notes))


if __name__ == "__main__":
    main()
