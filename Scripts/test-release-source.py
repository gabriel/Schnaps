"""Exercise release gates using disposable local Git repositories; never publish."""
import json
import os
import pathlib
import shutil
import signal
import subprocess
import tempfile
import time
import unittest

SOURCE = pathlib.Path(__file__).resolve().parent.parent


class ReleaseSourceTests(unittest.TestCase):
    def run_command(self, *args, check=True):
        return subprocess.run(args, cwd=self.repo, check=check, capture_output=True, text=True)

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        root = pathlib.Path(self.directory.name)
        self.repo = root / "repo"
        self.remote = root / "origin.git"
        self.repo.mkdir()
        self.run_command("git", "init", "--bare", str(self.remote))
        self.run_command("git", "init", "-b", "main")
        self.run_command("git", "config", "user.name", "Release Test")
        self.run_command("git", "config", "user.email", "release@example.invalid")
        (self.repo / "Scripts").mkdir()
        shutil.copy(SOURCE / "Scripts/check-release-source.sh", self.repo / "Scripts")
        shutil.copy(SOURCE / "Makefile", self.repo)
        (self.repo / ".gitignore").write_text("build/\n")
        self.run_command("git", "add", ".")
        self.run_command("git", "commit", "-m", "Initial")
        self.run_command("git", "remote", "add", "origin", str(self.remote))
        self.run_command("git", "push", "origin", "main")
        # Pretend the publisher is built, without compiling or running release code.
        for source in ("Sources/MeasurementCore/ReleaseChannel.swift",
                       "Sources/MeasurementCore/ReleaseFeed.swift", "Scripts/Publish/Preflight.swift",
                       "Scripts/Publish/Signing.swift", "Scripts/Publish/main.swift"):
            path = self.repo / source
            path.parent.mkdir(parents=True, exist_ok=True)
            path.touch()
        self.run_command("git", "add", ".")
        self.run_command("git", "commit", "-m", "Build inputs")
        self.run_command("git", "push", "origin", "main")
        binary = self.repo / "build/tools/schnaps-release"
        binary.parent.mkdir(parents=True)
        binary.write_text('#!/bin/sh\necho "publisher-invoked $*"\n')
        binary.chmod(0o755)

    def guard(self, allowed=False):
        result = self.run_command("sh", "Scripts/check-release-source.sh", check=False)
        self.assertEqual(result.returncode == 0, allowed, result.stdout + result.stderr)

    def test_clean_main_and_make_targets(self):
        self.guard(allowed=True)
        for target, mode in (("beta", "beta"), ("release", "stable"), ("promote", "promote")):
            self.assertIn(f"publisher-invoked {mode} --plan", self.run_command("make", target, "ARGS=--plan").stdout)

    def test_feature_and_detached_heads(self):
        self.run_command("git", "switch", "-c", "feature")
        self.guard()
        for target in ("beta", "release", "promote"):
            for args in ("", "--plan", "--resume 1.0.0"):
                result = self.run_command("make", target, "ARGS=" + args, check=False)
                self.assertNotEqual(result.returncode, 0)
                self.assertNotIn("publisher-invoked", result.stdout)
        self.assertIn("publisher-invoked", self.run_command("make", "plan-beta").stdout)
        self.run_command("git", "checkout", "--detach")
        self.guard()

    def test_edits_staged_and_untracked(self):
        path = self.repo / "Makefile"
        original = path.read_text()
        path.write_text(original + "\n# edit\n")
        self.guard()
        self.run_command("git", "add", "Makefile")
        self.guard()
        self.run_command("git", "reset", "--hard", "HEAD")
        (self.repo / "untracked").write_text("edit")
        self.guard()

    def test_ahead_behind_and_diverged(self):
        self.run_command("git", "commit", "--allow-empty", "-m", "Local commit")
        self.guard()
        self.run_command("git", "push", "origin", "main")
        self.run_command("git", "reset", "--hard", "HEAD~1")
        # origin/main's local tracking ref is stale on purpose.
        self.run_command("git", "update-ref", "refs/remotes/origin/main", "HEAD")
        self.guard()
        self.run_command("git", "commit", "--allow-empty", "-m", "Diverged commit")
        self.guard()

    def test_missing_remote_branch_and_unreachable_remote(self):
        self.run_command("git", "--git-dir=" + str(self.remote), "update-ref", "-d", "refs/heads/main")
        self.guard()
        self.run_command("git", "remote", "set-url", "origin", str(self.remote / "missing"))
        self.guard()



class PublisherRecoveryTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = pathlib.Path(directory.name)
        self.binary = SOURCE / "build/tools/schnaps-release"
        (self.root / "Config").mkdir()
        shutil.copy(SOURCE / "Config/Release.json", self.root / "Config")
        (self.root / ".build/artifacts/sparkle/Sparkle/bin").mkdir(parents=True)
        (self.root / "Scripts").mkdir()
        (self.root / "Scripts/check-release-source.sh").write_text("exit 0\n")
        self.commands = self.root / "bin"
        self.commands.mkdir()
        self.environment = dict(os.environ, PATH=str(self.commands) + os.pathsep + os.environ["PATH"])
        self.environment.pop("SCHNAPS_SIGN_IDENTITY", None)
        self.environment["CFFIXED_USER_HOME"] = str(self.root)
        self.environment.pop("SCHNAPS_RELEASE_SIGNING_DIR", None)
        self.revision = "a" * 40
        self.stub("git", f"echo {self.revision}")
        self.stub("gh", "echo '[]'")
        self.lock = self.root / "build/Publish.lock"

    def stub(self, command, script):
        path = self.commands / command
        path.write_text("#!/bin/sh\n" + script + "\n")
        path.chmod(0o755)

    def publish(self, *args):
        return subprocess.run(
            [self.binary, "beta", *args], cwd=self.root, env=self.environment, capture_output=True, text=True,
            timeout=15,
        )

    def test_releases_lock_on_kill_and_reuses_lock_file(self):
        self.stub("gh", "touch planning; exec sleep 30")
        with subprocess.Popen([self.binary, "beta", "--plan"], cwd=self.root, env=self.environment,
                              start_new_session=True) as publisher:
            try:
                # Wait until the publisher reaches GitHub, which happens after it takes the lock.
                deadline = time.monotonic() + 10
                while not (self.root / "planning").exists() and time.monotonic() < deadline:
                    time.sleep(0.05)
                self.assertTrue((self.root / "planning").exists())
                locked = self.publish("--plan")
                self.assertEqual(locked.returncode, 1)
                self.assertIn("Another publisher is running", locked.stderr)
                inode = self.lock.stat().st_ino
            finally:
                os.killpg(publisher.pid, signal.SIGKILL)
                publisher.wait(timeout=5)

        self.stub("gh", "echo '[]'")
        for _ in range(2):
            retry = self.publish("--plan")
            self.assertEqual(retry.returncode, 0, retry.stderr)
            self.assertEqual(self.lock.stat().st_ino, inode)

    def test_dedicated_signing_refuses_missing_or_unprotected_keys(self):
        directory = self.root / "Library/Application Support/Schnaps Release"
        directory.mkdir(parents=True, mode=0o700)
        self.environment["SCHNAPS_RELEASE_SIGNING_DIR"] = str(directory)
        settings = directory / "signing.json"
        settings.write_text(json.dumps({
            "keychain": "/fixture/release.keychain-db", "passwordFile": "/fixture/password",
            "notaryProfile": "Test Profile",
        }))
        settings.chmod(0o600)
        key = directory / "sparkle-key"
        self.stub("gh", "touch github-called; exit 1")
        for state in ("missing", "public", "symlink", "private"):
            with self.subTest(state=state):
                if state == "public":
                    key.write_text("fixture")
                    key.chmod(0o644)
                if state == "symlink":
                    key.unlink()
                    key.symlink_to(settings)
                if state == "private":
                    key.unlink()
                    key.write_text("fixture")
                    key.chmod(0o600)
                result = self.publish()
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("/fixture/release.keychain-db" if state == "private" else str(key), result.stderr)
                self.assertFalse((self.root / "github-called").exists())

    def test_plan_verifies_dedicated_sparkle_key_without_unlocking_apple_keychain(self):
        directory = self.root / "Library/Application Support/Schnaps Release"
        directory.mkdir(parents=True, mode=0o700)
        self.environment["SCHNAPS_RELEASE_SIGNING_DIR"] = str(directory)
        settings = directory / "signing.json"
        settings.write_text(json.dumps({
            "keychain": "/unavailable", "passwordFile": "/unavailable", "notaryProfile": "Test Profile",
        }))
        settings.chmod(0o600)
        key = directory / "sparkle-key"
        key.write_text("fixture")
        key.chmod(0o600)
        signer = self.root / ".build/artifacts/sparkle/Sparkle/bin/sign_update"
        signer.write_text('#!/bin/sh\nprintf "%s\\n" "$@" > arguments\necho YQ==\n')
        signer.chmod(0o755)
        result = self.publish("--plan")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("does not match", result.stderr)
        self.assertEqual((self.root / "arguments").read_text().splitlines(),
                         ["--ed-key-file", str(key), "-p", "Config/Release.json"])

    def test_legacy_directory_reports_manual_migration(self):
        self.lock.mkdir(parents=True)
        result = self.publish("--plan")
        self.assertEqual(result.returncode, 1)
        self.assertIn("legacy build/Publish.lock directory", result.stderr)
        self.assertTrue(self.lock.is_dir())

    def test_unpublished_package_from_another_commit_is_rebuilt(self):
        config = json.loads((self.root / "Config/Release.json").read_text())
        version = config["version"] + "-beta.1"
        output = self.root / "build/releases" / version
        output.mkdir(parents=True)
        marker = output / "packaged.txt"
        marker.touch()
        manifest = output / "release-manifest.json"
        manifest.write_text(json.dumps({
            "revision": "b" * 40, "version": version, "channel": "beta", "build": int(config["build"]),
        }))
        self.stub("security", "exit 42")

        # Stop before signing or uploading, after the publisher has prepared the output.
        result = self.publish()
        self.assertIn("security failed (42)", result.stderr)
        self.assertFalse(marker.exists())
        self.assertEqual(json.loads(manifest.read_text())["revision"], self.revision)


if __name__ == "__main__":
    unittest.main()
