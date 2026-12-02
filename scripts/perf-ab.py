#!/usr/bin/env python3
"""Build isolated VIctory variants and compare their presents on Windows."""

import argparse
import csv
import hashlib
import itertools
import json
import math
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import sys
import time

BASE = "b4a86dcc5d8efbed8be8d54840b32b4cc2b748e9"
# (starting commit, optional single patch). The full endpoints also expose
# interactions which won't appear when each patch is applied on its own.
VARIANTS = {
    "04": (BASE, None),
    "shadow-journal": (BASE, "833d4f3e4289bea486252678bf3ec961bc50e549"),
    "descriptor-writers": (BASE, "868e416bc9f6942036f85d4e85f65b1bf8816ad5"),
    "list-plan": (BASE, "260ca946c6f1094f489817c59ee1778a97e90934"),
    "texture-census": (BASE, "9479e682cd925f374aa1bef4afa59e8861d4e4a2"),
    "watch-batches": (BASE, "f08d39bbe1b9792412937830b9c776302f17cb97"),
    "05": ("868e416bc9f6942036f85d4e85f65b1bf8816ad5", None),
    "06": ("f08d39bbe1b9792412937830b9c776302f17cb97", None),
}
FG_OFF = dict.fromkeys(("VICTORY_FRAMEGEN", "VICTORY_FSR_FRAMEGEN", "VICTORY_FRAMEGEN_X"), "0")
LOG_FIELDS = {
    "cpu_submit_ms": r"submitting thread: ([\d.]+) ms in its submissions",
    "list_steps_ms": r"([\d.]+) in the lists' steps",
    "refresh_ms": r"\(refreshes ([\d.]+) in",
    "heap_wait_ms": r"at the end ([\d.]+) waiting for the heaps",
    "queue_empty_ms": r"nothing of ours queued ([\d.]+)",
    "queue_empty_while_submitting_ms": r"([\d.]+) ms of that while the submitting thread was working",
    "descriptor_slots": r"(\d+) slots looked at",
    "texture_worker_sum_ms": r"texture refreshes per frame, all threads: ([\d.]+)",
    "descriptor_range_publications": r"\(([\d.]+) range publications\)",
    "compare_passes": r"(\d+) compare passes",
    "draws_per_frame": r"([\d.]+) draws/frame, dropped",
    "draws_without_pipeline_per_frame": r"dropped ([\d.]+) without a host pipeline",
    "indirect_drops_per_frame": r"without a host pipeline \([^)]*\) and ([\d.]+) indirect",
    "frame_window_median_ms": r"frame times: \d+ frames, median ([\d.]+)",
    "frame_window_p95_ms": r"frame times: .*? p95 ([\d.]+)",
    "frame_window_p99_ms": r"frame times: .*? p99 ([\d.]+)",
    "texture_copy_mb_per_frame": r"textures [\d.]+ ms ([\d.]+) MB;",
    "shader_copy_back_mb_per_frame": r"[\d.]+ copying back ([\d.]+) MB",
}


def run(*command, cwd=None, env=None, capture=False, timeout=None):
    return subprocess.run(command, cwd=cwd, env=env, check=True, text=True,
                          capture_output=capture, timeout=timeout).stdout


def git(cwd, *args):
    return run("git", *args, cwd=cwd, capture=True).strip()


def save(path, value):
    path.write_text(json.dumps(value, indent=2, allow_nan=False) + "\n", encoding="utf-8")


