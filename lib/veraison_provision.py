#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 3mdeb <contact@3mdeb.com>
#
# SPDX-License-Identifier: Apache-2.0

"""Provisions endorsements into a Veraison deployment from CoRIM templates.

A FIRME_ATTESTATION_PROVISION command for firme-attestation/, for any
attestation scheme: the scheme's own CoRIM maker turns the reference token and
event log into CoMID and CoRIM templates, the JSON that Veraison's cocli takes,
and this script does the rest. It

1. runs the maker, when given one: MAKER --output-dir DIR TOKEN [LOG], which
   writes comid-*.json and corim.json to DIR;
2. clears the verifier's stores, when given a command for it, so the new
   references replace the ones it holds;
3. builds the CBOR CoRIM with cocli: every comid-*.json of DIR into a CoMID,
   and corim.json around them into DIR/corim.cbor;
4. submits it to the provisioning API with lib/veraison_rp.py, under the CoRIM
   profile of corim.json.

--templates DIR starts at step 2 with templates made beforehand, and --corim
FILE --profile PROFILE at step 4 with a CoRIM built beforehand.

cocli runs from PATH, or with --cocli-image in a container of that image, such
as veraison/builder, with DIR mounted at its own path, so the container needs
to see DIR. The provisioning API, its Keycloak and the CA are the environment's
VERAISON_PROVISIONING_URL, VERAISON_KEYCLOAK_URL and VERAISON_CA (see
lib/veraison_rp.py), by default those of Veraison's Docker deployment.
"""

import argparse
import glob
import json
import os
import shlex
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import veraison_rp  # noqa: E402

CORIM_TEMPLATE = "corim.json"
CORIM_OUTPUT = "corim.cbor"


def _run(command, what):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
    if result.stdout:
        print(result.stdout, end="" if result.stdout.endswith("\n") else "\n")
    if result.returncode != 0:
        raise SystemExit(f"{what} failed ({result.returncode}): {shlex.join(command)}")


def cocli_command(args, workdir, cocli="cocli", image=None):
    """Returns the command that runs cocli with ${args} in ${workdir}: cocli
    itself, or, with ${image}, cocli in a container of the image, with the
    directory mounted at its own path and Go's bin directory on PATH."""
    if not image:
        return shlex.split(cocli) + list(args)
    script = 'PATH=$PATH:$(go env GOPATH 2>/dev/null)/bin; exec cocli "$@"'
    return [
        "docker", "run", "--rm", "--entrypoint", "sh",
        "-v", f"{workdir}:{workdir}", "-w", workdir,
        image, "-c", script, "cocli", *args,
    ]  # fmt: skip


def corim_profile(workdir):
    """Returns the CoRIM profile of ${workdir}/corim.json, a URI or a tag."""
    with open(os.path.join(workdir, CORIM_TEMPLATE)) as f:
        profile = json.load(f).get("profile")
    if isinstance(profile, dict):
        profile = profile.get("value")
    if not isinstance(profile, str) or not profile:
        raise SystemExit(f"{CORIM_TEMPLATE} in {workdir} sets no profile")
    return profile


def build_corim(workdir, cocli="cocli", image=None):
    """Builds ${workdir}/corim.cbor from the templates in ${workdir} and
    returns its path."""
    workdir = os.path.abspath(workdir)
    comids = sorted(glob.glob(os.path.join(workdir, "comid-*.json")))
    if not comids:
        raise SystemExit(f"no comid-*.json templates in {workdir}")
    if not os.path.isfile(os.path.join(workdir, CORIM_TEMPLATE)):
        raise SystemExit(f"no {CORIM_TEMPLATE} in {workdir}")
    args = ["comid", "create", "--output-dir", workdir]
    for comid in comids:
        args += ["--template", comid]
    _run(cocli_command(args, workdir, cocli, image), "cocli comid create")
    args = ["corim", "create", "--template", os.path.join(workdir, CORIM_TEMPLATE)]
    for comid in comids:
        args += ["--comid", comid[: -len(".json")] + ".cbor"]
    output = os.path.join(workdir, CORIM_OUTPUT)
    args += ["--output", output]
    _run(cocli_command(args, workdir, cocli, image), "cocli corim create")
    return output


def main(argv=None):
    parser = argparse.ArgumentParser(
        description=__doc__.splitlines()[0], epilog=__doc__.split("\n\n", 1)[1],
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )  # fmt: skip
    parser.add_argument("inputs", nargs="*", metavar="TOKEN [LOG]", help="the maker's inputs")
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--maker", help="the scheme's CoRIM maker, a command line")
    source.add_argument("--templates", metavar="DIR", help="CoMID and CoRIM templates made beforehand")
    source.add_argument("--corim", metavar="FILE", help="a CBOR CoRIM built beforehand")
    parser.add_argument("--profile", help="the CoRIM profile, with --corim")
    parser.add_argument("--work-dir", help="where the maker's templates and the CoRIM go (default: a new temporary directory)")
    parser.add_argument("--cocli", default=os.environ.get("VERAISON_COCLI", "cocli"), help="the cocli command (default: cocli)")
    parser.add_argument("--cocli-image", default=os.environ.get("VERAISON_COCLI_IMAGE"), help="run cocli in a container of this image")
    parser.add_argument("--clear-stores", metavar="CMD", default=os.environ.get("VERAISON_CLEAR_STORES_COMMAND"),
                        help="a command that clears the verifier's endorsement and trust anchor stores")  # fmt: skip
    parser.add_argument("--ca", help="the CA of the API's TLS certificate (default: VERAISON_CA)")
    args = parser.parse_args(argv)

    if args.maker and not 1 <= len(args.inputs) <= 2:
        parser.error("--maker takes TOKEN and, optionally, LOG")
    if not args.maker and args.inputs:
        parser.error("TOKEN and LOG go with --maker only")
    if args.corim and not args.profile:
        parser.error("--corim needs --profile")

    if args.corim:
        corim, profile = args.corim, args.profile
    else:
        if args.maker:
            workdir = os.path.abspath(args.work_dir or tempfile.mkdtemp(prefix="veraison-provision-"))
            os.makedirs(workdir, exist_ok=True)
            inputs = [os.path.abspath(path) for path in args.inputs]
            _run([*shlex.split(args.maker), "--output-dir", workdir, *inputs], "the CoRIM maker")
        else:
            workdir = os.path.abspath(args.templates)
        profile = args.profile or corim_profile(workdir)
    if args.clear_stores:
        _run(shlex.split(args.clear_stores), "clearing the stores")
    if not args.corim:
        corim = build_corim(workdir, args.cocli, args.cocli_image)
    veraison_rp.provision_corim(corim, profile, ca=args.ca)
    print(f"provisioned {corim} ({profile})")


if __name__ == "__main__":
    main()
