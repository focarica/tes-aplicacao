"""Exercise the boot script with fake package, GPG and service commands."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


REPO = Path(__file__).resolve().parents[3]
FINGERPRINT = "937616F3450B7D806CBD9725D58167303B789C72"


def bash_path(path):
    value = Path(path).resolve().as_posix()
    return f"/{value[0].lower()}{value[2:]}" if os.name == "nt" else value


class BootstrapTest(unittest.TestCase):
    def setUp(self):
        candidates = [Path("C:/Program Files/Git/bin/bash.exe")] if os.name == "nt" else []
        self.bash = next((str(path) for path in candidates if path.exists()), shutil.which("bash"))
        if not self.bash:
            self.skipTest("Bash is required")

        temp_parent = REPO / "tmp"
        temp_parent.mkdir(exist_ok=True)
        self.temp = tempfile.TemporaryDirectory(prefix="cw-bootstrap-", dir=temp_parent)
        self.root = Path(self.temp.name).resolve()
        assert self.root.is_relative_to(temp_parent.resolve())
        self.addCleanup(self.temp.cleanup)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.agent = self.root / "agent"
        self.trace = self.root / "trace"
        (self.root / "os-release").write_text('ID=ubuntu\n', encoding="utf-8")
        (self.root / "ca.crt").write_text("fixture", encoding="utf-8")
        self.env = {
            **os.environ,
            "TEST_AGENT_DIR": bash_path(self.agent),
            "TEST_INSTALLER_TRACE": bash_path(self.trace),
            "TEST_SIGNER": FINGERPRINT,
            "TEST_PRIMARY": FINGERPRINT,
            "TEST_BAD_SIGNATURE": "0",
        }
        self.write_command("curl", '''echo download >> "$TEST_INSTALLER_TRACE"
while [ "$#" -gt 0 ]; do
  if [ "$1" = -o ]; then printf fixture > "$2"; exit 0; fi
  shift
done
exit 1
''')
        self.write_command("gpg", '''case " $* " in
  *" --verify "*)
    echo verify-signature >> "$TEST_INSTALLER_TRACE"
    [ "$TEST_BAD_SIGNATURE" = 0 ] || exit 1
    printf '[GNUPG:] VALIDSIG %s 2026-12-06 1796572800 0 4 0 1 8 00 %s\\n' "$TEST_SIGNER" "$TEST_PRIMARY"
    ;;
  *" --import "*) echo import-key >> "$TEST_INSTALLER_TRACE" ;;
  *) exit 1 ;;
esac
''')
        self.write_command("dpkg", '''if [ "$1" = --print-architecture ]; then echo amd64; exit 0; fi
[ "$1" = -i ] || exit 1
echo install-package >> "$TEST_INSTALLER_TRACE"
mkdir -p "$TEST_AGENT_DIR/bin"
printf '#!/bin/bash\\necho start-agent >> "$TEST_INSTALLER_TRACE"\\n' > "$TEST_AGENT_DIR/bin/amazon-cloudwatch-agent-ctl"
chmod +x "$TEST_AGENT_DIR/bin/amazon-cloudwatch-agent-ctl"
''')
        self.write_command("systemctl", 'echo enable-service >> "$TEST_INSTALLER_TRACE"\n')
        self.write_command("apt-get", 'echo unexpected-apt >> "$TEST_INSTALLER_TRACE"; exit 1\n')
        self.write_command("install", '''[ "$1" = -d ] || exit 1
shift
if [ "$1" = -m ]; then shift 2; fi
mkdir -p -- "$@"
''')

        template = (REPO / "infra/terraform/templates/autoscaling-user-data.sh.tftpl").read_text(encoding="utf-8")
        self.config = json.loads((REPO / "infra/autoscaling/cloudwatch-agent.json").read_text(encoding="utf-8"))
        rendered = template.replace("${cloudwatch_config}", json.dumps(self.config))
        rendered = rendered.replace("/opt/aws/amazon-cloudwatch-agent", bash_path(self.agent))
        rendered = rendered.replace("/etc/os-release", bash_path(self.root / "os-release"))
        rendered = rendered.replace("/etc/ssl/certs/ca-certificates.crt", bash_path(self.root / "ca.crt"))
        rendered = rendered.replace("/tmp/tes-cloudwatch.", bash_path(self.root) + "/tes-cloudwatch.")
        self.script = self.root / "bootstrap.sh"
        self.script.write_bytes(rendered.encode("utf-8"))
        self.assertLess(len(rendered.encode("utf-8")), 16 * 1024)

    def write_command(self, name, body):
        command = self.bin / name
        command.write_bytes(("#!/bin/bash\nset -eu\n" + body).encode("utf-8"))
        command.chmod(0o755)

    def run_bootstrap(self):
        return subprocess.run(
            [self.bash, "-c", 'export PATH="$1:$PATH"; exec bash "$2"',
             "bootstrap-test", bash_path(self.bin), bash_path(self.script)],
            env=self.env, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=30,
        )

    def events(self):
        return self.trace.read_text(encoding="utf-8").splitlines() if self.trace.exists() else []

    def test_existing_agent_is_reused_and_configured(self):
        agent_ctl = self.agent / "bin/amazon-cloudwatch-agent-ctl"
        agent_ctl.parent.mkdir(parents=True)
        agent_ctl.write_bytes(b'#!/bin/bash\necho start-agent >> "$TEST_INSTALLER_TRACE"\n')
        agent_ctl.chmod(0o755)
        result = self.run_bootstrap()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.events(), ["start-agent", "enable-service"])
        config_path = self.agent / "etc/cloudwatch-agent.json"
        self.assertEqual(json.loads(config_path.read_text(encoding="utf-8")), self.config)

    def test_missing_agent_is_installed_after_signature_verification(self):
        result = self.run_bootstrap()
        self.assertEqual(result.returncode, 0, result.stderr)
        events = self.events()
        self.assertEqual(events.count("download"), 3)
        self.assertLess(events.index("verify-signature"), events.index("install-package"))
        self.assertEqual(events[-2:], ["start-agent", "enable-service"])

    def test_bad_signature_prevents_installation(self):
        self.env["TEST_BAD_SIGNATURE"] = "1"
        result = self.run_bootstrap()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("verify-signature", self.events())
        self.assertNotIn("install-package", self.events())
        self.assertNotIn("start-agent", self.events())

    def test_unexpected_signer_prevents_installation(self):
        self.env["TEST_SIGNER"] = "A" * 40
        self.env["TEST_PRIMARY"] = "B" * 40
        result = self.run_bootstrap()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("verify-signature", self.events())
        self.assertNotIn("install-package", self.events())

    def test_signing_subkey_with_expected_primary_is_accepted(self):
        self.env["TEST_SIGNER"] = "A" * 40
        result = self.run_bootstrap()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("install-package", self.events())

    def test_unsupported_system_prevents_installation(self):
        (self.root / "os-release").write_text("ID=alpine\n", encoding="utf-8")
        result = self.run_bootstrap()
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("download", self.events())
        self.assertNotIn("install-package", self.events())


if __name__ == "__main__":
    unittest.main(verbosity=2)