def load(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def prepare(args):
    repo = Path(git(Path.cwd(), "rev-parse", "--show-toplevel"))
    output = args.output.resolve()
    if output.is_relative_to(repo):
        raise ValueError("Choose an output directory outside the source checkout")
    output.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, CARGO_TARGET_DIR=str(output / "target"), CARGO_INCREMENTAL="0")
    manifest = output / "builds.json"
    builds = load(manifest) if manifest.exists() else {}
    sdk = args.agility.resolve() if args.agility else None
    if sdk and not (sdk / "D3D12Core.dll").is_file():
        raise ValueError("--agility must contain D3D12Core.dll")
    variants = dict.fromkeys(["04", *args.variants])
    for name in variants:
        start, patch = VARIANTS[name]
        git(repo, "cat-file", "-e", start + "^{commit}")
        if patch:
            git(repo, "cat-file", "-e", patch + "^{commit}")
        tree = output / "sources" / name
        tree.parent.mkdir(exist_ok=True)
        if tree.exists():
            if name not in builds or git(tree, "rev-parse", "HEAD") != start:
                raise ValueError(f"{tree} already exists without the expected checkout and manifest")
            git(tree, "diff", "--quiet")
            if git(tree, "write-tree") != builds[name]["tree"] or git(tree, "ls-files", "--others", "--exclude-standard"):
                raise ValueError(f"{tree} differs from its recorded source tree")
        else:
            print(f"Preparing {name}", flush=True)
            git(repo, "worktree", "add", "--detach", str(tree), start)
            if patch:
                if name == "watch-batches":
                    # The commit also tests list-plan. Apply its independent
                    # runtime change without pulling in that test dependency.
                    diff = subprocess.check_output(
                        ["git", "diff", "--binary", patch + "^", patch, "--", "crates/victory-gpu/src/watch.rs"],
                        cwd=tree,
                    )
                    if not diff:
                        raise ValueError("Missing watch-batches patch")
                    subprocess.run(["git", "apply", "--index"], cwd=tree, input=diff, check=True)
                else:
                    git(tree, "cherry-pick", "--no-commit", patch)
            builds[name] = {"start": start, "patch": patch, "tree": git(tree, "write-tree")}
            save(manifest, builds)
        if args.source_only:
            continue
        if os.name != "nt" and args.target is None:
            raise ValueError("Pass --source-only or choose a Windows --target with a configured linker")
        cargo_options = ["--locked", "--release"]
        if args.target:
            cargo_options += ["--target", args.target]
        for feature in args.features:
            cargo_options += ["--features", feature]
        rust = run("rustc", "-vV", cwd=tree, env=env, capture=True).strip()
        run("cargo", "build", "-p", "victory", *cargo_options, cwd=tree, env=env)
        if args.test:
            run("cargo", "test", "--no-fail-fast", "-p", "victory-gpu", *cargo_options, cwd=tree, env=env)
        product = output / "target"
        if args.target:
            product /= args.target
        product /= "release"
        binary_dir = output / "builds" / name
        binary_dir.mkdir(parents=True, exist_ok=True)
        binary = binary_dir / "victory.exe"
        shutil.copy2(product / "victory.exe", binary)
        # Repeated preparations may reuse the same SDK, but require a new
        # output root to change the SDK contents for an existing variant.
        sdk_files = {} if sdk is None else {p.name: digest(p) for p in sdk.glob("*.dll")}
        local_sdk = binary_dir / "D3D12"
        if local_sdk.exists():
            existing = {p.name: digest(p) for p in local_sdk.glob("*.dll")}
            if existing != sdk_files:
                raise ValueError(f"{local_sdk} differs from the requested SDK")
        elif sdk:
            shutil.copytree(sdk, local_sdk)
        builds[name].update(binary=str(binary.relative_to(output)), sha256=digest(binary),
                            compiler=rust, options=cargo_options, sdk=sdk_files,
                            rustflags={k: env[k] for k in ("RUSTFLAGS", "CARGO_ENCODED_RUSTFLAGS") if k in env})
        save(manifest, builds)
    print(manifest)


def distribution(times):
    times = sorted(times)
    if not times:
        raise ValueError("No complete present intervals")
    count = len(times)
    tail = times[-math.ceil(count / 100):]
    return {
        "intervals": count,
        "fps_mean": 1000 / statistics.mean(times),
        "fps_median_equivalent": 1000 / statistics.median(times),
        "fps_1pct_low": 1000 / statistics.mean(tail),
        "median_ms": statistics.median(times),
        "p95_ms": times[math.ceil(0.95 * count) - 1],
        "p99_ms": times[math.ceil(0.99 * count) - 1],
        "max_ms": times[-1],
    }


