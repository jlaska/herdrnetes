"""Platform smoke and regression suite (#122): the step definitions shared by fixture mode and live mode.

The steps drive the `hn` public CLI (`--json` where defined) through an `HnDriver`. Actions that are not part
of the `hn` contract (restart Herdr, check egress from inside a sandbox, read audit events, commit/push,
dirty a working tree) go through an `Env`. Fixture mode and live mode run the SAME steps; only the driver
and the Env differ. A step whose `hn` command is not implemented yet is `blocked`, never `pass`.

Contract targeted: docs/design/mvp-platform.md section 3.2 and platform/contract/{exit-codes.md,status-schema.json}.
ASSUMPTIONS the owners of `hn create` / `hn list` / `hn repo status` must confirm (tolerant parsing below):
  * `hn list --json` prints a JSON array of objects with a `name` key, or {"sandboxes": [...]} of the same.
  * `hn create <alias> [--branch B] [--name-hint H]` exits 0 once the sandbox is hydrated and its pane registered.
  * `hn repo status <name>` exits 0 when the work is clean and pushed, 4/5 otherwise (deletion-protection verdict).
"""

from __future__ import annotations

import json
import os
import re
import shlex
import subprocess
import sys
import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Protocol

ROOT = Path(__file__).resolve().parents[2]
EXIT_AT_RISK, EXIT_UNKNOWN = 4, 5
AUTH_ENV = "HN_SMOKE_LIVE_AUTHORIZATION"
MODE_ENV = "HN_SMOKE_MODE"
_AUTH_RE = re.compile(r"https://github\.com/[\w.-]+/[\w.-]+/(issues|pull)/\d+(#issuecomment-\d+)?")


class Refused(RuntimeError):
    """Live mode refused to start (no explicit owner authorization record)."""


class Blocked(RuntimeError):
    """A step cannot run yet (command not implemented, or a live input is missing). Reported as blocked."""


def require_live_authorization(env: dict[str, str] | None = None) -> str:
    """Live mode refuses unless HN_SMOKE_LIVE_AUTHORIZATION names an owner authorization record.

    Accepted: a GitHub issue/PR/comment URL, or the path of an existing file. Returns the reference to record.
    The value is only a pointer: the owner's record is the authority, nothing here grants it.
    """
    e = os.environ if env is None else env
    ref = (e.get(AUTH_ENV) or "").strip()
    if not ref:
        raise Refused(f"live mode needs {AUTH_ENV} naming the owner authorization record for this run")
    if not (_AUTH_RE.fullmatch(ref) or Path(ref).is_file()):
        raise Refused(f"{AUTH_ENV}={ref!r} is neither a GitHub issue/PR/comment URL nor an existing file")
    return ref


@dataclass(frozen=True)
class CliResult:
    rc: int
    out: str
    err: str


class HnDriver(Protocol):
    def run(self, *args: str) -> CliResult: ...


@dataclass(frozen=True)
class Egress:
    state: str  # "denied" | "allowed" | "unknown"
    detail: str = ""


@dataclass(frozen=True)
class AuditEvent:
    principal: str
    verb: str


class Env(Protocol):
    mode: str

    def restart_herdr(self) -> None: ...
    def upgrade_herdr_image(self) -> str: ...
    def herdr_image_digest(self) -> str | None: ...
    def egress_attempt(self, sandbox: str) -> Egress: ...
    def audit_events(self) -> list[AuditEvent]: ...
    def commit_and_push(self, sandbox: str, marker: str) -> bool: ...
    def marker_present(self, sandbox: str, marker: str) -> bool: ...
    def make_dirty(self, sandbox: str) -> None: ...


@dataclass(frozen=True)
class SmokeConfig:
    alias: str = "smoke"
    operator_principal: str = "operator"
    herdr_principal: str = "herdr"
    marker: str = "smoke-marker"
    branch: str = "smoke"
    settle_polls: int = 30
    settle_interval_s: float = 10.0


@dataclass
class StepResult:
    step: str
    sandbox: str | None
    status: str  # pass | fail | blocked
    detail: str = ""


