#!/usr/bin/env python3
"""Documentation checks (M7-03).

1. Every public GDScript `class_name`, public C# type (including delegates), and signal of
   godot/addons/cohors appears, in backticks, on a page of website/content/docs/reference/api/, and every
   type heading or table row of those pages names a type that exists.
2. Relative links in the user docs, the root README, CHANGELOG.md, and docs/ resolve to a file. Links
   into the website are file-relative, like the existing pages; links to github.com/.../blob/main/...
   must name a file that exists; the site route `changelog` is known.
3. On website pages, a relative link names its source file (`./navigation.mdx`, not `./navigation`). The
   site is exported with trailing slashes, so a suffixless relative link resolves one level too deep and
   404s; Fumadocs maps file links to the page in the reader's language.
4. Website Mermaid diagrams avoid what renders badly: the experimental C4 diagram types (overlapping
   labels) and a bare `#` in a label (Mermaid reads it as an entity and cuts the label; write `#35;`).
5. Every English page of website/content/docs/ has a Portuguese twin (`<page>.pt-br.md[x]`) and every
   `.pt-br` page has an English page. Pages still waiting for a translation are listed, one path per line,
   in tools/ci/pt-br-pending.txt; a listed page that now has its twin, or that does not exist, is an error.
   The list only shrinks: a path that is not in the list on the base branch is an error too. The base is
   `origin/$GITHUB_BASE_REF` in a pull request, else `upstream/main` or `origin/main`, compared from their
   merge base with HEAD; the comparison is skipped, with a notice, outside a git checkout, when no base is
   found, or when the base has no list yet. Where a folder has both `meta.json` and `meta.pt-br.json`,
   they list the same pages (separators such as `---Title---` are translated and not compared).

Usage: tools/ci/check-docs.py        (from anywhere; exits 1 on any problem)
"""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ADDON = ROOT / "godot/addons/cohors"
API = ROOT / "website/content/docs/reference/api"
WEBSITE = ROOT / "website/content"
DOCS = WEBSITE / "docs"
PENDING = ROOT / "tools/ci/pt-br-pending.txt"
ROUTES = {"changelog"}  # site routes that are not content files

problems: list[str] = []


def public_signals() -> dict[str, str]:
    found: dict[str, str] = {}
    for gd in ADDON.rglob("*.gd"):
        for m in re.finditer(r"^signal (\w+)", gd.read_text(encoding="utf-8"), re.M):
            found[m.group(1)] = str(gd.relative_to(ROOT))
    for cs in ADDON.rglob("*.cs"):
        for m in re.finditer(r"\[Signal\]\s*public delegate \S+ (\w+)EventHandler\(", cs.read_text(encoding="utf-8")):
            found[m.group(1)] = str(cs.relative_to(ROOT))
    return found


def public_types() -> dict[str, str]:
    found: dict[str, str] = {}
    for gd in ADDON.rglob("*.gd"):
        for line in gd.read_text(encoding="utf-8").splitlines():
            m = re.match(r"class_name (\w+)", line)
            if m:
                found[m.group(1)] = str(gd.relative_to(ROOT))
    pattern = re.compile(
        r"^[ \t]*public (?:sealed |static |abstract |partial |readonly )*(?:class|interface|struct|enum|record struct|record) (\w+)",
        re.M,
    )
    delegate = re.compile(r"^[ \t]*public delegate [\w<>\[\],.?]+ (\w+)\(", re.M)
    for cs in ADDON.rglob("*.cs"):
        text = cs.read_text(encoding="utf-8")
        for m in pattern.finditer(text):
            found.setdefault(m.group(1), str(cs.relative_to(ROOT)))
        for m in delegate.finditer(text):
            if not m.group(1).endswith("EventHandler"):  # those are Godot signals, checked by name
                found.setdefault(m.group(1), str(cs.relative_to(ROOT)))
    return found


