"""Check indexed paths and scan staged or outgoing changes before publication."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile


def git(*args, env=None):
    return subprocess.check_output(["git", *args], env=env)


def check_index(label, env=None):
    # Use only the repository policy, independent of personal Git excludes.
    paths = git("ls-files", "--cached", "--ignored", "--exclude-from=.gitignore",
                "--full-name", "-z", env=env)
    if paths:
        for path in paths.rstrip(b"\0").split(b"\0"):
            print(f"{label}: 금지 파일 {os.fsdecode(path)!r}", file=sys.stderr)
        raise SystemExit(1)


def scan(*args):
    result = subprocess.run(["gitleaks", "git", "--redact=100", "--no-banner",
                             "--exit-code=17", *args])
    if result.returncode == 17:
        sys.exit("시크릿 패턴을 발견해 Git 작업을 중단했습니다.")
    result.check_returncode()


def check_push():
    seen = set()
    with tempfile.TemporaryDirectory() as directory:
        # Inspect historical snapshots without changing the user's index.
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(directory) / "index"))
        for line in sys.stdin.buffer:
            _, local_oid, _, remote_oid = line.decode().split()
            if not local_oid.strip("0"):  # ref deletion, no new content
                continue
            tip = git("rev-parse", "--verify", local_oid + "^{commit}").decode().strip()
            if git("rev-parse", "--is-shallow-repository").strip() == b"true":
                sys.exit("전체 커밋 이력으로 pre-push 검사를 실행하세요 (git fetch --unshallow).")
            # A new branch or tag may publish any ancestor. A known ref only
            # introduces commits reachable from the new tip but not the old tip.
            revisions = tip if not remote_oid.strip("0") else f"{remote_oid}..{tip}"
            commits = git("rev-list", revisions).splitlines()
            for commit in commits:
                if commit in seen:
                    continue
                git("read-tree", commit, env=env)
                check_index(commit[:12].decode(), env=env)
                seen.add(commit)
            if commits:
                scan("--log-opts", f"--full-history --root -m {revisions}")


if __name__ == "__main__":
    try:
        if sys.argv[1] == "pre-commit":
            check_index("pre-commit")
            scan("--pre-commit", "--staged")
        elif sys.argv[1] == "pre-push":
            check_push()
        else:
            sys.exit("지원하지 않는 Git 훅입니다.")
    except FileNotFoundError as exc:
        sys.exit(f"필수 검사 도구를 찾을 수 없습니다: {exc.filename}")
    except subprocess.CalledProcessError:
        sys.exit("검사가 통과하지 않아 Git 작업을 중단했습니다.")
