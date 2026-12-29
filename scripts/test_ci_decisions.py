import contextlib
import io
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import ci_decisions
from ci_decisions import can_reuse, content_hash, docs_only, verified_run

REPOSITORY = "exemplo/app"
NAME = "verified-tree-full-abc"
ROOT = Path(__file__).resolve().parent.parent
WORKFLOWS = ROOT / ".github" / "workflows"


def artifact(**changes):
    return {"name": NAME, "expired": False, "workflow_run": {"id": 7}, **changes}


def run(**changes):
    return {
        "path": ".github/workflows/quality-checks.yml",
        "event": "pull_request",
        "head_sha": "f00",
        "repository": {"full_name": REPOSITORY},
        "head_repository": {"full_name": REPOSITORY},
        **changes,
    }


def quiet(function, *args, **kwargs):
    with contextlib.redirect_stdout(io.StringIO()):
        return function(*args, **kwargs)


class VerifiedRunTest(unittest.TestCase):
    def find(self, artifacts=None, details=None, jobs=None, merged=True):
        def api(path):
            if "/artifacts?" in path:
                self.assertIn(f"name={NAME}&", path)
                return {"artifacts": [artifact()] if artifacts is None else artifacts}
            if "/jobs?" in path:
                return {
                    "jobs": jobs
                    if jobs is not None
                    else [{
                        "name": "quality",
                        "conclusion": "success",
                        "steps": [
                            {"name": name, "conclusion": "success"}
                            for name in ci_decisions.FULL_PROOF_STEPS
                        ],
                    }]
                }
            self.assertTrue(path.endswith("/runs/7"))
            return details or run()

        return quiet(verified_run, NAME, REPOSITORY, api, lambda sha: merged)

    def test_accepts_the_same_content_approved_in_this_repository(self):
        self.assertEqual(self.find(), 7)

    def test_rejects_missing_expired_or_renamed_proof(self):
        self.assertIsNone(self.find(artifacts=[]))
        self.assertIsNone(self.find(artifacts=[artifact(expired=True)]))
        self.assertIsNone(self.find(artifacts=[artifact(name=NAME + "d")]))

    def test_rejects_forks_other_workflows_and_events(self):
        fork = {"full_name": "outra-pessoa/app"}
        for details in (
            run(head_repository=fork),
            run(repository=fork),
            run(path=".github/workflows/other.yml"),
            run(event="pull_request_target"),
        ):
            self.assertIsNone(self.find(details=details), details)

    def test_rejects_quality_job_that_was_not_approved(self):
        for conclusion in ("failure", "cancelled", "skipped", None):
            jobs = [{"name": "quality", "conclusion": conclusion}]
            self.assertIsNone(self.find(jobs=jobs), conclusion)
        self.assertIsNone(self.find(jobs=[]))
        self.assertIsNone(self.find(jobs=[{"name": "web", "conclusion": "success"}]))

    def test_rejects_green_docs_only_jobs_even_with_artifact(self):
        for steps in (
            [],
            [{"name": "Documentation-only validation", "conclusion": "success"}],
            [
                {"name": name, "conclusion": "success" if name != "Analyze Flutter" else "skipped"}
                for name in ci_decisions.FULL_PROOF_STEPS
            ],
        ):
            self.assertIsNone(self.find(jobs=[{
                "name": "quality", "conclusion": "success", "steps": steps,
            }]))

    def test_rejects_commit_outside_the_released_history(self):
        self.assertIsNone(self.find(merged=False))


class CanReuseTest(unittest.TestCase):
    def reuse(self, event="push", **changes):
        options = {"find": lambda name, repository: 7, "compute": lambda: "abc"}
        return quiet(can_reuse, event, REPOSITORY, **{**options, **changes})

    def test_reuses_only_on_push_with_proof(self):
        self.assertTrue(self.reuse())
        self.assertFalse(self.reuse("workflow_dispatch"))
        self.assertFalse(self.reuse(find=lambda name, repository: None))

    def test_any_error_validates_everything(self):
        def fail(*_):
            raise subprocess.CalledProcessError(1, "gh")

        self.assertFalse(self.reuse(find=fail))
        self.assertFalse(self.reuse(compute=fail))
        broken = mock.Mock(return_value={"message": "Not Found"})
        self.assertFalse(
            self.reuse(find=lambda name, repo: verified_run(name, repo, broken))
        )