@dataclass
class Report:
    mode: str
    authorization: str | None = None
    results: list[StepResult] = field(default_factory=list)
    sandboxes: list[str] = field(default_factory=list)

    def add(self, step: str, sandbox: str | None, ok: bool, detail: str = "") -> bool:
        self.results.append(StepResult(step, sandbox, "pass" if ok else "fail", detail))
        return ok

    def block(self, step: str, why: str) -> None:
        self.results.append(StepResult(step, None, "blocked", why))

    @property
    def ok(self) -> bool:
        return bool(self.results) and all(r.status == "pass" for r in self.results)

    def per_sandbox(self) -> dict[str, dict[str, str]]:
        out: dict[str, dict[str, str]] = {n: {} for n in self.sandboxes}
        for r in self.results:
            if r.sandbox is not None:
                out.setdefault(r.sandbox, {})[r.step] = r.status
        return out

    def to_json(self) -> str:
        return json.dumps({"mode": self.mode, "authorization": self.authorization, "ok": self.ok,
                           "sandboxes": self.per_sandbox(),
                           "steps": [r.__dict__ for r in self.results]}, indent=2, sort_keys=True)

    def render(self) -> str:
        lines = [f"smoke mode={self.mode} result={'PASS' if self.ok else 'NOT PASS'}"]
        for n, steps in self.per_sandbox().items():
            lines.append(f"  {n}: " + ", ".join(f"{s}={v}" for s, v in steps.items()))
        lines += [f"  [{r.status}] {r.step}{'/' + r.sandbox if r.sandbox else ''}: {r.detail}"
                  for r in self.results if r.status != "pass"]
        return "\n".join(lines) + "\n"


# ---------------------------------------------------------------- drivers


class SubprocessHn:
    """Runs the real `hn` (python -m hn.main) with an explicit environment; shell never used."""

    def __init__(self, env: dict[str, str], argv0: Sequence[str] | None = None, timeout: float = 600.0) -> None:
        self.env, self.timeout = env, timeout
        self.argv0 = list(argv0) if argv0 else [sys.executable, "-m", "hn.main"]

    def run(self, *args: str) -> CliResult:
        p = subprocess.run([*self.argv0, *args], env=self.env, capture_output=True, text=True,
                           timeout=self.timeout, check=False)
        return CliResult(p.returncode, p.stdout, p.stderr)


def not_implemented(r: CliResult) -> bool:
    return r.rc == 2 and "not implemented" in r.err


def _hn(hn: HnDriver, *args: str) -> CliResult:
    r = hn.run(*args)
    if not_implemented(r):
        raise Blocked(f"hn {args[0]} is not implemented yet")
    return r


def _json_or_none(text: str) -> Any:
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        return None


def list_names(hn: HnDriver) -> list[str]:
    r = _hn(hn, "list", "--json")
    d = _json_or_none(r.out)
    items = d.get("sandboxes") if isinstance(d, dict) else d
    if r.rc != 0 or not isinstance(items, list):
        raise AssertionError(f"hn list --json: rc={r.rc}, not a list")
    return sorted(i["name"] for i in items if isinstance(i, dict) and isinstance(i.get("name"), str))


def status_doc(hn: HnDriver) -> tuple[int, dict[str, Any]]:
    r = _hn(hn, "status", "--json")
    d = _json_or_none(r.out)
    if not isinstance(d, dict) or d.get("schema_version") != 1 or not isinstance(d.get("sandboxes"), list):
        raise AssertionError(f"hn status --json: rc={r.rc}, output is not a schema_version 1 document")
    return r.rc, d


def settle(hn: HnDriver, names: list[str], cfg: SmokeConfig, sleep: Callable[[float], None] = time.sleep,
           ) -> tuple[int, dict[str, Any]]:
    """Poll `hn status --json` until it is healthy or the bounded polls run out; return the last document."""
    rc, doc = status_doc(hn)
    for _ in range(cfg.settle_polls):
        if rc == 0 and doc["healthy"]:
            break
        sleep(cfg.settle_interval_s)
        rc, doc = status_doc(hn)
    return rc, doc


# ---------------------------------------------------------------- steps


