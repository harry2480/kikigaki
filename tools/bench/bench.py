#!/usr/bin/env python3
"""文字起こし部品の速さ、メモリ、電池、熱を同じ条件で記録する。

使い方は docs/段階0測定手順.md を参照。標準ライブラリだけで動き、管理者権限は使わない。
"""

import argparse
import csv
import json
import math
import os
import re
import signal
import subprocess
import sys
import time
import wave
from datetime import datetime
from pathlib import Path

DEFAULT_OUT = Path.home() / "Kikigaki-bench"
SEGMENT_SECONDS = 30
MIB = 1024 * 1024
SAMPLE_FIELDS = [
    "time", "elapsed_s", "run", "rss_mib", "footprint_mib",
    "battery_percent", "power_source", "cpu_speed_limit", "thermal_note",
]


def wav_seconds(path):
    """16kHz、モノラル、16ビットのWAVだけを受け付け、長さ(秒)を返す。"""
    with wave.open(str(path), "rb") as w:
        actual = (w.getframerate(), w.getnchannels(), w.getsampwidth())
        if actual != (16000, 1, 2):
            raise ValueError(f"16kHz・モノラル・16ビットのWAVが必要です: {actual}")
        if w.getnframes() == 0:
            raise ValueError("音声が空です")
        return w.getnframes() / w.getframerate()


def parse_battery(text):
    """`pmset -g batt` の出力から (残量%, 電源) を返す。"""
    percent = re.search(r"(\d+)%", text)
    source = re.search(r"drawing from '([^']+)'", text)
    return (int(percent.group(1)) if percent else None, source.group(1) if source else None)


def parse_thermal(text):
    """`pmset -g therm` の出力から (CPU速度の上限%, 警告) を返す。"""
    limit = re.search(r"CPU_Speed_Limit\s*=\s*(\d+)", text)
    notes = [s.strip() for s in text.splitlines() if "warning level" in s.lower() and "no " not in s.lower()]
    return (int(limit.group(1)) if limit else None, " / ".join(notes) or None)


def parse_top_mem(text):
    """`top -stats pid,mem` の出力から pid ごとのメモリ(MiB)を返す。"""
    scale = {"B": 1 / MIB, "K": 1 / 1024, "M": 1, "G": 1024}
    found = re.findall(r"^\s*(\d+)\*?\s+([\d.]+)([BKMG])[+-]?\s*$", text, re.MULTILINE)
    return {int(pid): float(value) * scale[unit] for pid, value, unit in found}


def tree_from_ps(text, root):
    """`ps -axo pid,ppid,rss` の出力から root とその子孫の {pid: RSS(MiB)} を返す。"""
    rows = [tuple(map(int, line.split())) for line in text.splitlines() if len(line.split()) == 3 and line.split()[0].isdigit()]
    pids, grew = {root}, True
    while grew:
        added = {pid for pid, ppid, _ in rows if ppid in pids} - pids
        pids |= added
        grew = bool(added)
    return {pid: rss / 1024 for pid, _, rss in rows if pid in pids}


def output_of(command):
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


def sample(pid):
    tree = tree_from_ps(output_of(["ps", "-axo", "pid,ppid,rss"]), pid)
    row = {"rss_mib": round(sum(tree.values()), 1) if tree else None}
    if sys.platform == "darwin":
        if tree:
            args = [a for p in tree for a in ("-pid", str(p))]
            mem = parse_top_mem(output_of(["top", "-l", "1", *args, "-stats", "pid,mem"]))
            row["footprint_mib"] = round(sum(mem.values()), 1) if mem else None
        row["battery_percent"], row["power_source"] = parse_battery(output_of(["pmset", "-g", "batt"]))
        row["cpu_speed_limit"], row["thermal_note"] = parse_thermal(output_of(["pmset", "-g", "therm"]))
    return row


def peak(rows, key):
    values = [r[key] for r in rows if r.get(key) is not None]
    return max(values) if values else None


def summarize(name, audio_s, runs, rows, status):
    ok = [r for r in runs if r["exit_code"] == 0]
    per_segment = [r["wall_s"] / (audio_s / SEGMENT_SECONDS) for r in ok]
    batteries = [r["battery_percent"] for r in rows if r.get("battery_percent") is not None]
    limits = [r["cpu_speed_limit"] for r in rows if r.get("cpu_speed_limit") is not None]
    # 1回の実行が終わる直前の値は不安定なので、メモリの増え方は回ごとの最大値で比べる
    by_run = [peak([r for r in rows if r["run"] == run["run"]], "footprint_mib")
              or peak([r for r in rows if r["run"] == run["run"]], "rss_mib") for run in ok]
    by_run = [v for v in by_run if v is not None]
    return {
        "name": name,
        "status": status,
        "audio_seconds": round(audio_s, 2),
        "runs_ok": len(ok),
        "runs_failed": len(runs) - len(ok),
        "seconds_per_30s_mean": round(sum(per_segment) / len(per_segment), 3) if per_segment else None,
        "seconds_per_30s_worst": round(max(per_segment), 3) if per_segment else None,
        "peak_rss_mib": peak(rows, "rss_mib"),
        "peak_footprint_mib": peak(rows, "footprint_mib"),
        "memory_first_run_mib": by_run[0] if by_run else None,
        "memory_last_run_mib": by_run[-1] if by_run else None,
        "battery_start": batteries[0] if batteries else None,
        "battery_end": batteries[-1] if batteries else None,
        "min_cpu_speed_limit": min(limits) if limits else None,
    }


