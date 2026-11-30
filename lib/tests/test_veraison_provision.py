# SPDX-FileCopyrightText: 2026 3mdeb <contact@3mdeb.com>
#
# SPDX-License-Identifier: Apache-2.0

"""Tests of the provisioning script, with a stand-in for cocli and a CoRIM
maker written here, and the submission to the provisioning API replaced."""

import json
import os
import shlex
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import veraison_provision as vp  # noqa: E402

PROFILE = "tag:example.com,2026:scheme#1.0.0"

# A cocli stand-in: comid create writes <template>.cbor to --output-dir, and
# corim create writes the names of its CoMIDs to --output.
FAKE_COCLI = """
import os, sys
args = sys.argv[1:]
def values(flag):
    return [args[i + 1] for i, a in enumerate(args) if a == flag]
if args[:2] == ["comid", "create"]:
    out = values("--output-dir")[0]
    for template in values("--template"):
        name = os.path.basename(template)[: -len(".json")] + ".cbor"
        open(os.path.join(out, name), "w").write("comid")
elif args[:2] == ["corim", "create"]:
    for comid in values("--comid"):
        assert os.path.exists(comid), comid
    open(values("--output")[0], "w").write(" ".join(os.path.basename(c) for c in values("--comid")))
else:
    sys.exit(2)
"""

# A CoRIM maker stand-in: writes two CoMID templates and the CoRIM template,
# and records its inputs.
FAKE_MAKER = """
import json, os, sys
args = sys.argv[1:]
out = args[args.index("--output-dir") + 1]
inputs = [a for i, a in enumerate(args) if a != "--output-dir" and args[i - 1] != "--output-dir"]
for name in ("comid-a.json", "comid-b.json"):
    open(os.path.join(out, name), "w").write("{}")
json.dump({"profile": {"type": "uri", "value": "%s"}}, open(os.path.join(out, "corim.json"), "w"))
json.dump(inputs, open(os.path.join(out, "inputs.json"), "w"))
"""


@pytest.fixture(name="tools")
def fixture_tools(tmp_path, monkeypatch):
    cocli = tmp_path / "cocli.py"
    cocli.write_text(FAKE_COCLI)
    maker = tmp_path / "maker.py"
    maker.write_text(FAKE_MAKER % PROFILE)
    submitted = []
    monkeypatch.setattr(vp.veraison_rp, "provision_corim", lambda path, profile, ca=None: submitted.append((path, profile)))
    cocli_cmd = f"{shlex.quote(sys.executable)} {shlex.quote(str(cocli))}"
    maker_cmd = f"{shlex.quote(sys.executable)} {shlex.quote(str(maker))}"
    return cocli_cmd, maker_cmd, submitted


def test_maker_builds_and_submits(tmp_path, tools):
    cocli, maker, submitted = tools
    work = tmp_path / "work"
    token, log = tmp_path / "token.bin", tmp_path / "log.bin"
    vp.main(["--maker", maker, "--work-dir", str(work), "--cocli", cocli, str(token), str(log)])
    assert json.loads((work / "inputs.json").read_text()) == [str(token), str(log)]
    corim = work / "corim.cbor"
    assert corim.read_text() == "comid-a.cbor comid-b.cbor"
    assert submitted == [(str(corim), PROFILE)]


def test_templates_and_clear_stores(tmp_path, tools):
    cocli, maker, submitted = tools
    work = tmp_path / "templates"
    work.mkdir()
    (work / "comid-x.json").write_text("{}")
    (work / "corim.json").write_text(json.dumps({"profile": {"type": "uri", "value": PROFILE}}))
    marker = tmp_path / "cleared"
    clear = f"{shlex.quote(sys.executable)} -c {shlex.quote(f'open({str(marker)!r}, "w")')}"
    vp.main(["--templates", str(work), "--cocli", cocli, "--clear-stores", clear])
    assert marker.exists()
    assert submitted == [(str(work / "corim.cbor"), PROFILE)]


def test_corim_needs_profile(tmp_path, tools):
    _, _, submitted = tools
    with pytest.raises(SystemExit):
        vp.main(["--corim", str(tmp_path / "corim.cbor")])
    vp.main(["--corim", str(tmp_path / "corim.cbor"), "--profile", PROFILE])
    assert submitted == [(str(tmp_path / "corim.cbor"), PROFILE)]


def test_maker_needs_token(tools):
    _, maker, _ = tools
    with pytest.raises(SystemExit):
        vp.main(["--maker", maker])


def test_failing_step_stops(tmp_path, tools):
    cocli, maker, submitted = tools
    with pytest.raises(SystemExit, match="clearing the stores failed"):
        vp.main(["--maker", maker, "--work-dir", str(tmp_path / "w"), "--cocli", cocli,
                 "--clear-stores", "false", str(tmp_path / "t")])  # fmt: skip
    assert not submitted


def test_templates_without_comids(tmp_path, tools):
    cocli, _, _ = tools
    (tmp_path / "corim.json").write_text(json.dumps({"profile": PROFILE}))
    with pytest.raises(SystemExit, match="no comid"):
        vp.build_corim(tmp_path, cocli)
    assert vp.corim_profile(tmp_path) == PROFILE


def test_cocli_in_container():
    command = vp.cocli_command(["comid", "create"], "/w", image="veraison/builder")
    assert command[:3] == ["docker", "run", "--rm"]
    assert "/w:/w" in command
    assert command[-3:] == ["cocli", "comid", "create"]
    assert vp.cocli_command(["x"], "/w", cocli="go run cocli") == ["go", "run", "cocli", "x"]