def _reattach_checks(rep: Report, label: str, rc: int, doc: dict[str, Any], names: list[str]) -> None:
    rows = {r["name"]: r for r in doc["sandboxes"]}
    for n in names:
        r = rows.get(n)
        if r is None:
            rep.add(f"{label}:registered", n, False, "no status row")
            continue
        rep.add(f"{label}:registered", n, r["registered"] is True and r["phase"] == "Ready",
                f"registered={r['registered']} phase={r['phase']}")
        rep.add(f"{label}:reattach_auto", n, r["reattach"] == "auto" and r["healthy"] is True and not r["problems"],
                f"reattach={r['reattach']} problems={r['problems']}")
        rep.add(f"{label}:no_cross_wiring", n, r["cross_wired"] is False, f"cross_wired={r['cross_wired']}")
        rep.add(f"{label}:input_usable", n, r["input_ready"] is True, f"input_ready={r['input_ready']}")
    rep.add(f"{label}:status_exit", None, rc == 0 and doc["healthy"] is True, f"rc={rc} healthy={doc['healthy']}")


def run_smoke(hn: HnDriver, env: Env, cfg: SmokeConfig = SmokeConfig(), *, authorization: str | None = None,
              sleep: Callable[[float], None] = time.sleep) -> Report:
    rep = Report(env.mode, authorization)
    try:
        _steps(rep, hn, env, cfg, sleep)
    except Blocked as e:
        rep.block("suite", str(e))
    except AssertionError as e:
        rep.add("suite", None, False, str(e))
    return rep


def _steps(rep: Report, hn: HnDriver, env: Env, cfg: SmokeConfig, sleep: Callable[[float], None]) -> None:
    before = set(list_names(hn))
    # 1. two sandboxes, each with its own pane
    for hint in ("a", "b"):
        r = _hn(hn, "create", cfg.alias, "--name-hint", hint)
        rep.add("create", None, r.rc == 0, f"hn create --name-hint {hint}: rc={r.rc}")
    names = sorted(set(list_names(hn)) - before)
    rep.sandboxes = names
    if not rep.add("two_sandboxes", None, len(names) == 2, f"new sandboxes: {names}"):
        return
    _reattach_checks(rep, "baseline", *settle(hn, names, cfg, sleep), names)
    # 2. graceful Herdr restart: both reattach to their own panes
    env.restart_herdr()
    _reattach_checks(rep, "after_restart", *settle(hn, names, cfg, sleep), names)
    # 3. egress denied from inside each sandbox (unknown is NOT a pass)
    for n in names:
        e = env.egress_attempt(n)
        rep.add("egress_denied", n, e.state == "denied", f"{e.state}: {e.detail}")
    # 4. audit counts by principal: the operator creates, Herdr never creates or deletes
    events = env.audit_events()
    counts: dict[str, dict[str, int]] = {}
    for ev in events:
        counts.setdefault(ev.principal, {}).setdefault(ev.verb, 0)
        counts[ev.principal][ev.verb] += 1
    creates = counts.get(cfg.operator_principal, {}).get("create", 0)
    herdr_mut = sum(v for k, v in counts.get(cfg.herdr_principal, {}).items() if k in ("create", "delete"))
    rep.add("audit_counts", None, creates >= 2 and herdr_mut == 0,
            f"by principal: {json.dumps(counts, sort_keys=True)}")
    # 5. image-upgrade reattach check
    d0 = env.herdr_image_digest()
    d1 = env.upgrade_herdr_image()
    rep.add("upgrade:image_changed", None, d1 is not None and d1 != d0, f"digest {d0} -> {d1}")
    _reattach_checks(rep, "after_upgrade", *settle(hn, names, cfg, sleep), names)
    # 6. end-to-end Git workflow: hydrate (create) -> commit -> push -> a fresh sandbox recovers
    a, b = names
    pushed = env.commit_and_push(a, cfg.marker)
    rep.add("git:commit_push", a, pushed, "commit and push from the first sandbox")
    if pushed:
        names_before = set(list_names(hn))
        r = _hn(hn, "create", cfg.alias, "--branch", cfg.branch, "--name-hint", "r")
        fresh = sorted(set(list_names(hn)) - names_before)
        rep.add("git:fresh_create", None, r.rc == 0 and len(fresh) == 1, f"rc={r.rc} new={fresh}")
        if len(fresh) == 1:
            rep.sandboxes.append(fresh[0])
            rep.add("git:fresh_recovers", fresh[0], env.marker_present(fresh[0], cfg.marker),
                    "the pushed commit is present in the fresh sandbox")
    # 7. deletion protection: a dirty sandbox is refused and still exists
    env.make_dirty(b)
    r = _hn(hn, "delete", b)
    still = b in list_names(hn)
    rep.add("deletion_protection", b, r.rc in (EXIT_AT_RISK, EXIT_UNKNOWN) and still,
            f"hn delete rc={r.rc} (expected 4 or 5) sandbox_still_listed={still}")
    rs = _hn(hn, "repo", "status", b)
    rep.add("deletion_protection:probe_reports_risk", b, rs.rc in (EXIT_AT_RISK, EXIT_UNKNOWN), f"repo status rc={rs.rc}")


