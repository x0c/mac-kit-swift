import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


REPO = Path(__file__).resolve().parents[2]
SCRIPT = Path("scripts/check-external-permissions.sh")
FIXTURE = Path("Tests/ExternalPermissionConsumer")
LOCAL_REVISION = "a" * 40
OTHER_REVISION = "b" * 40


class ExternalPermissionCheckTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="mackit-check-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        (self.root / SCRIPT.parent).mkdir(parents=True)
        shutil.copy2(REPO / SCRIPT, self.root / SCRIPT)
        shutil.copytree(REPO / FIXTURE, self.root / FIXTURE)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.scratch = self.root / "scratch"
        self.scratch.mkdir()
        self.trace = self.root / "swift-trace"
        self._stub("git", """#!/bin/sh
case "$*" in
  *"status --porcelain"*)
    case "$*" in
      *"Tests/ExternalPermissionConsumer"*"scripts/check-external-permissions.sh"*) ;;
      *) echo 'Consumer fixture missing from clean-check scope' >&2; exit 9 ;;
    esac
    [ "${MOCK_DIRTY:-0}" != 1 ] || echo '?? Tests/ExternalPermissionConsumer/dirty.swift' ;;
  *"rev-parse HEAD"*) echo "$MOCK_LOCAL_REVISION" ;;
  *"ls-remote --heads"*) printf '%s\\trefs/heads/main\\n' "$MOCK_REMOTE_REVISION" ;;
  *) echo 'Unexpected git invocation' >&2; exit 9 ;;
esac
""")
        self._stub("swift", """#!/bin/sh
printf '%s %s\\n' "$MACKIT_TEST_REVISION" "$*" >> "$MOCK_TRACE"
[ "${MOCK_SWIFT_FAIL:-0}" != 1 ]
""")
        self.env = os.environ.copy()
        self.env.update({
            "PATH": f"{self.bin}:{self.env.get('PATH', '')}",
            "TMPDIR": str(self.scratch),
            "MOCK_TRACE": str(self.trace),
            "MOCK_LOCAL_REVISION": LOCAL_REVISION,
            "MOCK_REMOTE_REVISION": LOCAL_REVISION,
        })

    def _stub(self, name, content):
        path = self.bin / name
        path.write_text(content)
        path.chmod(0o755)

    def run_check(self, *arguments):
        return subprocess.run(
            [str(self.root / SCRIPT), *arguments],
            env=self.env,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_default_checks_both_configurations_and_cleans_up(self):
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = self.trace.read_text().splitlines()
        self.assertEqual(len(lines), 2)
        self.assertTrue(all(line.startswith(LOCAL_REVISION) for line in lines))
        self.assertIn("--configuration debug", lines[0])
        self.assertIn("--configuration release", lines[1])
        self.assertEqual(list(self.scratch.iterdir()), [])

    def test_default_rejects_dirty_or_unpushed_source(self):
        self.env["MOCK_DIRTY"] = "1"
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("uncommitted changes", result.stderr)
        self.assertFalse(self.trace.exists())

        self.env["MOCK_DIRTY"] = "0"
        self.env["MOCK_REMOTE_REVISION"] = OTHER_REVISION
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not the GitHub main revision", result.stderr)
        self.assertFalse(self.trace.exists())

    def test_explicit_revision_does_not_claim_current_checkout(self):
        self.env["MOCK_DIRTY"] = "1"
        result = self.run_check(OTHER_REVISION)
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = self.trace.read_text().splitlines()
        self.assertEqual(len(lines), 2)
        self.assertTrue(all(line.startswith(OTHER_REVISION) for line in lines))

    def test_rejects_bad_arguments_before_running_swift(self):
        self.assertEqual(self.run_check("invalid").returncode, 2)
        self.assertEqual(self.run_check(LOCAL_REVISION, OTHER_REVISION).returncode, 2)
        self.assertFalse(self.trace.exists())

    def test_failed_build_still_removes_its_sandbox(self):
        self.env["MOCK_SWIFT_FAIL"] = "1"
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(len(self.trace.read_text().splitlines()), 1)
        self.assertEqual(list(self.scratch.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
