"""Local-only, disposable Supabase database for the Trip App harness."""
from contextlib import contextmanager, nullcontext
from pathlib import Path
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import tomllib
import uuid

LABEL = "com.supabase.cli.project"
ROOT = Path(__file__).resolve().parent.parent


def command(*args, env=None, cwd=None, capture=False, check=True):
    return subprocess.run(
        args, env=env, cwd=cwd, check=check, text=True,
        stdout=subprocess.PIPE if capture else None,
    ).stdout


@contextmanager
def free_port():
    # Keep a reservation for this harness until cleanup. The socket itself must
    # be released before Docker binds. Docker fails safely if another program
    # takes the port in that interval; do not connect to whatever is there.
    for _ in range(32):
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
            reservation = Path(tempfile.gettempdir()) / f"trip-harness-port-{port}"
            try:
                reservation.mkdir(mode=0o700)
            except FileExistsError:
                continue
        try:
            yield port
        finally:
            reservation.rmdir()
        return
    raise RuntimeError("Could not reserve a host port for the disposable database")


def make_project(repo, workdir, project, port, api_port=None):
    source = repo / "supabase"
    target = workdir / "supabase"
    target.mkdir()
    # Never copy .env, project linking metadata, or a running stack's state.
    for name in ("migrations", "tests"):
        shutil.copytree(source / name, target / name, symlinks=True)
        if any(path.is_symlink() for path in (target / name).rglob("*")):
            raise RuntimeError(f"Symlinks are not supported in supabase/{name}")
    config = (source / "config.toml").read_text(encoding="utf-8")
    config, count = re.subn(r'^project_id\s*=.*$', f'project_id = "{project}"', config, flags=re.M)
    config, db_count = re.subn(
        r'(\[db\][^\[]*?^port\s*=\s*)\d+', rf'\g<1>{port}', config,
        flags=re.M,
    )
    if api_port is not None:
        config, api_count = re.subn(
            r'(\[api\][^\[]*?^port\s*=\s*)\d+', rf'\g<1>{api_port}', config, flags=re.M
        )
        if api_count != 1:
            raise RuntimeError("Unable to isolate the Supabase API port")
        # Browser tests need the gateway, Auth, REST, Storage and Realtime;
        # they do not need developer tools that open additional host ports.
        for section in ("studio", "local_smtp", "analytics", "edge_runtime"):
            config, count = re.subn(
                rf'(\[{section}\][^\[]*?^enabled\s*=\s*)true', r'\g<1>false',
                config, flags=re.M,
            )
            if count != 1:
                raise RuntimeError(f"Unable to disable unused Supabase service: {section}")
    parsed = tomllib.loads(config)
    if (count, db_count) != (1, 1) or parsed["project_id"] != project or parsed["db"]["port"] != port:
        raise RuntimeError("Unable to isolate Supabase project and database port")
    (target / "config.toml").write_text(config, encoding="utf-8")
    roles = source / "roles.sql"
    if roles.is_file() and not roles.is_symlink():
        shutil.copyfile(roles, target / "roles.sql")


def local_env(workdir):
    env = {
        k: v for k, v in os.environ.items()
        if not k.startswith(("SUPABASE_", "PG", "POSTGRES_"))
    }
    env.update(
        DO_NOT_TRACK="1",
        SUPABASE_TELEMETRY_DISABLED="1",
        SUPABASE_HOME=str(workdir / "cli-home"),
    )
    # Preserve a local Docker Desktop/Engine context, never use a remote daemon.
    context = command("docker", "context", "show", env=env, capture=True).strip()
    endpoint = command(
        "docker", "context", "inspect", context, "--format", "{{.Endpoints.docker.Host}}",
        env=env, capture=True,
    ).strip()
    if not endpoint.startswith(("unix://", "npipe://")) or (
        env.get("DOCKER_HOST") and not env["DOCKER_HOST"].startswith(("unix://", "npipe://"))
    ):
        raise RuntimeError("The database harness requires a local Docker Unix socket or named pipe")
    return env


class Database:
    def __init__(self, workdir, project, port, env):
        self.workdir, self.project, self.port, self.env = workdir, project, port, env
        self.network = "supabase_network_" + project
        self.container = "supabase_db_" + project

    def docker(self, *args, **kwargs):
        return command("docker", *args, env=self.env, cwd=self.workdir, **kwargs)

    def supabase(self, *args, capture=False):
        return command(
            "supabase", "--workdir", str(self.workdir), "--network-id", self.network,
            *args, env=self.env, cwd=self.workdir, capture=capture,
        )

    def check_binding(self):
        owner = self.docker(
            "inspect", "--format", '{{index .Config.Labels "com.supabase.cli.project"}}',
            self.container, capture=True,
        ).strip()
        binding = self.docker("port", self.container, "5432/tcp", capture=True).strip()
        if owner != self.project or binding != f"127.0.0.1:{self.port}":
            raise RuntimeError(f"Unexpected owner or non-loopback binding for {self.container}")

    def verify(self):
        self.supabase("db", "reset", "--local", "--no-seed")
        self.check_binding()
        self.supabase("test", "db", "--local")
        self.supabase("db", "lint", "--local", "--schema", "public", "--level", "warning", "--fail-on", "error")

    def resources(self):
        filters = ("--filter", f"label={LABEL}={self.project}", "--quiet")
        return [
            self.docker(*args, *filters, capture=True).strip()
            for args in (("ps", "--all"), ("volume", "ls"), ("network", "ls"))
        ]


@contextmanager
def isolated_db(repo, web=False):
    with tempfile.TemporaryDirectory(prefix="trip-db-") as tmp, free_port() as port, (
        free_port() if web else nullcontext()
    ) as api_port:
        workdir = Path(tmp).resolve()
        project = "trip-h-" + uuid.uuid4().hex[:20]
        env = local_env(workdir)
        make_project(repo, workdir, project, port, api_port)
        db = Database(workdir, project, port, env)
        db.api_port = api_port
        db.docker(
            "network", "create", "--driver", "bridge",
            "--opt", "com.docker.network.bridge.host_binding_ipv4=127.0.0.1",
            "--label", f"{LABEL}={project}", db.network, capture=True,
        )
        print(f"Disposable Supabase database {project} on 127.0.0.1:{port}", flush=True)
        failed = True
        try:
            if web:
                db.supabase("start", "--exclude", "inbucket", capture=True)
                binding = db.docker("port", "supabase_kong_" + project, capture=True)
                if not any(line.endswith(f" -> 127.0.0.1:{api_port}") for line in binding.splitlines()) or not all(
                    " -> 127.0.0.1:" in line for line in binding.splitlines()
                ):
                    raise RuntimeError("Supabase gateway did not bind to its reserved loopback port")
            else:
                db.supabase("db", "start")
            db.check_binding()
            yield db
            failed = False
        finally:
            try:
                db.supabase("stop", "--no-backup")
                if any(db.resources()):
                    raise RuntimeError(f"Docker resources remain for {db.project}")
            except (RuntimeError, subprocess.CalledProcessError) as error:
                print(f"Cleanup failed for {db.project}: {error}", file=sys.stderr)
                if not failed:
                    raise


def main():
    try:
        with isolated_db(ROOT) as db:
            db.verify()
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        print(f"Database verification failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    # Make CI termination take the same cleanup path as Ctrl-C.
    import signal

    def terminate(_signum, _frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, terminate)
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