def presents(path, pid, duration, swapchain=None):
    with path.open(newline="", encoding="utf-8-sig") as file:
        csv_rows = csv.DictReader(file)
        # PresentMon 2.x writes "msBetweenPresents" in v1 mode;
        # older exporters have used "MsBetweenPresents".
        headers = {name.casefold(): name for name in csv_rows.fieldnames or ()}
        needed = {"processid", "swapchainaddress", "runtime", "timeinseconds", "dropped", "msbetweenpresents"}
        if not needed.issubset(headers):
            raise ValueError("PresentMon CSV must use v1 metrics with display tracking")
        chains = {}
        for record in csv_rows:
            row = {name: record[headers[name]] for name in needed}
            if row["processid"] == str(pid) and row["runtime"].casefold() == "dxgi":
                chains.setdefault(row["swapchainaddress"], []).append(row)
    if not chains:
        raise ValueError("No DXGI presents captured for the launched PID")
    if swapchain is None:
        ordered = sorted(chains, key=lambda address: len(chains[address]), reverse=True)
        swapchain = ordered[0]
        if len(ordered) > 1 and len(chains[ordered[1]]) * 4 >= len(chains[swapchain]):
            raise ValueError(f"Multiple substantial swap chains: {[(a, len(chains[a])) for a in ordered]}")
    if swapchain not in chains:
        raise ValueError(f"Swap chain {swapchain} not in CSV")
    rows = chains[swapchain]
    timestamps = [float(row["timeinseconds"]) for row in rows]
    if any(not math.isfinite(t) for t in timestamps) or any(b <= a for a, b in itertools.pairwise(timestamps)):
        raise ValueError("Invalid or non-monotone present timestamps")
    coverage = timestamps[-1] - timestamps[0]
    if coverage < duration * 0.9 or coverage > duration * 1.1:
        raise ValueError(f"Incomplete or unexpected capture duration: {coverage:.1f} s")
    # The first row can refer to an interval beginning before ETW recording.
    # Dropped presents are retained here and tabulated separately.
    times = [float(row["msbetweenpresents"]) for row in rows[1:]]
    if any(not math.isfinite(t) or t <= 0 for t in times):
        raise ValueError("Invalid frametime in the selected swap chain")
    if any(row["dropped"] not in ("0", "1") for row in rows):
        raise ValueError("Invalid drop flag in the selected swap chain")
    if not math.isclose(sum(times) / 1000, coverage, rel_tol=0.01, abs_tol=0.05):
        raise ValueError("Present intervals and captured timestamps disagree")
    return dict(distribution(times), coverage_s=coverage, swapchain=swapchain,
                chain_counts={key: len(samples) for key, samples in chains.items()},
                dropped_presents=sum(row["dropped"] == "1" for row in rows))


def log_metrics(text):
    result = {}
    for key, pattern in LOG_FIELDS.items():
        values = [float(value) for value in re.findall(pattern, text)]
        if values:
            result[key] = {"windows": len(values), "median": statistics.median(values), "max": max(values)}
    budgets = re.findall(r"the card (\d+) MB in use of a budget of (\d+) MB", text)
    if budgets:
        result["local_peak_over_budget_reported_mb"] = max(int(used) - int(budget) for used, budget in budgets)
    shader_cache = re.findall(r"shaders from the cache and translated so far hits=(\d+) misses=(\d+)", text)
    if shader_cache:
        hits, misses = map(int, shader_cache[-1])
        result["shader_cache_last_cumulative_sample"] = {"hits": hits, "misses": misses}
    frames = re.findall(r"frame times: (\d+) frames", text)
    if frames:
        result["frames_in_logged_windows"] = sum(map(int, frames))
    return result


def launch_env(profile, session, data):
    env = {key: value for key, value in os.environ.items()
           if not key.upper().startswith("VICTORY_") and key.upper() not in ("RUST_LOG", "RUST_BACKTRACE")}
    env.update(profile["env"])
    env.update(FG_OFF, VICTORY_CACHE_DIR=profile["cache"], VICTORY_DATA_DIR=str(data),
               VICTORY_CONFIG=str(session / "victory.toml"))
    return env