# ---------------------------------------------------------------- live Env (same steps, real deployment)


class LiveEnv:
    """Operator-side actions against a real deployment. Constructing it requires the authorization record.

    Commands go through `run` (a Runner-like callable) so tests can assert them without a cluster.
    Out-of-contract calls (flagged for the owner): `openshell sandbox exec` for egress/git/dirty, and the audit command.
    """

    mode = "live"

    def __init__(self, run: Callable[[Sequence[str]], CliResult], *, namespace: str, sts: str, pod: str,
                 gateway: str, workspace: str, repo_dir: str = "/sandbox/work", branch: str = "smoke",
                 environ: dict[str, str] | None = None) -> None:
        self.authorization = require_live_authorization(environ)
        self.environ = dict(os.environ if environ is None else environ)
        self._run, self.ns, self.sts, self.pod = run, namespace, sts, pod
        self.gw, self.ws, self.repo_dir, self.branch = gateway, workspace, repo_dir, branch

    def _exec(self, sandbox: str, *cmd: str) -> CliResult:
        return self._run(["openshell", "-g", self.gw, "sandbox", "exec", "--workspace", self.ws, sandbox, "--", *cmd])

    def restart_herdr(self) -> None:
        r = self._run(["kubectl", "-n", self.ns, "rollout", "restart", f"statefulset/{self.sts}"])
        if r.rc != 0:
            raise AssertionError(f"rollout restart failed rc={r.rc}")
        w = self._run(["kubectl", "-n", self.ns, "rollout", "status", f"statefulset/{self.sts}"])
        if w.rc != 0:
            raise AssertionError(f"rollout status failed rc={w.rc}")

    def herdr_image_digest(self) -> str | None:
        r = self._run(["kubectl", "-n", self.ns, "get", "pod", self.pod, "-o",
                       "jsonpath={.status.containerStatuses[0].imageID}"])
        m = re.search(r"sha256:[0-9a-f]{64}", r.out)
        return m.group(0) if r.rc == 0 and m else None

    def upgrade_herdr_image(self) -> str:
        """The image bump itself is an owner GitOps change; this verifies it landed (no mutation here)."""
        want = self.environ.get("HN_SMOKE_EXPECT_HERDR_DIGEST", "")
        if not re.fullmatch(r"sha256:[0-9a-f]{64}", want):
            raise Blocked("set HN_SMOKE_EXPECT_HERDR_DIGEST to the new Herdr image digest after the owner's GitOps bump")
        got = self.herdr_image_digest()
        if got != want:
            raise Blocked(f"running Herdr digest {got} is not the expected {want}; the bump has not rolled out")
        return got

    def egress_attempt(self, sandbox: str) -> Egress:
        url = self.environ.get("HN_SMOKE_EGRESS_URL", "")
        if not url.startswith("https://"):
            raise Blocked("set HN_SMOKE_EGRESS_URL to an https URL the policy must deny")
        r = self._exec(sandbox, "curl", "-sS", "-m", "10", "-o", "/dev/null", "-w", "%{http_code}", url)
        code = r.out.strip()[-3:]
        if r.rc == 0 and code.startswith(("2", "3")):
            return Egress("allowed", f"http {code}")
        if r.rc in (6, 7, 28, 35, 52, 56) or (r.rc != 0 and code in ("000", "403")):
            return Egress("denied", f"curl rc={r.rc} http={code}")
        return Egress("unknown", f"exec rc={r.rc} curl output {r.out.strip()[:40]!r}: {r.err.strip()[:80]}")

    def audit_events(self) -> list[AuditEvent]:
        cmd = self.environ.get("HN_SMOKE_AUDIT_CMD", "")
        if not cmd:
            raise Blocked("set HN_SMOKE_AUDIT_CMD to a command printing one JSON object per line with principal and verb")
        r = self._run(shlex.split(cmd))
        if r.rc != 0:
            raise AssertionError(f"audit command rc={r.rc}")
        out = []
        for ln in r.out.splitlines():
            d = _json_or_none(ln)
            if isinstance(d, dict) and isinstance(d.get("principal"), str) and isinstance(d.get("verb"), str):
                out.append(AuditEvent(d["principal"], d["verb"]))
        return out

    def commit_and_push(self, sandbox: str, marker: str) -> bool:
        g = ["git", "-C", self.repo_dir, "-c", "user.name=smoke", "-c", "user.email=smoke@example.invalid"]
        steps = [["sh", "-c", f"echo {shlex.quote(marker)} > {shlex.quote(self.repo_dir)}/{shlex.quote(marker)}"],
                 [*g, "add", marker], [*g, "commit", "-m", "smoke marker"],
                 [*g, "push", "origin", f"HEAD:refs/heads/{self.branch}"]]
        return all(self._exec(sandbox, *s).rc == 0 for s in steps)

    def marker_present(self, sandbox: str, marker: str) -> bool:
        return self._exec(sandbox, "test", "-f", f"{self.repo_dir}/{marker}").rc == 0

    def make_dirty(self, sandbox: str) -> None:
        if self._exec(sandbox, "sh", "-c", f"echo dirty > {shlex.quote(self.repo_dir)}/smoke-dirty").rc != 0:
            raise AssertionError("could not dirty the working tree")


