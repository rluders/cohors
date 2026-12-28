#!/usr/bin/env python3
"""Tests for the translation checks of tools/ci/check-docs.py (#498).

Usage: python3 tools/ci/test_check_docs.py        (from the repository root; exits 1 on a failure)
"""
import importlib.util
import json
import os
import subprocess
import tempfile
import unittest
from unittest import mock
from pathlib import Path

_spec = importlib.util.spec_from_file_location("check_docs", Path(__file__).with_name("check-docs.py"))
check_docs = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(check_docs)

DOCS = "website/content/docs"
PENDING = "tools/ci/pt-br-pending.txt"


class TranslationChecks(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        self.docs = self.root / DOCS
        self.docs.mkdir(parents=True)
        self.pending = self.root / PENDING
        self.pending.parent.mkdir(parents=True)
        self.pending.write_text("# pages waiting for a translation\n", encoding="utf-8")

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def write(self, relative: str, text: str = "# Page\n") -> None:
        path = self.docs / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def write_pending(self, *lines: str) -> None:
        with self.pending.open("a", encoding="utf-8") as f:
            f.writelines(line + "\n" for line in lines)

    def run_check(self, base_pending: str | None = None) -> list[str]:
        return check_docs.check_translations(self.docs, self.pending, self.root, base_pending)

    def test_page_with_its_twin_passes(self) -> None:
        self.write("guide.mdx")
        self.write("guide.pt-br.mdx")
        self.write("intro.md")
        self.write("intro.pt-br.md")
        self.assertEqual(self.run_check(), [])

    def test_page_without_twin_names_the_expected_twin(self) -> None:
        self.write("systems/vision.mdx")
        problems = self.run_check()
        self.assertEqual(len(problems), 1)
        self.assertIn(f"{DOCS}/systems/vision.mdx: no Portuguese twin", problems[0])
        self.assertIn(f"add {DOCS}/systems/vision.pt-br.mdx", problems[0])

    def test_twin_without_english_page_fails(self) -> None:
        self.write("systems/vision.pt-br.mdx")
        problems = self.run_check()
        self.assertEqual(len(problems), 1)
        self.assertIn(f"{DOCS}/systems/vision.pt-br.mdx: no English page", problems[0])
        self.assertIn(f"add {DOCS}/systems/vision.mdx", problems[0])

    def test_pending_page_without_twin_passes(self) -> None:
        self.write("systems/vision.mdx")
        self.write_pending(f"{DOCS}/systems/vision.mdx")
        self.assertEqual(self.run_check(), [])

    def test_pending_page_that_has_its_twin_fails(self) -> None:
        self.write("systems/vision.mdx")
        self.write("systems/vision.pt-br.mdx")
        self.write_pending(f"{DOCS}/systems/vision.mdx")
        problems = self.run_check()
        self.assertEqual(len(problems), 1)
        self.assertIn(f"{PENDING}:2: {DOCS}/systems/vision.mdx now has its twin", problems[0])
        self.assertIn("remove the line", problems[0])

    def test_pending_page_that_does_not_exist_fails(self) -> None:
        self.write_pending(f"{DOCS}/systems/removed.mdx")
        problems = self.run_check()
        self.assertEqual(len(problems), 1)
        self.assertIn(f"{PENDING}:2: {DOCS}/systems/removed.mdx is not an English page", problems[0])

    def test_pending_entry_naming_a_twin_or_a_file_outside_the_docs_fails(self) -> None:
        self.write("guide.pt-br.mdx")
        self.write("guide.mdx")
        (self.root / "README.md").write_text("# Readme\n", encoding="utf-8")
        self.write_pending(f"{DOCS}/guide.pt-br.mdx", "README.md")
        problems = self.run_check()
        self.assertEqual(len(problems), 2)
        self.assertTrue(all("is not an English page" in p for p in problems), problems)

    def test_pending_entry_listed_twice_fails(self) -> None:
        self.write("guide.mdx")
        self.write_pending(f"{DOCS}/guide.mdx", f"{DOCS}/guide.mdx")
        problems = self.run_check()
        self.assertEqual(problems, [f"{PENDING}:3: {DOCS}/guide.mdx is listed twice"])

    def test_pending_entry_missing_from_the_base_list_fails(self) -> None:
        self.write("old.mdx")
        self.write("new.mdx")
        self.write_pending(f"{DOCS}/old.mdx", f"{DOCS}/new.mdx")
        problems = self.run_check(base_pending=f"# header\n{DOCS}/old.mdx\n")
        self.assertEqual(len(problems), 1)
        self.assertIn(f"{PENDING}:3: {DOCS}/new.mdx is not in the list on the base branch", problems[0])
        self.assertIn(f"add {DOCS}/new.pt-br.mdx instead", problems[0])

    def test_pending_list_that_shrank_from_the_base_passes(self) -> None:
        self.write("old.mdx")
        self.write_pending(f"{DOCS}/old.mdx")
        self.assertEqual(self.run_check(base_pending=f"{DOCS}/old.mdx\n{DOCS}/translated.mdx\n"), [])

    def test_a_directory_is_not_a_twin(self) -> None:
        self.write("guide.mdx")
        (self.docs / "guide.pt-br.mdx").mkdir()
        self.write("other.mdx")
        (self.docs / "other.pt-br.mdx").mkdir()
        self.write_pending(f"{DOCS}/other.mdx")
        problems = self.run_check()
        self.assertEqual(len(problems), 1, problems)
        self.assertIn(f"{DOCS}/guide.mdx: no Portuguese twin", problems[0])

    def test_a_directory_is_not_an_english_page(self) -> None:
        (self.docs / "guide.mdx").mkdir()
        self.write("guide.pt-br.mdx")
        problems = self.run_check()
        self.assertEqual(len(problems), 1, problems)
        self.assertIn(f"{DOCS}/guide.pt-br.mdx: no English page", problems[0])

    def test_malformed_meta_is_reported_and_the_other_pairs_are_still_checked(self) -> None:
        self.write("a/meta.json", "{not json")
        self.write_meta("a/meta.pt-br.json", ["x"])
        self.write_meta("b/meta.json", ["x"])
        self.write("b/meta.pt-br.json", json.dumps({"pages": ["x", 3]}))
        self.write("c/meta.json", "[]")
        self.write_meta("c/meta.pt-br.json", [])
        self.write_meta("d/meta.json", ["x"])
        self.write_meta("d/meta.pt-br.json", [])
        problems = self.run_check()
        self.assertEqual(len(problems), 4, problems)
        self.assertIn(f"{DOCS}/a/meta.json: not valid JSON", problems[0])
        self.assertEqual(problems[1], f'{DOCS}/b/meta.pt-br.json: "pages" must be a list of strings')
        self.assertEqual(problems[2], f'{DOCS}/c/meta.json: "pages" must be a list of strings')
        self.assertIn(f'{DOCS}/d/meta.pt-br.json: missing "x"', problems[3])

    def write_meta(self, relative: str, pages: list[str]) -> None:
        self.write(relative, json.dumps({"pages": pages}))

    def test_meta_pair_listing_the_same_pages_passes(self) -> None:
        self.write_meta("meta.json", ["intro", "---Systems---", "...systems"])
        self.write_meta("meta.pt-br.json", ["intro", "---Sistemas---", "...systems"])
        self.assertEqual(self.run_check(), [])

    def test_meta_pair_with_a_page_on_one_side_fails_both_ways(self) -> None:
        self.write_meta("reference/meta.json", ["api", "glossary"])
        self.write_meta("reference/meta.pt-br.json", ["glossary", "extra"])
        problems = self.run_check()
        self.assertEqual(
            problems,
            [
                f'{DOCS}/reference/meta.pt-br.json: missing "api", which {DOCS}/reference/meta.json lists',
                f'{DOCS}/reference/meta.json: missing "extra", which {DOCS}/reference/meta.pt-br.json lists',
            ],
        )

    def test_meta_without_pt_br_twin_is_not_compared(self) -> None:
        self.write_meta("tutorials/meta.json", ["index", "install"])
        self.assertEqual(self.run_check(), [])


class BaseList(unittest.TestCase):
    """base_pending_text reads the list from the base branch of a git checkout."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        self.pending = self.root / PENDING
        self.pending.parent.mkdir(parents=True)
        self.git("init", "-q")
        self.env = mock.patch.dict(os.environ)
        self.env.start()
        os.environ.pop("GITHUB_BASE_REF", None)
        check_docs.problems.clear()

    def tearDown(self) -> None:
        self.env.stop()
        check_docs.problems.clear()
        self._tmp.cleanup()

    def git(self, *args: str) -> None:
        subprocess.run(
            ["git", "-C", str(self.root), "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args],
            check=True, capture_output=True,
        )

    def commit(self, text: str) -> None:
        self.pending.write_text(text, encoding="utf-8")
        self.git("add", PENDING)
        self.git("commit", "-q", "-m", "list")

    def test_reads_the_list_at_the_merge_base(self) -> None:
        self.commit("a.mdx\nb.mdx\n")
        self.git("update-ref", "refs/remotes/origin/main", "HEAD")
        self.commit("a.mdx\nb.mdx\nc.mdx\n")
        self.assertEqual(check_docs.base_pending_text(self.root, self.pending), "a.mdx\nb.mdx\n")

    def test_no_base_branch_skips(self) -> None:
        self.commit("a.mdx\n")
        self.assertIsNone(check_docs.base_pending_text(self.root, self.pending))
        self.assertEqual(check_docs.problems, [])

    def test_a_pull_request_without_its_base_branch_fails(self) -> None:
        self.commit("a.mdx\n")
        os.environ["GITHUB_BASE_REF"] = "main"
        self.assertIsNone(check_docs.base_pending_text(self.root, self.pending))
        self.assertEqual(len(check_docs.problems), 1)
        self.assertIn("cannot read the base branch origin/main", check_docs.problems[0])

    def test_a_base_without_the_list_skips(self) -> None:
        (self.root / "README.md").write_text("x\n", encoding="utf-8")
        self.git("add", "README.md")
        self.git("commit", "-q", "-m", "first")
        self.git("update-ref", "refs/remotes/origin/main", "HEAD")
        self.commit("a.mdx\n")
        self.assertIsNone(check_docs.base_pending_text(self.root, self.pending))


class RepositoryState(unittest.TestCase):
    def test_repository_translations_pass(self) -> None:
        self.assertEqual(check_docs.check_translations(check_docs.DOCS, check_docs.PENDING, check_docs.ROOT), [])


if __name__ == "__main__":
    unittest.main()
