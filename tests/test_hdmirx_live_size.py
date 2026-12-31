"""Keep the standalone 0059 regression cases before kernel application.

tests/hdmirx-dma.sh runs the complete applied reader, including 0071 DMA
progress, alternating modes and invalidation, in fixtures/hdmirx-live-query.c.in.
"""

from pathlib import Path
import subprocess
import tempfile
import unittest


class LiveSizeTest(unittest.TestCase):
    def test_query_across_dma_stall_and_real_mode_change(self):
        base = Path(__file__).resolve().parents[1]
        patch = (base / "ceralive/0059-hdmirx-confirm-live-size.patch").read_text()
        # Extract the added lines in execution order, including the branch
        # which decides whether to sleep, reject or read the hardware again.
        added = "\n".join(
            line[1:] for line in patch.splitlines()
            if line.startswith("+") and not line.startswith("+++")
        )
        helper, state = added.split("\n\tu32 width = 0, height = 0;")
        definitions, retry = state.split("\n\t\twidth = 0;")
        invalid, changed = retry.split("\n\t} else if")
        branch, label = changed.split("\nout:")
        fixture = (base / "tests/fixtures/hdmirx-query.c.in").read_text()
        source = (fixture.replace("HELPER", helper)
                  .replace("STATE", "u32 width = 0, height = 0;" + definitions)
                  .replace("INVALID", "width = 0;" + invalid)
                  .replace("CHANGED", "} else if" + branch)
                  .replace("LABEL", "out:" + label))
        with tempfile.TemporaryDirectory() as directory:
            exe = Path(directory) / "query"
            subprocess.run(
                ["cc", "-std=gnu11", "-Wall", "-Wextra", "-Werror", "-x", "c",
                 "-", "-o", str(exe)], input=source, text=True, check=True,
            )
            subprocess.run([exe], check=True, timeout=5)