def run_trial(args, profile, session, name, build, directory, order):
    binary = args.output / build["binary"]
    if digest(binary) != build["sha256"]:
        raise ValueError(f"{binary} differs from builds.json")
    sdk = {path.name: digest(path) for path in (binary.parent / "D3D12").glob("*.dll")}
    if sdk != build["sdk"]:
        raise ValueError(f"Agility SDK for {name} differs from builds.json")
    directory.mkdir()
    data = directory / "data"
    shutil.copytree(profile["data_seed"], data)
    log = directory / "runtime.log"
    env = launch_env(profile, session, data)
    command = [str(binary), "run", str(args.workload), "--console", profile["console"], "--execute"]
    print(f"\n{directory.name}: load the specified scene and follow the saved route. "
          f"Recording starts {args.warmup}s after Enter. Refocus the game before then.", flush=True)
    with log.open("wb", buffering=0) as stream:
        process = subprocess.Popen(command, cwd=session, env=env, stdout=stream, stderr=subprocess.STDOUT)
        try:
            input("Press Enter once the scene is ready: ")
            monitor = [str(args.presentmon), "--process_id", str(process.pid), "--v1_metrics",
                       "--no_console_stats", "--timed", str(args.seconds), "--terminate_after_timed",
                       "--terminate_on_proc_exit", "--output_file", str(directory / "presents.csv")]
            save(directory / "run.json", dict(variant=name, order=order, pid=process.pid, build=build,
                                              command=command, presentmon=monitor,
                                              config_sha256=digest(session / "victory.toml"),
                                              effective_env={k: v for k, v in env.items() if k.startswith("VICTORY_")}))
            time.sleep(args.warmup)
            if process.poll() is not None:
                raise ValueError(f"VIctory exited with code {process.returncode} before capture. See {log}")
            # Start ETW after recording the log byte offset. The initial wait
            # is handled above to exclude warm-up telemetry from this window.
            offset = log.stat().st_size
            run(*monitor, timeout=args.seconds + 20)
            ended = log.stat().st_size
            if process.poll() is not None:
                raise ValueError(f"VIctory exited with code {process.returncode} during capture. See {log}")
        finally:
            if process.poll() is None:
                print("Close the game normally to finish this trial.", flush=True)
                process.wait(timeout=180)
    with log.open("rb") as stream:
        stream.seek(offset)
        telemetry = stream.read(ended - offset).decode("utf-8", errors="replace")
    full_log = log.read_text(encoding="utf-8", errors="replace")
    errors = re.findall(r"^.*(?:E_OUTOFMEMORY|DXGI_ERROR_DEVICE_(?:REMOVED|HUNG|RESET)|0x887[aA]000[567]|0x8007000[eE]).*$",
                        full_log, flags=re.MULTILINE | re.IGNORECASE)
    visual = input("Same route, image intact, stable run? [y/N]: ").strip().lower() == "y"
    metrics = presents(directory / "presents.csv", process.pid, args.seconds)
    result = dict(variant=name, order=order, present=metrics, telemetry=log_metrics(telemetry),
                  validation_ok=visual and process.returncode == 0 and not errors,
                  runtime_exit_code=process.returncode, relevant_errors=errors)
    save(directory / "result.json", result)
    print(json.dumps(result["present"], indent=2))
    if not result["validation_ok"]:
        raise ValueError(f"Trial marked invalid. Evidence retained in {directory}")


def capture(args):
    if os.name != "nt":
        raise ValueError("Live PresentMon capture runs on Windows")
    args.output = args.output.resolve()
    args.presentmon = args.presentmon.resolve(strict=True)
    args.workload = args.workload.resolve(strict=True)
    config, preset = args.config.resolve(strict=True), args.preset.resolve(strict=True)
    profile = load(preset)
    if profile["console"] not in ("series-s", "series-x"):
        raise ValueError("Set console to series-s or series-x in the preset")
    if not all(name.startswith("VICTORY_") and name.isupper() and isinstance(value, str)
               for name, value in profile["env"].items()):
        raise ValueError("Preset env must contain uppercase VICTORY_* keys and string values")
    for key in ("cache", "data_seed"):
        profile[key] = str((preset.parent / profile[key]).resolve(strict=True))
        if not Path(profile[key]).is_dir():
            raise ValueError(f"{key} must name a directory")
    builds = load(args.output / "builds.json")
    first = builds["04"]
    second = builds[args.variant]
    for key in ("compiler", "options", "sdk", "rustflags"):
        if first[key] != second[key]:
            raise ValueError(f"Baseline and candidate disagree on {key}")
    session = (args.output / "sessions" / args.label).resolve()
    if session.parent != (args.output / "sessions").resolve():
        raise ValueError("Use a single directory name for --label")
    if any(session.is_relative_to(Path(profile[key])) for key in ("cache", "data_seed")):
        raise ValueError("Trial output must be outside the cache and save seed")
    session.mkdir(parents=True)
    shutil.copy2(config, session / "victory.toml")
    hardware = run("powershell.exe", "-NoProfile", "-Command",
                   "@{CPU=@(Get-CimInstance Win32_Processor | Select-Object Name,NumberOfCores,NumberOfLogicalProcessors);"
                   "GPU=@(Get-CimInstance Win32_VideoController | Select-Object Name,DriverVersion);"
                   "OS=Get-CimInstance Win32_OperatingSystem | Select-Object Version,BuildNumber,TotalVisibleMemorySize}"
                   " | ConvertTo-Json -Depth 4 -Compress", capture=True, timeout=30)
    save(session / "session.json", dict(profile=profile, scenario=args.scenario,
         seconds=args.seconds, warmup=args.warmup, workload_sha256=digest(args.workload),
         presentmon_sha256=digest(args.presentmon), config_sha256=digest(config),
         effective_switches=dict(profile["env"], **FG_OFF), hardware=json.loads(hardware), variant=args.variant))
    for index in range(args.pairs):
        order = ["04", args.variant] if index % 2 == 0 else [args.variant, "04"]
        for name in order:
            run_trial(args, profile, session, name, builds[name], session / f"{index + 1:02d}-{name}", order)
    report(session)


