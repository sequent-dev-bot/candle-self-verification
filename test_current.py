"""Provenance and completion checks for the current trace pipeline."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from current import TARGETS, git_source, producer_source, verify_checks

PRODUCER_REV = "1" * 40


class ReplayChecks(unittest.TestCase):
    def test_completion_requires_every_exact_sequent_and_replayed_file(self) -> None:
        lines = ["Success!"] * 3
        lines += [f"CHECKED: {thy}${name}" for thy, name in TARGETS]
        lines += ["CHECKED: currentAnonA#0", "CURRENT_ALL_CHECKS_PASSED"]
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / "replay.log"
            log.write_text("\n".join(lines))
            verify_checks(log, 3, candle=True, anonymous=True)
            for removed in ("CURRENT_ALL_CHECKS_PASSED", "CHECKED: currentAnonA#0",
                            "CHECKED: currentFeatures$capture", "Success!"):
                broken = lines.copy()
                broken.remove(removed)
                log.write_text("\n".join(broken))
                with self.subTest(removed=removed), self.assertRaises(ValueError):
                    verify_checks(log, 3, candle=True, anonymous=True)
            for extra in ("Success!", "CHECKED: currentFeatures$marked", "EXCEPTION: failure"):
                log.write_text("\n".join(lines + [extra]))
                with self.subTest(extra=extra), self.assertRaises(ValueError):
                    verify_checks(log, 3, candle=True, anonymous=True)

    def test_hol_requires_each_replay_completion(self) -> None:
        lines = [f"CHECKED: {thy}${name}" for thy, name in TARGETS]
        lines += ["CURRENT_ALL_CHECKS_PASSED", "HOL_REPLAYED: merged.pft.bin"]
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / "replay.log"
            log.write_text("\n".join(lines))
            verify_checks(log, 1, candle=False, anonymous=False)
            with self.assertRaises(ValueError):
                verify_checks(log, 2, candle=False, anonymous=False)


class ProvenanceChecks(unittest.TestCase):
    def test_producer_requires_verifiable_revision_and_tracing_kernel(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            hol = Path(directory) / "hol"
            hol.mkdir()
            with self.assertRaises(FileNotFoundError):
                producer_source(hol, PRODUCER_REV)
            manifest = hol.parent / "manifest"
            manifest.write_text(f"holbuild-hol-toolchain-v2\nrev={PRODUCER_REV}\nkernel_variant=trknl\n")
            self.assertEqual(producer_source(hol, PRODUCER_REV)["commit"], PRODUCER_REV)
            with self.assertRaises(ValueError):
                producer_source(hol, "0" * 40)
            manifest.write_text(f"holbuild-hol-toolchain-v2\nrev={PRODUCER_REV}\nkernel_variant=stdknl\n")
            with self.assertRaises(ValueError):
                producer_source(hol, PRODUCER_REV)

    def test_producer_accepts_tracing_build_args_in_v2_manifest(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            hol = Path(directory) / "hol"
            hol.mkdir()
            manifest = hol.parent / "manifest"
            for flags in ("--trknl", "--stdknl", "", "--trknl --stdknl"):
                manifest.write_text(
                    f"holbuild-hol-toolchain-v2\nrev={PRODUCER_REV}\n"
                    f"build_args=--no-helpdocs --seq=tools/sequences/upto-hol {flags}\n"
                )
                with self.subTest(flags=flags):
                    if flags == "--trknl":
                        self.assertEqual(producer_source(hol, PRODUCER_REV)["commit"], PRODUCER_REV)
                    else:
                        with self.assertRaises(ValueError):
                            producer_source(hol, PRODUCER_REV)

    def test_git_requires_matching_revision_and_clean_source(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            repo = Path(directory)

            def git(*args: str) -> str:
                return subprocess.check_output(["git", "-C", str(repo), *args],
                                               text=True, stderr=subprocess.DEVNULL).strip()

            git("init", "-q")
            source = repo / "source.sml"
            source.write_text("val n = 1;\n")
            git("add", ".")
            git("-c", "user.name=Trace Test", "-c", "user.email=trace@example.invalid",
                "commit", "-qm", "Initialize fixture")
            first = git("rev-parse", "HEAD")
            self.assertFalse(git_source(repo, first)["dirty"])
            (repo / "new-source.sml").write_text("val m = 2;\n")
            with self.assertRaises(ValueError):
                git_source(repo, first)
            self.assertTrue(git_source(repo, first, allow_dirty=True)["dirty"])
            git("add", ".")
            git("-c", "user.name=Trace Test", "-c", "user.email=trace@example.invalid",
                "commit", "-qm", "Add fixture")
            with self.assertRaises(ValueError):
                git_source(repo, first)
            self.assertEqual(producer_source(repo, git("rev-parse", "HEAD"))["provenance"],
                             "clean-git-checkout")


class ScriptArguments(unittest.TestCase):
    def setUp(self) -> None:
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.work = Path(scratch.name)
        self.repo = Path(__file__).resolve().parent
        self.bin = self.work / "bin"
        self.bin.mkdir()
        self.env = os.environ | {
            "PATH": str(self.bin) + os.pathsep + os.environ["PATH"],
            "CDPATH": ".",
        }

    def stub(self, path: Path) -> None:
        path.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\nexit 77\n')
        path.chmod(0o755)

    def run_script(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(args, cwd=self.work, env=self.env, text=True, capture_output=True)

    def test_explicit_capture_requires_directory(self) -> None:
        self.stub(self.bin / "curl")
        (self.work / "candle").mkdir()
        (self.work / "capture").mkdir()
        script = str(self.repo / "build-candle.sh")
        for bad in ("", "missing"):
            with self.subTest(capture=bad):
                result = self.run_script(script, "candle", bad)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertFalse((self.work / "candle/candle/build").exists())
        for args in ((), ("capture",)):
            with self.subTest(args=args):
                result = self.run_script(script, "candle", *args)
                self.assertEqual(result.returncode, 77, result.stderr)

    def test_x64_command_paths_ignore_cdpath(self) -> None:
        (self.work / "x64").symlink_to(self.repo / "x64", target_is_directory=True)
        for directory in (
            "candle", "artifacts", "hol/bin", "hol/src",
            "cakeml/.holbuild/obj", "cakeml/.holbuild/packages/dep/obj",
        ):
            (self.work / directory).mkdir(parents=True)
        self.stub(self.bin / "patch")
        self.stub(self.work / "hol/bin/hol")
        with self.subTest(script="replay"):
            result = self.run_script("x64/replay.sh", "candle", "artifacts")
            self.assertEqual(result.returncode, 77, result.stderr)
            self.assertEqual(result.stdout.splitlines(), [
                "-s", str(self.work / "candle/candle/pft/replay.ml"),
                str(self.repo / "x64/candle-audit.patch"), "-o",
                str(self.work / "artifacts/replay-patched.ml"),
            ])
        with self.subTest(script="convert"):
            result = self.run_script("x64/convert.sh", "hol", "cakeml", "bounded")
            self.assertEqual(result.returncode, 77, result.stderr)
            self.assertEqual(result.stdout.splitlines(), [
                "run", "--bare", str(self.repo / "x64/source-order.sml"),
            ])
            self.assertTrue((self.work / "bounded/trace-paths.txt").is_file())


if __name__ == "__main__":
    unittest.main()
