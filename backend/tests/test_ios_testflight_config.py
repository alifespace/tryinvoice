import re
import stat
import subprocess
from pathlib import Path

import yaml

ROOT = Path(__file__).parents[2]
WORKFLOW = ROOT / ".github/workflows/ios-testflight.yml"
SCRIPT = ROOT / "ios/scripts/ci-testflight-archive.sh"
SHA256 = "a760b4bf97460341316a2c00d8c87b2946c6c2729eb57e9a72abb3ef7bc0ef82"
SECRETS = (
    "APPLE_TEAM_ID APPLE_SIGNING_CERT_P12_BASE64 APPLE_SIGNING_CERT_PASSWORD "
    "APPLE_PROVISIONING_PROFILE_APP_BASE64 APPLE_PROVISIONING_PROFILE_SHARE_EXT_BASE64 "
    "APP_STORE_CONNECT_API_KEY_ID APP_STORE_CONNECT_API_ISSUER_ID "
    "APP_STORE_CONNECT_API_KEY_P8_BASE64 TRYINVOICE_RELEASE_API_BASE_URL "
    "TRYINVOICE_RELEASE_SUPABASE_URL TRYINVOICE_RELEASE_SUPABASE_ANON_KEY"
).split()


def test_workflow_is_manual_read_only_and_pinned() -> None:
    workflow = WORKFLOW.read_text()
    dispatch = yaml.safe_load(workflow)[True]["workflow_dispatch"]
    assert dispatch["inputs"]["upload_to_testflight"]["default"] is False
    triggers = re.findall(r"(?m)^  ([a-z_]+):$", workflow.split("\njobs:")[0])
    assert triggers == ["workflow_dispatch"]
    assert "permissions:\n  contents: read" in workflow
    assert "runs-on: macos-15" in workflow
    assert "Xcode_16.4.app" in workflow and "2.42.0" in workflow
    assert "actions/checkout@11bd71901bbe5b1630ceea73d27597364c9af683" in workflow
    assert "persist-credentials: false" in workflow
    assert "latest" not in workflow.lower()
    assert "PRIVATE KEY" not in workflow and "BEGIN CERTIFICATE" not in workflow
    assert "set -x" not in workflow and "ACTIONS_STEP_DEBUG" not in workflow
    for name in SECRETS:
        assert f"${{{{ secrets.{name} }}}}" in workflow


def test_archive_script_is_hardened_and_bash_syntax_is_valid() -> None:
    assert SCRIPT.stat().st_mode & stat.S_IXUSR
    script = SCRIPT.read_text()
    tokens = (
        f"set -euo pipefail|trap cleanup EXIT|{SHA256}|com.tryinvoice.TryInvoice|"
        "com.tryinvoice.TryInvoice.ShareExtension|xcodebuild archive|-exportArchive"
    )
    assert all(token in script for token in tokens.split("|"))
    subprocess.run(["bash", "-n", str(SCRIPT)], check=True)


def test_upload_mode_fails_fast_when_secrets_are_missing(tmp_path: Path) -> None:
    env = {
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "HOME": str(tmp_path),
        "UPLOAD_TO_TESTFLIGHT": "true",
    }
    result = subprocess.run(
        ["bash", str(SCRIPT)], cwd=ROOT, env=env, capture_output=True, text=True
    )
    assert result.returncode != 0
    assert "Missing required secret: APPLE_TEAM_ID" in result.stderr
