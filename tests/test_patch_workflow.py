"""Exercise the required check with the outcomes GitHub supplies."""

from pathlib import Path
import subprocess
import textwrap
import unittest


class PatchWorkflowTest(unittest.TestCase):
    def test_kernel_gate_is_required_for_code_including_fixtures(self) -> None:
        path = Path(__file__).resolve().parents[1] / ".github/workflows/patch-apply.yml"
        workflow = path.read_text()
        apply, summary = workflow.split("\n  patch-apply-summary:")
        condition = apply.split("\n  apply:\n")[1].split("\n    if: ", 1)[1].splitlines()[0]
        self.assertEqual(condition, "needs.changes.outputs.code == 'true'")
        script = textwrap.dedent(summary.split("run: |\n", 1)[1])
        for code, results, expected in (
            ("false", "success skipped skipped skipped skipped", True),
            ("true", "success success success success success", True),
            ("true", "success success success success skipped", False),
            ("true", "success failure success success skipped", False),
            ("false", "cancelled skipped skipped skipped skipped", False),
            ("", "success skipped skipped skipped skipped", False),
        ):
            with self.subTest(code=code, results=results):
                run = subprocess.run(
                    ["bash", "-c", script],
                    env={"CODE": code, "RESULTS": results},
                    capture_output=True, text=True, timeout=5, check=False,
                )
                self.assertEqual(run.returncode == 0, expected, run.stdout + run.stderr)