def stop(process):
    if process.poll() is None:
        os.killpg(process.pid, signal.SIGTERM)
        try:
            process.wait(5)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait()


def write_json(path, value):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    temporary.replace(path)


def run_command(args):
    audio = Path(args.audio).expanduser().resolve()
    audio_s = wav_seconds(audio)
    command = [part.replace("{audio}", str(audio)) for part in args.command]
    if command == args.command:
        raise ValueError("コマンドに {audio} がありません")
    if not re.fullmatch(r"[\w.-]+", args.name):
        raise ValueError("--name には文字、数字、. _ - だけを使ってください")

    out = Path(args.out).expanduser() / f"{datetime.now():%Y%m%d-%H%M%S}-{args.name}"
    out.mkdir(parents=True)
    write_json(out / "command.json", {"command": command, "minutes": args.minutes, "realtime": args.realtime})
    runs, rows, status, started = [], [], "完了", time.monotonic()
    process = None

    def save():
        write_json(out / "summary.json", {**summarize(args.name, audio_s, runs, rows, status), "runs": runs})

    # SIGTERMでもCtrl-Cと同じ後始末をする
    signal.signal(signal.SIGTERM, lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))
    with open(out / "samples.csv", "w", newline="", encoding="utf-8") as samples:
        writer = csv.DictWriter(samples, SAMPLE_FIELDS)
        writer.writeheader()

        def record(number, pid):
            row = {"time": datetime.now().isoformat(timespec="seconds"),
                   "elapsed_s": round(time.monotonic() - started, 1), "run": number, **sample(pid)}
            rows.append(row)
            writer.writerow(row)
            samples.flush()

        try:
            while True:
                number, run_started = len(runs) + 1, time.monotonic()
                with open(out / f"stdout-{number:03}.txt", "wb") as stdout, open(out / f"stderr-{number:03}.txt", "wb") as stderr:
                    process = subprocess.Popen(command, stdout=stdout, stderr=stderr, start_new_session=True)
                    next_sample = run_started
                    while process.poll() is None:
                        if time.monotonic() >= next_sample:
                            record(number, process.pid)
                            next_sample = time.monotonic() + args.interval
                        try:
                            process.wait(max(0.01, min(0.5, next_sample - time.monotonic())))
                        except subprocess.TimeoutExpired:
                            pass
                runs.append({"run": number, "wall_s": round(time.monotonic() - run_started, 3), "exit_code": process.returncode})
                save()
                if process.returncode != 0:
                    status = "失敗"
                    break
                if time.monotonic() - started >= args.minutes * 60:
                    break
                if args.realtime:
                    # 実際の講演と同じ負荷にするため、音声の長さぶん待ってから次を始める
                    wake = run_started + audio_s
                    while (rest := wake - time.monotonic()) > 0:
                        time.sleep(min(rest, args.interval))
                        record(number, -1)
                    if time.monotonic() - started >= args.minutes * 60:
                        break
        except KeyboardInterrupt:
            status = "中断"
        finally:
            if process is not None:
                stop(process)
            save()
    summary = json.loads((out / "summary.json").read_text(encoding="utf-8"))
    summary.pop("runs")
    print(json.dumps(summary, ensure_ascii=False, indent=2))
    print(f"記録: {out}")
    return {"完了": 0, "中断": 130}.get(status, 1)


def split_command(args):
    """30秒ずつのWAVに分け、一覧ファイルを作る(1区間ずつの処理時間を測る用)。"""
    audio = Path(args.audio).expanduser()
    seconds = wav_seconds(audio)
    out = Path(args.out).expanduser()
    out.mkdir(parents=True, exist_ok=True)
    paths = []
    with wave.open(str(audio), "rb") as source:
        for index in range(math.ceil(seconds / SEGMENT_SECONDS)):
            path = out / f"{audio.stem}-{index:04}.wav"
            with wave.open(str(path), "wb") as target:
                target.setparams(source.getparams())
                target.writeframes(source.readframes(SEGMENT_SECONDS * source.getframerate()))
            paths.append(str(path.resolve()))
    listing = out / f"{audio.stem}.txt"
    listing.write_text("\n".join(paths) + "\n", encoding="utf-8")
    print(f"{len(paths)}個に分けました: {listing}")
    return 0


def positive(value):
    number = float(value)
    if not (number > 0 and math.isfinite(number)):
        raise argparse.ArgumentTypeError("0より大きい数を指定してください")
    return number


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    run = commands.add_parser("run", help="コマンドを動かして記録する")
    run.add_argument("--name", required=True, help="結果のフォルダ名に使う名前")
    run.add_argument("--audio", required=True, help="16kHz・モノラル・16ビットのWAV")
    run.add_argument("--minutes", type=float, default=0, help="この時間(分)を超えるまで繰り返す。0なら1回")
    run.add_argument("--interval", type=positive, default=5, help="記録の間隔(秒)")
    run.add_argument("--realtime", action="store_true", help="音声の長さに合わせて間を空ける(電池の測定用)")
    run.add_argument("--out", default=str(DEFAULT_OUT), help="記録先")
    run.add_argument("command", nargs="+", help="-- に続けて書く。{audio} が音声のパスに置き換わる")
    run.set_defaults(handler=run_command)
    split = commands.add_parser("split", help="WAVを30秒ずつに分ける")
    split.add_argument("--audio", required=True)
    split.add_argument("--out", required=True)
    split.set_defaults(handler=split_command)
    args = parser.parse_args(argv)
    try:
        return args.handler(args)
    except (OSError, ValueError, wave.Error, EOFError) as error:
        print(f"エラー: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
