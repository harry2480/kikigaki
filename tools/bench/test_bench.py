import json
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest
import wave
from pathlib import Path

import bench

SCRIPT = Path(__file__).with_name("bench.py")


def make_wav(path, seconds, rate=16000):
    with wave.open(str(path), "wb") as w:
        w.setparams((1, 2, rate, 0, "NONE", ""))
        w.writeframes(b"\0\0" * int(seconds * rate))


class ParserTest(unittest.TestCase):
    def test_電池(self):
        text = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t87%; discharging; 5:10 remaining"
        self.assertEqual(bench.parse_battery(text), (87, "Battery Power"))
        self.assertEqual(bench.parse_battery(""), (None, None))

    def test_熱(self):
        self.assertEqual(bench.parse_thermal("CPU_Speed_Limit \t= 80\n"), (80, None))
        self.assertEqual(bench.parse_thermal("Note: No thermal warning level has been recorded"), (None, None))

    @unittest.skipUnless(sys.platform == "darwin", "macOSだけ")
    def test_macOSのメモリ(self):
        before = bench.footprint_mib(os.getpid())
        block = b"\1" * (64 * bench.MIB)
        self.assertAlmostEqual(bench.footprint_mib(os.getpid()) - before, 64, delta=8)
        del block
        self.assertIsNone(bench.footprint_mib(-1))

    def test_子孫のメモリだけを数える(self):
        ps = "  PID  PPID   RSS\n 10 1 1024\n 11 10 2048\n 12 11 1024\n 99 1 9999\n"
        self.assertEqual(bench.tree_from_ps(ps, 10), {10: 1, 11: 2, 12: 1})


class RunTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.audio = self.root / "a.wav"
        make_wav(self.audio, 60)
        self.out = self.root / "out"

    def command(self, code, *options):
        return [sys.executable, str(SCRIPT), "run", "--name", "t", "--audio", str(self.audio), "--out", str(self.out),
                "--interval", "0.1", *options, "--", sys.executable, "-c", code, "{audio}"]

    def summary(self):
        return json.loads(next(self.out.glob("*/summary.json")).read_text())

    def test_30秒あたりの時間とメモリを記録する(self):
        result = subprocess.run(self.command("import time; print('文'); time.sleep(0.6)"), capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        summary = self.summary()
        self.assertEqual(summary["status"], "完了")
        self.assertAlmostEqual(summary["seconds_per_30s_mean"], summary["runs"][0]["wall_s"] / 2, places=2)
        self.assertGreater(summary["peak_rss_mib"], 0)

    def test_指定の時間まで繰り返す(self):
        subprocess.run(self.command("import time; time.sleep(0.2)", "--minutes", "0.01"), check=True, capture_output=True)
        self.assertGreaterEqual(self.summary()["runs_ok"], 2)

    def test_失敗を成功と扱わない(self):
        result = subprocess.run(self.command("raise SystemExit(3)"), capture_output=True)
        self.assertEqual(result.returncode, 1)
        self.assertEqual((self.summary()["status"], self.summary()["runs_failed"]), ("失敗", 1))
        self.assertIsNone(self.summary()["seconds_per_30s_mean"])

    def test_途中で止めても記録が残る(self):
        for sig in (signal.SIGINT, signal.SIGTERM):
            with self.subTest(sig=sig):
                self.out = self.root / sig.name
                process = subprocess.Popen(self.command("import time; time.sleep(30)"), stdout=subprocess.DEVNULL)
                deadline = time.monotonic() + 10
                while time.monotonic() < deadline:
                    files = list(self.out.glob("*/samples.csv"))
                    if files and len(files[0].read_text().splitlines()) > 2:
                        break
                    time.sleep(0.05)
                process.send_signal(sig)
                self.assertEqual(process.wait(10), 130)
                self.assertEqual(self.summary()["status"], "中断")
                self.assertGreater(self.summary()["peak_rss_mib"], 0)

    def test_形式の違う音声を断る(self):
        make_wav(self.audio, 1, rate=44100)
        result = subprocess.run(self.command("pass"), capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertIn("16kHz", result.stderr)

    def test_30秒ずつに分ける(self):
        make_wav(self.audio, 65)
        self.assertEqual(bench.main(["split", "--audio", str(self.audio), "--out", str(self.out)]), 0)
        paths = (self.out / "a.txt").read_text().split()
        self.assertEqual([bench.wav_seconds(p) for p in paths], [30, 30, 5])


if __name__ == "__main__":
    unittest.main()