def report(session):
    metadata = load(session / "session.json")
    variant = metadata["variant"]
    pairs = []
    delta_keys = ("fps_mean", "fps_median_equivalent", "fps_1pct_low",
                  "median_ms", "p95_ms", "p99_ms", "dropped_presents")
    for path in sorted(session.glob("??-04/result.json")):
        other = session / f"{path.parent.name[:2]}-{variant}" / "result.json"
        if not other.exists():
            continue
        base, candidate = load(path), load(other)
        if not (base["validation_ok"] and candidate["validation_ok"]):
            continue
        pairs.append(dict(
            trial=path.parent.name[:2],
            order=base["order"],
            baseline=base["present"],
            candidate=candidate["present"],
            delta={key: candidate["present"][key] - base["present"][key] for key in delta_keys},
        ))
    if not pairs:
        raise ValueError("No complete valid baseline/candidate pairs")
    summary = {
        "valid_pairs": len(pairs),
        "candidate": variant,
        "pairs": pairs,
        "median_delta": {key: statistics.median(row["delta"][key] for row in pairs) for key in delta_keys},
        "all_candidate_p95_at_most_33_33_ms": all(row["candidate"]["p95_ms"] <= 33.33 for row in pairs),
    }
    save(session / "comparison.json", summary)
    print(json.dumps(summary, indent=2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    build = commands.add_parser("prepare")
    build.add_argument("--output", type=Path, required=True)
    build.add_argument("--variants", nargs="+", choices=VARIANTS, default=list(VARIANTS))
    build.add_argument("--source-only", action="store_true")
    build.add_argument("--agility", type=Path)
    build.add_argument("--target")
    build.add_argument("--features", action="append", default=[])
    build.add_argument("--test", action="store_true")
    live = commands.add_parser("capture")
    for param in ("output", "presentmon", "workload", "preset", "config"):
        live.add_argument("--" + param, type=Path, required=True)
    live.add_argument("--label", required=True)
    live.add_argument("--scenario", required=True)
    live.add_argument("--variant", choices=[name for name in VARIANTS if name != "04"], required=True)
    live.add_argument("--seconds", type=int, default=120)
    live.add_argument("--warmup", type=int, default=30)
    live.add_argument("--pairs", type=int, choices=range(1, 21), default=4, metavar="1..20")
    summary = commands.add_parser("report")
    summary.add_argument("session", type=Path)
    audit = commands.add_parser("audit-log", help="Summarize existing runtime logs without mixing session percentiles")
    audit.add_argument("logs", nargs="+", type=Path)
    args = parser.parse_args()
    try:
        if args.command == "prepare":
            prepare(args)
        elif args.command == "capture":
            if args.seconds < 30 or args.warmup < 10:
                raise ValueError("Capture at least 30 s with a warm-up of at least 10 s")
            capture(args)
        elif args.command == "report":
            report(args.session)
        else:
            for path in args.logs:
                text = path.read_text(encoding="utf-8-sig", errors="replace")
                print(json.dumps({"log": str(path), "lines": len(text.splitlines()), "telemetry": log_metrics(text)}, indent=2))
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(f"Performance validation: {error}", file=sys.stderr)
        if isinstance(error, subprocess.CalledProcessError) and error.stderr:
            print(error.stderr.strip(), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