class RepositoryTest(unittest.TestCase):
    """Real git repositories, isolated from the user's configuration."""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name) / "repo"
        self.root.mkdir()
        clean = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        clean |= {"GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"}
        for role in ("AUTHOR", "COMMITTER"):
            clean[f"GIT_{role}_NAME"] = "Teste"
            clean[f"GIT_{role}_EMAIL"] = "teste@example.invalid"
        patch = mock.patch.dict(os.environ, clean, clear=True)
        patch.start()
        self.addCleanup(patch.stop)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(self.root)
        self.git("init", "--quiet", "--initial-branch=main")

    def git(self, *command):
        return subprocess.run(
            ("git", *command), check=True, capture_output=True, text=True
        ).stdout

    def write(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")

    def commit(self, message="commit"):
        self.git("add", "--all")
        self.git("commit", "--quiet", "-m", message)


class ContentHashTest(RepositoryTest):
    def test_follows_sources_and_resolved_dependencies_only(self):
        self.write("lib/a.dart", "a")
        self.commit()
        with self.assertRaises(RuntimeError):
            content_hash()
        self.write("pubspec.lock", "1")
        original = content_hash()
        self.git("commit", "--quiet", "--allow-empty", "-m", "other commit")
        self.write("build/output.txt", "generated")
        self.assertEqual(content_hash(), original)
        self.assertEqual(self.git("diff", "--cached", "--name-only"), "")

        self.write("pubspec.lock", "2")
        self.assertNotEqual(content_hash(), original)
        self.write("pubspec.lock", "1")
        self.write("lib/a.dart", "b")
        self.assertNotEqual(content_hash(), original)

    def test_merged_into_head_uses_real_history(self):
        self.write("a", "a")
        self.commit()
        self.git("switch", "--quiet", "-c", "outside")
        self.write("b", "b")
        self.commit()
        outside = self.git("rev-parse", "HEAD").strip()
        self.git("switch", "--quiet", "main")
        self.assertFalse(ci_decisions.merged_into_head(outside))
        self.assertFalse(ci_decisions.merged_into_head("0" * 40))
        self.git("merge", "--quiet", "--no-ff", "-m", "merge", "outside")
        self.assertTrue(ci_decisions.merged_into_head(outside))
        base = self.git("rev-parse", "HEAD^1").strip()
        merge = self.git("rev-parse", "HEAD").strip()
        self.assertEqual(ci_decisions.changed_files(base, outside, merge), ["b"])


class DocsOnlyTest(unittest.TestCase):
    def test_only_plain_docs_and_readme_in_a_pull_request(self):
        docs = ["docs/ci.md", "docs/batch-57/README.md", "README.md"]
        self.assertTrue(docs_only("pull_request", docs))
        self.assertFalse(docs_only("workflow_dispatch", docs))
        self.assertFalse(docs_only("pull_request", []))
        for path in (
            "lib/a.dart", "assets/a.md", "web/docs/a.js", "docs", "a.md\n",
            "CHANGELOG.md", "AGENTS.md", "unknown.md", "docs/batch-57/a.sql",
            "docs/example.py", "docs/assets/a.md", "docs/config/a.md",
            "docs/scripts/a.md", "docs/fixtures/a.md", "docs/.hidden/a.md",
            "docs/pic.png", "docs/a.yaml", "docs/a.json", "docs/a.md\n",
        ):
            self.assertFalse(docs_only("pull_request", [*docs, path]), path)


class DocsOnlyGitTest(RepositoryTest):
    """Exercise the classifier against Git's real merge checkout."""
    def setUp(self):
        super().setUp()
        self.write("README.md", "original\n")
        self.write("lib/a.dart", "code\n")
        self.write("docs/guide.md", "guide\n")
        self.commit()
        self.base = self.git("rev-parse", "HEAD").strip()
        self.git("switch", "--quiet", "-c", "pr")

    def merge(self):
        self.commit()
        head = self.git("rev-parse", "HEAD").strip()
        self.git("switch", "--quiet", "main")
        self.git("merge", "--quiet", "--no-ff", "-m", "PR merge", "pr")
        merge = self.git("rev-parse", "HEAD").strip()
        return head, merge

    def classify(self, head, merge, **options):
        env = {
            **os.environ,
            "GITHUB_EVENT_NAME": "pull_request",
            "PR_BASE_SHA": self.base,
            "PR_HEAD_SHA": head,
            "GITHUB_SHA": merge,
            **options,
        }
        output = self.root / "output"
        env["GITHUB_OUTPUT"] = str(output)
        result = subprocess.run(
            ["python3", str(ROOT / "scripts" / "ci_decisions.py"), "docs-only"],
            env=env, check=True, capture_output=True, text=True,
        )
        self.assertEqual(output.read_text(), result.stdout)
        output.unlink()
        return result.stdout

    def test_exact_merge_only_and_markdown_rename(self):
        self.git("mv", "docs/guide.md", "docs/new-guide.md")
        self.write("README.md", "new\n")
        head, merge = self.merge()
        self.assertEqual(self.classify(head, merge), "docs_only=true\n")
        for options in (
            {"PR_BASE_SHA": "0" * 40},
            {"PR_HEAD_SHA": ""},
            {"GITHUB_SHA": head},
            {"GITHUB_EVENT_NAME": "workflow_dispatch"},
        ):
            self.assertEqual(self.classify(head, merge, **options), "docs_only=false\n")

    def test_checkout_depth_two_still_verifies_both_parents(self):
        self.write("docs/new.md", "new doc")
        head, merge = self.merge()
        shallow = self.root.parent / "shallow"
        self.git("clone", "--quiet", "--depth", "2", self.root.as_uri(), str(shallow))
        os.chdir(shallow)
        self.assertEqual(self.classify(head, merge), "docs_only=true\n")

    def test_mixed_code_and_markdown_is_not_docs(self):
        self.write("docs/new.md", "new doc")
        self.write("lib/a.dart", "new code")
        head, merge = self.merge()
        self.assertEqual(self.classify(head, merge), "docs_only=false\n")

    def test_rename_code_to_markdown_is_not_docs(self):
        self.git("mv", "lib/a.dart", "docs/source.md")
        head, merge = self.merge()
        self.assertEqual(self.classify(head, merge), "docs_only=false\n")

    def test_sql_under_docs_is_not_docs(self):
        self.write("docs/candidate.sql", "select 1;")
        head, merge = self.merge()
        self.assertEqual(self.classify(head, merge), "docs_only=false\n")

    def test_executable_markdown_is_not_docs(self):
        (self.root / "docs/guide.md").chmod(0o755)
        head, merge = self.merge()
        self.assertEqual(self.classify(head, merge), "docs_only=false\n")

    def test_symlink_markdown_is_not_docs(self):
        (self.root / "docs/linked.md").symlink_to("../lib/a.dart")
        head, merge = self.merge()
        self.assertEqual(self.classify(head, merge), "docs_only=false\n")


class WorkflowTest(unittest.TestCase):
    def setUp(self):
        self.quality = (WORKFLOWS / "quality-checks.yml").read_text(encoding="utf-8")
        self.release = (WORKFLOWS / "release.yml").read_text(encoding="utf-8")

    def test_release_reuses_only_checks_that_quality_runs(self):
        steps = self.release.split("\n      - ")
        reused = [
            re.search(r"\brun: .+", step).group()
            for step in steps
            if "if: steps.approved.outputs.reuse != 'true'" in step
        ]
        self.assertEqual(
            reused,
            [
                "run: dart format --output=none --set-exit-if-changed lib test",
                "run: flutter analyze",
                "run: flutter test",
                "run: python3 -m unittest discover -s scripts -p 'test_*.py'",
            ],
        )
        quality = self.quality.split("\n  quality:\n")[1].split("\n  android:\n")[0]
        for command in reused:
            self.assertIn(command, quality)

    def test_only_full_quality_can_certify_release(self):
        quality = self.quality.split("\n  quality:\n")[1].split("\n  android:\n")[0]
        for step in ci_decisions.FULL_PROOF_STEPS:
            block = quality.split("- name: " + step + "\n")[1].split("\n      - ")[0]
            self.assertIn("needs.scope.outputs.docs_only != 'true'", block)
        self.assertIn("needs.scope.outputs.docs_only != 'true' && steps.content.outputs.name != ''", quality)

    def test_release_ignores_only_the_exact_new_ci_paths(self):
        ignore = self.release.split("    paths-ignore:\n")[1].split("  workflow_dispatch:")[0]
        paths = set(re.findall(r"^      - '([^']+)'$", ignore, re.MULTILINE))
        self.assertEqual(paths, {
            "**/*.md", "docs/**", ".github/workflows/screenshots.yml",
            ".github/workflows/quality-checks.yml", "scripts/ci_decisions.py",
            "scripts/test_ci_decisions.py",
        })
        self.assertNotIn(".github/workflows/release.yml", paths)
        self.assertIn("python3 scripts/ci_decisions.py reuse", self.release)
        self.assertIn("Build signed APK", self.release)
        self.assertIn("python3 scripts/verify-notification-audio.py miauboxd.apk", self.release)

    def test_both_workflows_use_the_same_flutter(self):
        versions = re.findall(
            r"flutter-version: '([^']+)'", self.quality + self.release
        )
        self.assertEqual(len(set(versions)), 1, versions)

    def test_corrected_commit_is_never_reported_as_approved(self):
        job = self.quality.split("\n  format:\n")[1].split("\n  quality:\n")[0]
        self.assertIn("cancel-in-progress: true", self.quality)
        self.assertLess(job.index("git push"), job.index("pushed=true"))
        wait = job.split("if: steps.commit.outputs.pushed == 'true'")[1]
        self.assertTrue(wait.rstrip().endswith("exit 1"))
        self.assertRegex(job, r'if \[\[ -z "\$GH_TOKEN" \]\]; then\n.*::error::.*\n\s+exit 1')


class PreCommitTest(RepositoryTest):
    def setUp(self):
        super().setUp()
        tools = self.root.parent / "tools"
        tools.mkdir()
        fake = tools / "dart"
        fake.write_text(
            '#!/bin/sh\nshift\nfor f in "$@"; do echo formatted > "$f"; done\n',
            encoding="utf-8",
        )
        fake.chmod(0o755)
        os.environ["PATH"] = f"{tools}{os.pathsep}{os.environ['PATH']}"
        self.write(".gitignore", ".dart_tool/\n")
        self.write("lib/base.dart", "base\n")
        self.commit()
        self.git("config", "core.hooksPath", str(ROOT / ".githooks"))
        self.write(".dart_tool/package_config.json", "{}")

    def test_formats_staged_dart_files(self):
        self.write("lib/com espaço.dart", "raw\n")
        self.write("tools/other.dart", "raw\n")
        self.commit()
        self.assertEqual(self.git("show", "HEAD:lib/com espaço.dart"), "formatted\n")
        self.assertEqual(self.git("show", "HEAD:tools/other.dart"), "raw\n")
        self.assertEqual(self.git("status", "--porcelain"), "")

    def test_keeps_partially_staged_files_untouched(self):
        self.write("lib/base.dart", "staged\n")
        self.git("add", "lib/base.dart")
        self.write("lib/base.dart", "later\n")
        self.git("commit", "--quiet", "-m", "partial")
        self.assertEqual(self.git("show", "HEAD:lib/base.dart"), "staged\n")
        self.assertEqual((self.root / "lib/base.dart").read_text(), "later\n")

    def test_does_not_block_without_resolved_packages(self):
        (self.root / ".dart_tool/package_config.json").unlink()
        self.write("lib/base.dart", "raw\n")
        self.commit()
        self.assertEqual(self.git("show", "HEAD:lib/base.dart"), "raw\n")


if __name__ == "__main__":
    unittest.main()