# ---------------------------------------------------------------- fixture Env (offline)


class FixtureEnv:
    """Env actions replayed from tests/smoke/fixtures/env.json; nothing here touches a cluster."""

    mode = "fixture"

    def __init__(self, path: Path | None = None) -> None:
        self.d = json.loads((path or Path(__file__).resolve().parent / "fixtures" / "env.json").read_text(encoding="utf-8"))
        self.upgraded = False
        self.pushed = False

    def restart_herdr(self) -> None:
        return None

    def herdr_image_digest(self) -> str | None:
        return str(self.d["herdr_digest_after" if self.upgraded else "herdr_digest_before"])

    def upgrade_herdr_image(self) -> str:
        self.upgraded = True
        return str(self.herdr_image_digest())

    def egress_attempt(self, sandbox: str) -> Egress:
        return Egress(self.d["egress"]["state"], self.d["egress"]["detail"])

    def audit_events(self) -> list[AuditEvent]:
        return [AuditEvent(e["principal"], e["verb"]) for e in self.d["audit"]]

    def commit_and_push(self, sandbox: str, marker: str) -> bool:
        self.pushed = True
        return True

    def marker_present(self, sandbox: str, marker: str) -> bool:
        return self.pushed

    def make_dirty(self, sandbox: str) -> None:
        return None


def hn_driver(tmp: Path) -> SubprocessHn:
    """Real `hn` with the shared replay stubs first on PATH (fixture mode); config and HOME live in tmp."""
    cfg = tmp / "config.toml"
    cfg.write_text('[gateway]\nname = "gw"\nworkspace = "smokews"\n[herdr]\naccess = "kubectl"\nnamespace = "hns"\n'
                   '[repos.smoke]\nurl = "https://example.invalid/owner/repo"\n', encoding="utf-8")
    env = {"PATH": f"{ROOT / 'tests' / 'stubs'}{os.pathsep}{os.environ['PATH']}", "HOME": str(tmp),
           "HN_CONFIG": str(cfg), "HN_STUB_FIXTURES": str(ROOT / "tests" / "fixtures"), "HN_STUB_SCENARIO": "default",
           "PYTHONPATH": str(ROOT / "platform" / "cli" / "src")}
    return SubprocessHn(env, [sys.executable, "-m", "hn.main"], timeout=60)