def check_reference() -> None:
    text = "\n".join(p.read_text(encoding="utf-8") for p in API.glob("*.mdx"))
    documented = set(re.findall(r"`(\w+)[`(]", text))
    types = public_types()
    for name, source in sorted(types.items()):
        if name not in documented:
            problems.append(f"reference: `{name}` ({source}) is not in website/content/docs/reference/api/")
    # Signals must appear on a "Signals:" line, not merely anywhere in the text.
    signal_lines = re.findall(r"^- \*\*Signals[^\n]*", text, re.M)
    documented_signals = set(re.findall(r"`(\w+)[`(]", "\n".join(signal_lines)))
    for name, source in sorted(public_signals().items()):
        if name not in documented_signals:
            problems.append(f"reference: signal `{name}` ({source}) is not in website/content/docs/reference/api/")
    # A heading or table row that documents a type that does not exist (renamed or deleted).
    listed = set(re.findall(r"^#{3,4} `(\w+)`", text, re.M)) | set(re.findall(r"^\| `(\w+)` \|", text, re.M))
    for name in sorted(listed - set(types)):
        problems.append(f"reference: `{name}` is documented but no public type of that name exists")


LINK = re.compile(r"(?<!!)\[[^\]]*\]\(([^)\s]+)\)")


def doc_files() -> list[Path]:
    files = [ROOT / "README.md", ROOT / "CHANGELOG.md"]
    for base in ("website/content/docs", "docs"):
        files += [p for p in (ROOT / base).rglob("*") if p.suffix in (".md", ".mdx") and "planning" not in p.parts]
    return sorted(set(files))


def resolves(source: Path, target: str) -> bool:
    path = (source.parent / target).resolve()
    if path.suffix:
        candidates = [path]  # an explicit suffix must exist as written; fallbacks only for suffixless routes
    else:
        candidates = [path, path.with_suffix(".md"), path.with_suffix(".mdx"), path / "index.mdx", path / "README.md"]
    if any(c.exists() for c in candidates):
        return True
    content_root = (ROOT / "website/content").resolve()
    try:
        return path.relative_to(content_root).as_posix() in ROUTES
    except ValueError:
        return False


def check_links() -> None:
    for source in doc_files():
        text = re.sub(r"```.*?```", "", source.read_text(encoding="utf-8"), flags=re.S)
        for target in LINK.findall(text):
            target = target.split("#")[0]
            if not target or target.startswith(("mailto:", "http://")):
                continue
            blob = re.match(r"https://github\.com/rluders/cohors/blob/main/(.+)", target)
            if blob:
                if not (ROOT / blob.group(1)).exists():
                    problems.append(f"{source.relative_to(ROOT)}: broken repository link {target}")
                continue
            if target.startswith("https://"):
                continue
            if target.startswith("/"):
                continue  # site-absolute routes are checked by the website build
            if not resolves(source, target):
                problems.append(f"{source.relative_to(ROOT)}: broken link {target}")
            elif WEBSITE in source.parents and not re.search(r"\.mdx?$", target):
                problems.append(
                    f"{source.relative_to(ROOT)}: link {target} must name its file (.md or .mdx); "
                    "a suffixless relative link 404s on the exported site"
                )


def check_mermaid() -> None:
    for source in sorted((WEBSITE).rglob("*.md*")):
        text = source.read_text(encoding="utf-8")
        for block in re.findall(r"```mermaid\n(.*?)```", text, flags=re.S):
            first = next((l.strip() for l in block.splitlines() if l.strip() and l.strip() != "---" and ":" not in l), "")
            if first.startswith("C4"):
                problems.append(f"{source.relative_to(ROOT)}: Mermaid {first} renders with overlapping labels; use a flowchart")
            for line in block.splitlines():
                if line.strip().startswith("classDef") or line.strip().startswith("style "):
                    continue
                if re.search(r"#(?![0-9]+;|[a-z]+;)", line):
                    problems.append(f"{source.relative_to(ROOT)}: Mermaid label with a bare '#' ({line.strip()[:60]}); write #35;")


def pt_br_twin(page: Path) -> Path:
    return page.with_name(f"{page.stem}.pt-br{page.suffix}")


def pending_entries(text: str) -> list[tuple[int, str]]:
    """(line number, path) for each entry of a pending list; blank lines and `#` comments are skipped."""
    entries = []
    for number, line in enumerate(text.splitlines(), 1):
        entry = line.strip()
        if entry and not entry.startswith("#"):
            entries.append((number, entry))
    return entries


