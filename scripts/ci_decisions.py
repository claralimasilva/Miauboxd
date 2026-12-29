"""Decide which CI validations can be reused or skipped.

Every doubt (missing proof, API error, unexpected data) means "run everything".
"""

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import quote

WORKFLOW = ".github/workflows/quality-checks.yml"
JOB = "quality"
PREFIX = "verified-tree-full-"
# Only ordinary Markdown documentation, not arbitrary contents of docs/.
# Root files other than README may affect releases or tooling.
DOCS_ONLY = re.compile(r"docs/(?:[A-Za-z0-9][A-Za-z0-9_.-]*/)*[A-Za-z0-9][A-Za-z0-9_.-]*\.md")
NON_DOC_DIRECTORIES = {
    "assets", "config", "configs", "fixtures", "scripts", "sql", "test", "tests", "tools",
}
FULL_PROOF_STEPS = {
    "Verify Dart formatting",
    "Analyze Flutter",
    "Test Flutter with coverage",
    "Test CI scripts",
    "Record resolved dependencies",
    "Record the approved content",
}


def _run(*command, env=None):
    return subprocess.run(
        command, check=True, capture_output=True, text=True, env=env, timeout=60
    ).stdout


def content_hash():
    """Git tree of the tracked files as they are now, plus the resolved lock.

    Call it right after `flutter pub get`: the lock is not versioned, so equal
    sources alone would not prove that the same dependencies were tested.
    """
    if not Path("pubspec.lock").is_file():
        raise RuntimeError("pubspec.lock is missing; run flutter pub get first")
    with tempfile.TemporaryDirectory() as directory:
        env = {**os.environ, "GIT_INDEX_FILE": str(Path(directory) / "index")}
        _run("git", "read-tree", "HEAD", env=env)
        _run("git", "add", "--update", env=env)
        _run("git", "add", "--force", "pubspec.lock", env=env)
        return _run("git", "write-tree", env=env).strip()


def github_api(path):
    return json.loads(_run("gh", "api", path))


def merged_into_head(sha):
    result = subprocess.run(
        ["git", "merge-base", "--is-ancestor", sha, "HEAD"],
        capture_output=True,
        timeout=60,
    )
    return result.returncode == 0


def _proves(run, jobs, repository):
    if run["path"] != WORKFLOW:
        return "another workflow"
    if run["event"] not in ("pull_request", "workflow_dispatch"):
        return "unexpected event"
    if {
        run["repository"]["full_name"],
        run["head_repository"]["full_name"],
    } != {repository}:
        return "another repository or fork"
    passed = [job for job in jobs if job["name"] == JOB]
    if len(passed) != 1 or passed[0]["conclusion"] != "success":
        return "quality job was not approved"
    # A green documentation-only job is not evidence of tested app code.
    steps = passed[0].get("steps", [])
    for name in FULL_PROOF_STEPS:
        if [step["conclusion"] for step in steps if step["name"] == name] != ["success"]:
            return "full quality validation was not proved"
    return None


def verified_run(name, repository, api=github_api, merged=merged_into_head):
    """Return the run that approved this exact content, or None."""
    base = f"repos/{repository}/actions"
    found = api(f"{base}/artifacts?name={quote(name)}&per_page=100")["artifacts"]
    for artifact in found:
        if artifact["name"] != name or artifact["expired"] is not False:
            continue
        run_id = int(artifact["workflow_run"]["id"])
        run = api(f"{base}/runs/{run_id}")
        jobs = api(f"{base}/runs/{run_id}/jobs?filter=latest&per_page=100")["jobs"]
        problem = _proves(run, jobs, repository)
        # The run used the workflow of its own branch: trust it only if that
        # commit is part of the history being released.
        if problem is None and not merged(run["head_sha"]):
            problem = "commit is not part of this history"
        if problem is None:
            return run_id
        print(f"Run {run_id} ignored: {problem}.")
    return None


def can_reuse(event, repository, find=verified_run, compute=content_hash):
    if event != "push":
        print("Manual run: validating everything.")
        return False
    try:
        name = PREFIX + compute()
        run_id = find(name, repository)
    except Exception as error:  # Any failure falls back to the full validation.
        print(f"::warning::Could not check earlier results ({type(error).__name__}).")
        return False
    if run_id is None:
        print(f"No approved run for {name}: validating everything.")
        return False
    print(f"::notice::{name} was approved in run {run_id}; not repeating its checks.")
    return True


def docs_only(event, changed):
    """True only for nonempty PR changes to ordinary documentation paths."""
    return event == "pull_request" and bool(changed) and all(
        path == "README.md"
        or (
            DOCS_ONLY.fullmatch(path)
            and not NON_DOC_DIRECTORIES.intersection(
                part.lower() for part in path.split("/")[:-1]
            )
        )
        for path in changed
    )


def changed_files(base_sha, head_sha, merge_sha):
    """Classify the exact synthesized PR merge, including both sides of renames."""
    expected = (merge_sha, base_sha, head_sha)
    if not all(re.fullmatch(r"[0-9a-f]{40}", sha or "") for sha in expected):
        raise ValueError("Missing or invalid PR commit identity")
    parents = _run("git", "rev-list", "--parents", "-n", "1", "HEAD").split()
    if tuple(parents) != expected:
        raise ValueError("Checkout is not the expected PR merge")
    output = _run(
        "git", "diff", "--raw", "--no-renames", "-z", base_sha, merge_sha, "--"
    )
    if not output:
        return []
    if not output.endswith("\0"):
        raise ValueError("Incomplete diff")
    fields = output[:-1].split("\0")
    if len(fields) % 2:
        raise ValueError("Unexpected diff record")
    changed = []
    modes = {
        "A": (":000000", "100644"),
        "D": (":100644", "000000"),
        "M": (":100644", "100644"),
    }
    for header, path in zip(fields[::2], fields[1::2]):
        parts = header.split()
        if len(parts) != 5 or tuple(parts[:2]) != modes.get(parts[4]):
            # Reject symlinks, executable files, submodules, type changes and
            # every unexpected Git status rather than treating them as docs.
            raise ValueError("Not an ordinary documentation file change")
        changed.append(path)
    return changed


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("name", "reuse", "docs-only"))
    command = parser.parse_args(argv).command
    event = os.environ.get("GITHUB_EVENT_NAME", "")
    if command == "name":
        value = PREFIX + content_hash()
    elif command == "reuse":
        value = can_reuse(event, os.environ.get("GITHUB_REPOSITORY", ""))
    else:
        try:
            value = docs_only(
                event,
                changed_files(
                    os.environ.get("PR_BASE_SHA"),
                    os.environ.get("PR_HEAD_SHA"),
                    os.environ.get("GITHUB_SHA"),
                ) if event == "pull_request" else [],
            )
        except (OSError, ValueError, subprocess.SubprocessError):
            value = False
    line = f"{command.replace('-', '_')}={str(value).lower()}\n"
    sys.stdout.write(line)
    if output := os.environ.get("GITHUB_OUTPUT"):
        with open(output, "a", encoding="utf-8") as stream:
            stream.write(line)


if __name__ == "__main__":
    main()
