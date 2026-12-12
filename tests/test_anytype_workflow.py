import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class AnytypeWorkflowTest(unittest.TestCase):
    def test_linux_helper_uses_its_elf_interpreter(self):
        lines = (ROOT / ".github/workflows/check-flake.yml").read_text().splitlines()
        start = lines.index("      - name: Build CLI and Linux Heart")
        start = lines.index("        run: |", start)
        body = []
        for line in lines[start + 1:]:
            if line and not line.startswith("          "):
                break
            body.append(line[10:] if line.startswith("          ") else "")
        script = "\n".join(body).replace("${{ matrix.system }}", "x86_64-linux")

        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bindir = root / "bin"
            bindir.mkdir()
            helper = bindir / "anytypeHelper"
            helper.write_text("#!/bin/sh\nexit 0\n")
            interpreter = root / "elf-interpreter"
            interpreter.write_text('''#!/bin/sh
[ "$1" = --list ] && [ "$2" = "$HELPER" ] && [ -z "${LD_LIBRARY_PATH+x}" ] || exit 1
echo invoked > "$MARKER"
echo ' libzstd.so.1 => /nix/store/abc-zstd/lib/libzstd.so.1 (0x1234)'
''')
            (bindir / "nix").write_text('''#!/bin/sh
case "$*" in *anytype-heart*) echo "$FIXTURE_ROOT";; esac
''')
            (bindir / "readelf").write_text('''#!/bin/sh
[ "$1" = -lW ] && [ "$2" = "$HELPER" ] || exit 1
printf ' [Requesting program interpreter: %s]\\n' "$INTERPRETER"
''')
            (bindir / "ldd").write_text('''#!/bin/sh
echo ' libzstd.so.1 => /nix/store/abc-zstd/lib/libzstd.so.1 (0x1234)'
''')
            for executable in (helper, interpreter, bindir / "nix", bindir / "readelf", bindir / "ldd"):
                executable.chmod(0o755)
            marker = root / "invoked"
            env = os.environ | {
                "PATH": str(bindir) + os.pathsep + os.environ["PATH"],
                "FIXTURE_ROOT": str(root), "HELPER": str(helper),
                "INTERPRETER": str(interpreter), "MARKER": str(marker),
                "LD_LIBRARY_PATH": "/should-not-reach-interpreter",
            }
            result = subprocess.run(["bash", "-c", script], cwd=ROOT, env=env,
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(marker.exists(), "workflow did not invoke the helper's ELF interpreter")
            interpreter.unlink()
            result = subprocess.run(["bash", "-c", script], cwd=ROOT, env=env,
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0, "missing executable interpreter was accepted")
