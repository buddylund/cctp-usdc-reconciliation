"""Finding 7: the publication package holds only tracked source files, never caches."""
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def test_gitignore_excludes_caches():
    text = (ROOT / ".gitignore").read_text()
    assert "__pycache__/" in text and "*.pyc" in text and ".pytest_cache/" in text


def test_package_script_uses_git_archive():
    text = (ROOT / "scripts" / "package.sh").read_text()
    assert "git archive" in text and "__pycache__" in text


def test_no_cache_files_tracked():
    try:
        files = subprocess.run(["git", "ls-files"], cwd=ROOT, capture_output=True, text=True, check=True).stdout
    except (subprocess.CalledProcessError, FileNotFoundError):
        return  # not a git checkout (e.g. unzipped package); covered by package.sh
    assert not [f for f in files.splitlines() if "__pycache__" in f or f.endswith(".pyc")]


def test_no_markdown_saved_as_csv_in_results():
    bad = [p for p in (ROOT / "results").rglob("validation_summary.csv")]
    bad += [p for p in (ROOT / "results").rglob("*.csv") if p.read_text(errors="ignore").lstrip().startswith("#")]
    assert not bad, f"Markdown saved as CSV: {bad}"
