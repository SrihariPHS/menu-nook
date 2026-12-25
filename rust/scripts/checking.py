"""Build and identify the one program allowed to act out checks."""
import json
import os
from pathlib import Path
import subprocess
import tempfile


def build():
    root = Path(__file__).resolve().parents[1]
    target = root / "target/check"
    subprocess.run(["cargo", "build", "-j4", "-q", "-p", "nook", "--features", "check",
                    "--target-dir", target], cwd=root, check=True, timeout=600)
    app = target / "debug/Nook"
    with tempfile.TemporaryDirectory() as folder:
        env = dict(os.environ, NOOK_DATA=folder, NOOK_PREFS=f"app.nook.probe.{os.getpid()}")
        probe = subprocess.run([app, "--check-build"], env=env, capture_output=True, timeout=5)
        if probe.returncode or probe.stdout != b"Nook check\n":
            raise SystemExit(f"Refusing to run {app}: not a checking build")
    return app


def check_link(path):
    # Only showing the window and filling in a draft are safe from a link.
    lines = path.read_text().splitlines()
    if not lines or lines[-1] != "gone":
        raise ValueError("incomplete Flick log")
    messages = [json.loads(line) for line in lines[:-1] if line != "gone"]
    if not messages or messages[0] != {"do": "hello", "version": 2}:
        raise ValueError("missing Flick hello")
    for m in messages:
        if not isinstance(m, dict):
            raise ValueError("invalid Flick request")
        if m in ({"do": "hello", "version": 2}, {"do": "opened"}, {"do": "front", "on": True},
                 {"do": "front", "on": False}):
            continue
        if (set(m) == {"do", "text", "number"} and m["do"] == "draft"
                and isinstance(m["text"], str) and type(m["number"]) is int):
            continue
        return m
    return None


def run_checks(folder):
    import asyncio
    import signal
    import sys

    app = build()
    subprocess.run(["scripts/check.sh", "--cases", folder], check=True, timeout=30)
    fields = iter((folder / "cases").read_text().split("\0")[:-1])
    cases = []
    for count in fields:
        env = dict(os.environ)
        for key in ("SETTINGS", "THEN", "FLICK", "NOOK_CLIPSYNC"):
            value = next(fields)
            if value or key == "SETTINGS":
                env[key] = value
            else:
                env.pop(key, None)
        cases.append((env, [next(fields) for _ in range(int(count))]))

    async def worker(i, env, args):
        directory = folder / str(i)
        directory.mkdir()
        mine = f"app.nook.check.{os.getpid()}.{i}"
        # Each worker, including both launches and the stand-in, gets one deadline and one process group.
        with (directory / "log").open("w") as log:
            p = await asyncio.create_subprocess_exec(
                "scripts/check.sh", "--worker", directory, mine, app, *args, env=env,
                start_new_session=True, stdout=log, stderr=subprocess.STDOUT)
            try:
                code = await asyncio.wait_for(p.wait(), 55 if "THEN" in env else 30)
            except asyncio.TimeoutError:
                print("worker timed out", file=log)
                code = 1
            finally:
                try:
                    os.killpg(p.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                await asyncio.wait_for(p.wait(), 5)
                subprocess.run(["defaults", "delete", mine], capture_output=True, timeout=5)
        if not code and not (directory / "done").exists():
            print("worker exited without a result")
            code = 1
        if not code and env.get("FLICK") in ("link", "control"):
            try:
                sent = check_link(directory / "told")
                if env["FLICK"] == "link" and sent is not None:
                    raise ValueError(f"unexpected Flick request from a link: {sent}")
                if env["FLICK"] == "control" and (not sent or sent.get("do") != "submit"):
                    raise ValueError("missed a real Flick submission")
            except (ValueError, OSError) as error:
                print(error, flush=True)
                code = 1
        if code:
            print("WRONG", args[0], flush=True)
            for path in (directory / "log", directory / "said"):
                if path.exists():
                    print(path.read_text(), flush=True)
        else:
            print("ok   ", args[0], flush=True)
        return code == 0

    async def run():
        limit = int(os.environ.get("AT_ONCE", 6))
        if limit < 1:
            raise SystemExit("AT_ONCE must be positive")
        slots = asyncio.Semaphore(limit)
        task = asyncio.current_task()
        for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            asyncio.get_running_loop().add_signal_handler(sig, task.cancel)

        async def one(i, env, args):
            async with slots:
                return await worker(i, env, args)

        return await asyncio.gather(*(one(i, *case) for i, case in enumerate(cases)))

    good = sum(asyncio.run(run()))
    print(f"\n{good} right, {len(cases) - good} wrong")
    sys.exit(not cases or good != len(cases))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as run:
        run_checks(Path(run))
