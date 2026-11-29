"""Run real commits and pushes against a disposable local bare remote."""

import os
from pathlib import Path
import secrets
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def verify(directory):
    repo = directory / "work"
    repo.mkdir()
    remote = directory / "remote.git"
    env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
    # Synthetic token shape generated only inside the disposable repository.
    fake = "ghp_" + secrets.token_hex(18)

    def git(*args, blocked=None):
        result = subprocess.run(["git", *args], cwd=repo, env=env,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        output = result.stdout.decode(errors="replace")
        assert fake not in output, "검사 로그가 테스트 시크릿을 노출했습니다."
        if blocked is None:
            assert result.returncode == 0, output
        else:
            assert result.returncode != 0 and blocked in output, output
        return output.strip()

    git("init", "-q", "-b", "main")
    git("init", "-q", "--bare", str(remote))
    git("config", "user.name", "Guard test")
    git("config", "user.email", "guard@example.invalid")
    git("config", "core.hooksPath", ".githooks")
    git("remote", "add", "origin", str(remote))
    shutil.copytree(ROOT / ".githooks", repo / ".githooks")
    shutil.copy(ROOT / ".gitignore", repo)

    (repo / ".env.example").write_text("APP_PORT=8080\n")
    git("add", ".")
    git("commit", "-qm", "safe example")
    git("push", "origin", "main")
    baseline = git("rev-parse", "HEAD")
    print("PASS  안전한 예시 파일 커밋 및 새 브랜치 푸시")

    (repo / "infra").mkdir()
    state = repo / "infra/test.tfstate"
    state.touch()
    git("add", "-f", "infra/test.tfstate")
    git("commit", "-m", "state", blocked="금지 파일")
    assert git("rev-parse", "HEAD") == baseline
    git("restore", "--staged", "infra/test.tfstate")
    print("PASS  강제 추가한 빈 Terraform 상태 파일 커밋 차단")

    note = repo / "notes.md"
    note.write_text(fake + "\n")
    git("add", "notes.md")
    note.write_text("safe on disk\n")
    git("commit", "-m", "staged secret", blocked="시크릿 패턴")
    assert git("rev-parse", "HEAD") == baseline
    print("PASS  작업 파일에서 지운 뒤에도 스테이징된 가짜 토큰 커밋 차단")

    # Construct bad history only in this temporary clone to exercise pre-push.
    git("-c", "core.hooksPath=/dev/null", "commit", "-qm", "synthetic secret")
    git("add", "notes.md")
    git("commit", "-qm", "clean final version")
    git("push", "origin", "main", blocked="시크릿 패턴")
    git("push", "origin", "HEAD:refs/heads/new-branch", blocked="시크릿 패턴")
    assert git("ls-remote", "--heads", "origin").split() == [baseline, "refs/heads/main"]
    print("PASS  중간 커밋의 가짜 토큰 푸시 차단 (기존·신규 브랜치)")

    git("switch", "-qc", "file-case", baseline)
    git("add", "-f", "infra/test.tfstate")
    git("-c", "core.hooksPath=/dev/null", "commit", "-qm", "forbidden path")
    git("rm", "-q", "infra/test.tfstate")
    git("commit", "-qm", "remove forbidden file")
    git("push", "origin", "HEAD:main", blocked="금지 파일")
    assert git("ls-remote", "origin", "main").split()[0] == baseline
    print("PASS  최종 트리에서 삭제된 금지 파일의 푸시 차단")

    git("switch", "-qc", "safe-case", baseline)
    note.write_text("public notes\n")
    git("add", "notes.md")
    git("commit", "-qm", "safe follow-up")
    git("push", "origin", "HEAD:main")
    assert git("ls-remote", "origin", "main").split()[0] == git("rev-parse", "HEAD")
    print("PASS  안전한 후속 변경 푸시 및 원격 커밋 확인")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as temp:
        verify(Path(temp))