def base_pending_text(root: Path, pending_file: Path) -> str | None:
    """The pending list on the base branch, or None (with a notice) when there is none to compare with."""
    def git(*args: str) -> str | None:
        try:
            run = subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True, check=False)
        except OSError:
            return None
        return run.stdout if run.returncode == 0 else None

    base_ref = os.environ.get("GITHUB_BASE_REF")
    candidates = [f"origin/{base_ref}"] if base_ref else ["upstream/main", "origin/main"]
    ref = next((c for c in candidates if git("rev-parse", "--verify", "--quiet", f"{c}^{{commit}}")), None)
    if ref is None:
        if base_ref:  # a pull request run must compare; the workflow fetches the base branch
            problems.append(f"cannot read the base branch {candidates[0]} to check that {pending_file.name} only shrinks")
        else:
            print(f"::notice::no base branch ({', '.join(candidates)}); not checking that {pending_file.name} only shrinks")
        return None
    base = (git("merge-base", "HEAD", ref) or "").strip() or ref  # a shallow clone has no merge base: use the tip
    text = git("show", f"{base}:{pending_file.relative_to(root).as_posix()}")
    if text is None:
        print(f"::notice::{ref} has no {pending_file.name}; not checking that it only shrinks")
    return text


def check_translations(docs: Path, pending_file: Path, root: Path, base_pending: str | None = None) -> list[str]:
    """Pages without their pt-br twin (or the reverse), the pending list, and meta.json pairs.

    base_pending is the pending list on the base branch; when given, a path it does not list is an error.
    """
    found: list[str] = []
    rel = lambda p: p.relative_to(root).as_posix()
    pages = sorted(p for p in docs.rglob("*") if p.suffix in (".md", ".mdx") and p.is_file())
    english = [p for p in pages if not p.stem.endswith(".pt-br")]
    portuguese = [p for p in pages if p.stem.endswith(".pt-br")]

    pending: set[str] = set()
    text = pending_file.read_text(encoding="utf-8") if pending_file.is_file() else ""
    on_base = None if base_pending is None else {entry for _, entry in pending_entries(base_pending)}
    for number, entry in pending_entries(text):
        where = f"{rel(pending_file)}:{number}"
        path = root / entry
        if entry in pending:
            found.append(f"{where}: {entry} is listed twice")
        elif not path.is_file() or path.suffix not in (".md", ".mdx") or path.stem.endswith(".pt-br") or docs not in path.parents:
            found.append(f"{where}: {entry} is not an English page under {rel(docs)}/; remove the line")
        elif pt_br_twin(path).is_file():
            found.append(f"{where}: {entry} now has its twin {rel(pt_br_twin(path))}; remove the line")
        elif on_base is not None and entry not in on_base:
            found.append(
                f"{where}: {entry} is not in the list on the base branch; the list only shrinks, "
                f"so add {rel(pt_br_twin(path))} instead"
            )
        pending.add(entry)

    for page in english:
        if rel(page) not in pending and not pt_br_twin(page).is_file():
            found.append(
                f"{rel(page)}: no Portuguese twin; add {rel(pt_br_twin(page))} "
                f"(or, only for an existing page, list it in {rel(pending_file)})"
            )
    for page in portuguese:
        source = page.with_name(page.stem.removesuffix(".pt-br") + page.suffix)
        if not source.is_file():
            found.append(f"{rel(page)}: no English page; add {rel(source)} or remove the twin")

    for meta in sorted(docs.rglob("meta.json")):
        twin = meta.with_name("meta.pt-br.json")
        if not twin.is_file():
            continue  # Fumadocs falls back to meta.json for pt-br
        listed = {}
        for path in (meta, twin):
            try:
                data = json.loads(path.read_text(encoding="utf-8"))
            except ValueError as error:
                found.append(f"{rel(path)}: not valid JSON ({error})")
                continue
            entries = data.get("pages", []) if isinstance(data, dict) else None
            if not isinstance(entries, list) or not all(isinstance(e, str) for e in entries):
                found.append(f"{rel(path)}: \"pages\" must be a list of strings")
                continue
            listed[path] = {e for e in entries if not re.fullmatch(r"---.*---", e)}
        if len(listed) < 2:
            continue
        for path, other in ((meta, twin), (twin, meta)):
            for entry in sorted(listed[path] - listed[other]):
                found.append(f"{rel(other)}: missing \"{entry}\", which {rel(path)} lists")
    return found


def main() -> None:
    check_reference()
    check_links()
    check_mermaid()
    problems.extend(check_translations(DOCS, PENDING, ROOT, base_pending_text(ROOT, PENDING)))
    for problem in problems:
        print("::error::" + problem)
    if problems:
        print(f"{len(problems)} documentation problem(s)")
        sys.exit(1)
    print("Documentation checks OK")


if __name__ == "__main__":
    main()
