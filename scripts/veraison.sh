#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026 3mdeb <contact@3mdeb.com>
#
# SPDX-License-Identifier: Apache-2.0

# Deploys the Veraison verifier the firme-attestation tests talk to, as
# Veraison's own Docker deployment (https://github.com/veraison/services),
# at a pinned revision, optionally with extra attestation schemes built in.
# The deployment's certificates name only localhost, so the tests run on the
# host that runs the deployment.

set -euo pipefail

OSFV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERAISON_REPO="${VERAISON_REPO:-https://github.com/veraison/services.git}"
VERAISON_REF="${VERAISON_REF:-v0.0.261100}"
VERAISON_SRC="${VERAISON_SRC:-${XDG_CACHE_HOME:-$HOME/.cache}/osfv/veraison-services}"

usage() {
    cat <<EOF
Usage: $0 <command> [arguments]

Commands:
  deploy [-s NAME=DIR]...  Fetch Veraison ${VERAISON_REF} into ${VERAISON_SRC},
                           copy each scheme DIR to scheme/NAME (a scheme with
                           a plugin/, or a library schemes import), build it in,
                           and start the deployment (Veraison's Docker deployment).
  env                      Print the exports the tests read, for eval.
  check [MEDIA_TYPE]...    Check that the verifier is READY and takes every
                           MEDIA_TYPE, that a challenge-response session opens,
                           and that Keycloak grants a provisioning token.
  status|start|stop        Run the deployment's own frontend command.
  clear-stores             Empty the verifier's trust anchor and endorsement
                           stores, for provisioning new references.

Environment:
  VERAISON_REPO  repository to fetch (default: ${VERAISON_REPO})
  VERAISON_REF   revision to deploy (default: ${VERAISON_REF})
  VERAISON_SRC   checkout directory (default: ${VERAISON_SRC})
  VERAISON_UBUNTU_MIRROR
                 http:// Ubuntu mirror the Ubuntu-based images install from,
                 e.g. http://pl.archive.ubuntu.com/ubuntu (default: the
                 images' own sources)

Example:
  $0 deploy -s firme=../veraison-firme/firme -s firme-rdv3=../veraison-firme/firme-rdv3
  eval "\$($0 env)"
  $0 check 'application/eat+cwt'
EOF
    exit 1
}

fetch() {
    if [ ! -d "${VERAISON_SRC}/.git" ]; then
        mkdir -p "$(dirname "${VERAISON_SRC}")"
        git clone "${VERAISON_REPO}" "${VERAISON_SRC}"
    fi
    git -C "${VERAISON_SRC}" fetch --tags origin
    git -C "${VERAISON_SRC}" checkout --detach "${VERAISON_REF}"
}

add_scheme() {
    local name="${1%%=*}" dir="${1#*=}"
    if [ -z "${name}" ] || [ "${name}" = "$1" ] || [ ! -d "${dir}" ]; then
        echo "Scheme '$1' is not NAME=DIR with an existing DIR" >&2
        exit 1
    fi
    if [ ! -f "${dir}/Makefile" ]; then
        echo "Scheme ${dir} has no Makefile (see scheme/example in Veraison)" >&2
        exit 1
    fi
    rm -rf "${VERAISON_SRC}/scheme/${name}"
    cp -r "${dir}" "${VERAISON_SRC}/scheme/${name}"
    grep -qx "SUBDIR += ${name}" "${VERAISON_SRC}/scheme/Makefile" ||
        sed -i "/^SUBDIR += common$/a SUBDIR += ${name}" "${VERAISON_SRC}/scheme/Makefile"
    if [ -d "${dir}/plugin" ]; then
        echo "Scheme ${name}: ${dir}"
    else
        echo "Scheme library ${name}: ${dir}"
    fi
}

# Points the apt sources of every Ubuntu-based image of the deployment at
# mirror $1, an http:// URL: the base image has no CA certificates yet.
use_ubuntu_mirror() {
    local mirror="${1%/}" dockerfile
    for dockerfile in "${VERAISON_SRC}"/deployments/docker/src/*.docker; do
        grep -q '^FROM ubuntu' "${dockerfile}" || continue
        awk -v mirror="${mirror}" '
            { print }
            /^FROM ubuntu/ {
                printf "RUN sed -i -e \"s#http://archive.ubuntu.com/ubuntu#%s#g\" ", mirror
                printf "-e \"s#http://security.ubuntu.com/ubuntu#%s#g\" ", mirror
                print "/etc/apt/sources.list.d/ubuntu.sources"
            }' "${dockerfile}" >"${dockerfile}.new"
        mv "${dockerfile}.new" "${dockerfile}"
        echo "Ubuntu mirror ${mirror}: $(basename "${dockerfile}")"
    done
}

deploy() {
    local schemes=()
    while getopts ":s:" opt; do
        case "${opt}" in
        s) schemes+=("${OPTARG}") ;;
        *) usage ;;
        esac
    done
    fetch
    # Schemes and a mirror an earlier deploy set go with the checkout reset.
    git -C "${VERAISON_SRC}" checkout -- scheme/Makefile deployments/docker/src
    git -C "${VERAISON_SRC}" clean -fdq scheme/
    for scheme in "${schemes[@]}"; do
        add_scheme "${scheme}"
    done
    if [ -n "${VERAISON_UBUNTU_MIRROR:-}" ]; then
        use_ubuntu_mirror "${VERAISON_UBUNTU_MIRROR}"
    fi
    # make docker-deploy without its prune step, which removes every dangling
    # image of the host, not only Veraison's.
    make -C "${VERAISON_SRC}/deployments/docker" builder build deploy deployment
    "${VERAISON_SRC}/deployments/docker/veraison" start
}

# The deployment's ports (deployments/docker/deployment.cfg) and its root CA;
# a value already in the environment is kept.
set_env() {
    export VERAISON_URL="${VERAISON_URL:-https://localhost:8443}"
    export VERAISON_PROVISIONING_URL="${VERAISON_PROVISIONING_URL:-https://localhost:9443}"
    export VERAISON_KEYCLOAK_URL="${VERAISON_KEYCLOAK_URL:-https://localhost:11111}"
    export VERAISON_CA="${VERAISON_CA:-${VERAISON_SRC}/deployments/docker/src/certs/rootCA.crt}"
}

print_env() {
    set_env
    for var in VERAISON_URL VERAISON_PROVISIONING_URL VERAISON_KEYCLOAK_URL VERAISON_CA; do
        printf 'export %s=%q\n' "${var}" "${!var}"
    done
}

check() {
    set_env
    if [ ! -f "${VERAISON_CA}" ]; then
        echo "No CA at ${VERAISON_CA}: run '$0 deploy' or set VERAISON_CA" >&2
        exit 1
    fi
    python3 - "$@" <<EOF
import sys
sys.path.insert(0, "${OSFV_DIR}/lib")
import veraison_rp as rp

try:
    info = rp.get_veraison_info(sys.argv[1:])
    print(f"verification: {info.get('service-state')}, takes:")
    for media_type in info.get("media-types", []):
        print(f"  {media_type}")
    session, nonce = rp.new_veraison_session()
    print(f"session: {session} (nonce {len(nonce) // 2} bytes)")
    rp.delete_veraison_session(session)
    _, context = rp._config()
    rp._keycloak_token(context)
    print("provisioning: Keycloak grants a token")
except AssertionError as error:
    sys.exit(f"FAIL: {error}")
EOF
}

frontend() {
    "${VERAISON_SRC}/deployments/docker/veraison" "$1"
}

[ "$#" -ge 1 ] || usage
command="$1"
shift
case "${command}" in
deploy) deploy "$@" ;;
env) print_env ;;
check) check "$@" ;;
status | start | stop | clear-stores) frontend "${command}" ;;
*) usage ;;
esac
