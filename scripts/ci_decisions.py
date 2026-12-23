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
PREFIX = "verified-tree-"
DOCS_ONLY = re.compile(r"docs/.+|[^/]+\.md")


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
    results = [job["conclusion"] for job in jobs if job["name"] == JOB]
    if results != ["success"]:
        return "quality job was not approved"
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
    """True only for a PR whose files are all under docs/ or root Markdown."""
    return (
        event == "pull_request"
        and bool(changed)
        and all(DOCS_ONLY.fullmatch(path) for path in changed)
    )


def changed_files():
    # The PR checkout is the merge commit; its first parent is the base.
    output = _run("git", "diff", "--name-only", "--no-renames", "-z", "HEAD^1", "HEAD")
    return [path for path in output.split("\0") if path]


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
            value = docs_only(event, changed_files() if event == "pull_request" else [])
        except (OSError, subprocess.SubprocessError):
            value = False
    line = f"{command.replace('-', '_')}={str(value).lower()}\n"
    sys.stdout.write(line)
    if output := os.environ.get("GITHUB_OUTPUT"):
        with open(output, "a", encoding="utf-8") as stream:
            stream.write(line)


if __name__ == "__main__":
    main()
