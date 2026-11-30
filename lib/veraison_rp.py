# SPDX-FileCopyrightText: 2026 3mdeb <contact@3mdeb.com>
#
# SPDX-License-Identifier: Apache-2.0

"""A relying party for the Veraison verification service, for the FIRME
attestation tests in firme-attestation/.

The runner plays the relying party in the RATS background-check model
(RFC 9334): it opens a challenge-response session on the Veraison verification
service, which picks the nonce, has the DUT answer it with attestation evidence,
hands the evidence to the session and gets an attestation result back. The
result is an EAR (draft-ietf-rats-ear), a JWT the verifier signs with the key it
publishes at /.well-known/veraison/verification. This module checks the
signature, the nonce and the claims, with the standard library and
cryptography only. It knows no attestation scheme: the evidence media types, the
CMW collection layout and the submod names come from the caller.

The service is VERAISON_URL, by default https://localhost:8443, with
VERAISON_CA, the root CA of its TLS certificates.
"""

import base64
import json
import os
import ssl
import struct
import time
import urllib.error
import urllib.parse
import urllib.request

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric import utils as ec_utils

SESSION_MEDIA_TYPE = "application/vnd.veraison.challenge-response-session+json"
WELL_KNOWN_MEDIA_TYPE = "application/vnd.veraison.discovery+json"
# AR4SI trustworthiness tiers (draft-ietf-rats-ar4si, section 3.2).
TIERS = (
    (0, 1, "none"),
    (2, 31, "affirming"),
    (32, 95, "warning"),
    (96, 127, "contraindicated"),
)
CURVES = {
    "P-256": (ec.SECP256R1, hashes.SHA256, 32),
    "P-384": (ec.SECP384R1, hashes.SHA384, 48),
}
JWS_ALGS = {"ES256": "P-256", "ES384": "P-384"}
CHALLENGE_SIZE = 64


def _config(url=None, ca=None):
    url = (url or os.environ.get("VERAISON_URL") or "https://localhost:8443").rstrip(
        "/"
    )
    ca = ca or os.environ.get("VERAISON_CA") or ""
    context = ssl.create_default_context(cafile=ca or None)
    return url, context


def _request(method, url, context, body=None, headers=None, expect=(200,)):
    request = urllib.request.Request(
        url, data=body, method=method, headers=headers or {}
    )
    try:
        with urllib.request.urlopen(request, context=context, timeout=60) as response:
            status, location, data = (
                response.status,
                response.headers.get("Location"),
                response.read(),
            )
    except urllib.error.HTTPError as error:
        detail = error.read().decode("utf-8", "replace")
        raise AssertionError(
            f"{method} {url} answered {error.code}: {detail}"
        ) from None
    except urllib.error.URLError as error:
        raise AssertionError(f"{method} {url} failed: {error.reason}") from None
    if status not in expect:
        raise AssertionError(
            f"{method} {url} answered {status}, expected {expect}: {data[:500]!r}"
        )
    return status, location, data


def _b64url(text):
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def _bytes(hex_dump):
    return bytes.fromhex("".join(str(hex_dump).split()))


def _keycloak_token(context):
    """Returns a bearer token for the provisioning API from the deployment's
    Keycloak. The user and the client are the demo ones Veraison's Docker
    deployment ships (deployments/docker/src/cocli-config.yaml.template)."""
    url = os.environ.get("VERAISON_KEYCLOAK_URL", "https://localhost:11111")
    form = urllib.parse.urlencode(
        {
            "grant_type": "password",
            "client_id": os.environ.get("VERAISON_CLIENT_ID", "veraison-client"),
            "client_secret": os.environ.get(
                "VERAISON_CLIENT_SECRET", "YifmabB4cVSPPtFLAmHfq7wKaEHQn10Z"
            ),
            "username": os.environ.get("VERAISON_PROVISIONER", "veraison-provisioner"),
            "password": os.environ.get("VERAISON_PROVISIONER_PASSWORD", "veraison"),
        }
    ).encode()
    _, _, data = _request(
        "POST",
        f"{url}/realms/veraison/protocol/openid-connect/token",
        context,
        body=form,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
    )
    return json.loads(data)["access_token"]


def provision_corim(corim_path, profile, ca=None):
    """Submits the unsigned CoRIM at ${corim_path} to the provisioning API,
    VERAISON_PROVISIONING_URL, by default https://localhost:9443, with the
    media type of CoRIM profile ${profile}. Waits for an asynchronous
    submission to end, and fails unless it succeeds."""
    _, context = _config(None, ca)
    url = os.environ.get("VERAISON_PROVISIONING_URL", "https://localhost:9443").rstrip(
        "/"
    )
    with open(corim_path, "rb") as corim:
        body = corim.read()
    headers = {
        "Content-Type": f'application/rim+cbor; profile="{profile}"',
        "Accept": "application/vnd.veraison.provisioning-session+json",
        "Authorization": f"Bearer {_keycloak_token(context)}",
    }
    _, location, data = _request(
        "POST",
        f"{url}/endorsement-provisioning/v1/submit",
        context,
        body=body,
        headers=headers,
        expect=(200, 201),
    )
    session = json.loads(data)
    deadline = time.monotonic() + 60
    while (
        session.get("status") == "processing"
        and location
        and time.monotonic() < deadline
    ):
        time.sleep(1)
        _, _, data = _request(
            "GET", urllib.parse.urljoin(url + "/", location), context, headers=headers
        )
        session = json.loads(data)
    if session.get("status") != "success":
        raise AssertionError(
            f"Provisioning {corim_path} ended {session.get('status')}: {session.get('failure-reason')}"
        )


def get_veraison_info(media_types=(), url=None, ca=None):
    """Returns the verification service's well-known document: its EAR key,
    the evidence media types it takes and its state. Fails when the service
    does not answer, is not ready, or does not take every type of
    ${media_types}."""
    url, context = _config(url, ca)
    _, _, data = _request(
        "GET",
        f"{url}/.well-known/veraison/verification",
        context,
        headers={"Accept": WELL_KNOWN_MEDIA_TYPE},
    )
    info = json.loads(data)
    if isinstance(media_types, str):
        media_types = [media_types]
    missing = [t for t in media_types if t and t not in info.get("media-types", [])]
    if missing:
        raise AssertionError(
            f"The verifier at {url} does not take {', '.join(missing)}; it takes {info.get('media-types')}. "
            "Is the attestation scheme deployed?"
        )
    if info.get("service-state") != "READY":
        raise AssertionError(
            f"The verifier at {url} is {info.get('service-state')}, not READY"
        )
    return info


def new_veraison_session(nonce_size=CHALLENGE_SIZE, nonce_hex=None, url=None, ca=None):
    """Opens a challenge-response session with a nonce of ${nonce_size} bytes
    the verifier picks. With ${nonce_hex}, the session uses that nonce
    instead, which only replaying a recorded token needs: a fresh appraisal
    lets the verifier pick it. Returns the session URL and the nonce as hex."""
    url, context = _config(url, ca)
    if nonce_hex:
        nonce_b64 = base64.urlsafe_b64encode(_bytes(nonce_hex)).decode().rstrip("=")
        query = f"nonce={nonce_b64}"
    else:
        query = f"nonceSize={int(nonce_size)}"
    new_session = f"{url}/challenge-response/v1/newSession"
    _, location, data = _request(
        "POST",
        f"{new_session}?{query}",
        context,
        headers={"Accept": SESSION_MEDIA_TYPE},
        expect=(201,),
    )
    session = json.loads(data)
    if not location:
        raise AssertionError("The new session has no Location")
    nonce = _b64url(session["nonce"])
    if nonce_hex and nonce != _bytes(nonce_hex):
        raise AssertionError(
            f"The session nonce is {nonce.hex()}, asked for {nonce_hex}"
        )
    if not nonce_hex and len(nonce) != int(nonce_size):
        raise AssertionError(
            f"The session nonce has {len(nonce)} bytes, asked for {nonce_size}"
        )
    # Location is relative to the newSession URL: session/<id>.
    return urllib.parse.urljoin(new_session, location), nonce.hex()


def submit_evidence_to_veraison(
    session_url, evidence_hex, media_type, ca=None, wait=60
):
    """Posts the evidence, of ${media_type}, to the session and returns the
    EAR the verifier issues, as the compact JWT. Polls an asynchronous session for up to
    ${wait} seconds. Fails when the session fails or holds no result."""
    _, context = _config(None, ca)
    status, _, data = _request(
        "POST",
        session_url,
        context,
        body=_bytes(evidence_hex),
        headers={"Content-Type": media_type, "Accept": SESSION_MEDIA_TYPE},
        expect=(200, 202),
    )
    session = json.loads(data)
    deadline = time.monotonic() + float(wait)
    while session.get("status") == "processing" and time.monotonic() < deadline:
        time.sleep(1)
        _, _, data = _request(
            "GET", session_url, context, headers={"Accept": SESSION_MEDIA_TYPE}
        )
        session = json.loads(data)
    if session.get("status") != "complete" or not session.get("result"):
        raise AssertionError(
            f"The session ended {session.get('status')} with no result: {session}"
        )
    return session["result"]


def delete_veraison_session(session_url, ca=None):
    """Deletes the session. A session the verifier already dropped is not an
    error."""
    _, context = _config(None, ca)
    try:
        _request("DELETE", session_url, context, expect=(204,))
    except AssertionError as error:
        if " 404" not in str(error):
            raise


def _public_key(jwk):
    if jwk.get("kty") != "EC" or jwk.get("crv") not in CURVES:
        raise AssertionError(f"The EAR key is not an EC P-256 or P-384 JWK: {jwk}")
    curve, _, _ = CURVES[jwk["crv"]]
    x = int.from_bytes(_b64url(jwk["x"]), "big")
    y = int.from_bytes(_b64url(jwk["y"]), "big")
    return ec.EllipticCurvePublicNumbers(x, y, curve()).public_key()


def ear_should_verify(ear_jwt, info=None, url=None, ca=None, max_age=300):
    """Checks the EAR's JWS signature with the verifier's published key, and
    that it was issued in the last ${max_age} seconds and has not expired.
    Returns the claims."""
    info = info or get_veraison_info(url=url, ca=ca)
    try:
        header_b64, payload_b64, signature_b64 = str(ear_jwt).strip().split(".")
    except ValueError:
        raise AssertionError(
            "The EAR is not a compact JWS (three dot-separated parts)"
        ) from None
    header = json.loads(_b64url(header_b64))
    jwk = info["ear-verification-key"]
    if header.get("alg") not in JWS_ALGS or JWS_ALGS[header["alg"]] != jwk.get("crv"):
        raise AssertionError(
            f"The EAR is signed with {header.get('alg')}, the verifier's key is {jwk.get('crv')}"
        )
    _, hash_type, size = CURVES[jwk["crv"]]
    signature = _b64url(signature_b64)
    if len(signature) != 2 * size:
        raise AssertionError(
            f"The EAR signature has {len(signature)} bytes, expected {2 * size}"
        )
    der = ec_utils.encode_dss_signature(
        int.from_bytes(signature[:size], "big"), int.from_bytes(signature[size:], "big")
    )
    try:
        _public_key(jwk).verify(
            der, f"{header_b64}.{payload_b64}".encode(), ec.ECDSA(hash_type())
        )
    except InvalidSignature:
        raise AssertionError(
            "The EAR signature does not verify with the verifier's key"
        ) from None
    claims = json.loads(_b64url(payload_b64))
    now = time.time()
    issued = claims.get("iat")
    if (
        not isinstance(issued, (int, float))
        or not now - float(max_age) <= issued <= now + 60
    ):
        raise AssertionError(
            f"The EAR was issued at {issued}, not in the last {max_age} seconds"
        )
    expires = claims.get("exp")
    if isinstance(expires, (int, float)) and expires < now:
        raise AssertionError(f"The EAR expired at {expires}")
    return claims


def ear_nonce_should_be(claims, nonce_hex):
    """Checks that the EAR answers the session nonce: eat_nonce, base64url
    in the EAR, holds the nonce the verifier picked."""
    nonce = claims.get("eat_nonce")
    if nonce is None:
        raise AssertionError("The EAR has no eat_nonce")
    if _b64url(nonce) != _bytes(nonce_hex):
        raise AssertionError(
            f"The EAR's eat_nonce is {_b64url(nonce).hex()}, the session nonce is {nonce_hex}"
        )


def _submod(claims, name):
    submods = claims.get("submods") or {}
    if name not in submods:
        raise AssertionError(
            f"The EAR has no submod {name}, only {', '.join(submods) or 'none'}"
        )
    return submods[name]


def tier(value):
    """Returns the AR4SI tier of a trustworthiness claim value."""
    for low, high, name in TIERS:
        if low <= int(value) <= high:
            return name
    return "none"


def get_ear_status(claims, submod):
    """Returns ear.status of ${submod}."""
    return _submod(claims, submod).get("ear.status")


def get_trust_vector(claims, submod):
    """Returns the trustworthiness vector of ${submod} as a dict of claim
    name to value."""
    return dict(_submod(claims, submod).get("ear.trustworthiness-vector") or {})


def ear_status_should_be(claims, submod, expected):
    """Checks ear.status of ${submod}."""
    status = get_ear_status(claims, submod)
    if status != expected:
        raise AssertionError(
            f"{submod} is {status}, expected {expected}; trust vector {get_trust_vector(claims, submod)}"
        )


def trust_vector_should_include(claims, submod, **expected):
    """Checks claims of the trust vector of ${submod}, given as
    name=value pairs, for example executables=2."""
    vector = get_trust_vector(claims, submod)
    wrong = {
        name: vector.get(name)
        for name, value in expected.items()
        if vector.get(name) != int(value)
    }
    if wrong:
        raise AssertionError(
            f"{submod}: {wrong} differ from {expected}; the whole vector is {vector}"
        )


def get_annotated_evidence(claims, submod):
    """Returns what the scheme annotated ${submod} with,
    ear.veraison.annotated-evidence, or an empty dict."""
    return dict(_submod(claims, submod).get("ear.veraison.annotated-evidence") or {})


def summarize_ear(claims):
    """Returns a one-line summary of the EAR per submod, for the log."""
    parts = []
    for name, submod in sorted((claims.get("submods") or {}).items()):
        vector = submod.get("ear.trustworthiness-vector") or {}
        parts.append(
            f"{name} {submod.get('ear.status')} "
            + " ".join(f"{k}={v}" for k, v in sorted(vector.items()))
        )
    return "; ".join(parts)


def ear_should_report_failed_verification(claims):
    """Checks that the verifier rejected the evidence before appraising it:
    the EAR is contraindicated and every claim of its one submod is 99,
    crypto validation failed. VTS reports a failed signature, chain or
    freshness check this way (ValidateEvidenceIntegrity, scheme README)."""
    submods = claims.get("submods") or {}
    if len(submods) != 1:
        raise AssertionError(
            f"The EAR has submods {', '.join(submods)}: the evidence was appraised"
        )
    ((name, submod),) = submods.items()
    vector = submod.get("ear.trustworthiness-vector") or {}
    if submod.get("ear.status") != "contraindicated" or set(vector.values()) != {99}:
        raise AssertionError(
            f"{name} is {submod.get('ear.status')} with {vector}, expected every claim 99"
        )


def tamper_ear(ear_jwt):
    """Returns the EAR with its payload changed: ear.status of every submod
    set to affirming, the signature kept."""
    header, payload, signature = str(ear_jwt).strip().split(".")
    claims = json.loads(_b64url(payload))
    for submod in (claims.get("submods") or {}).values():
        submod["ear.status"] = "affirming"
    forged = base64.urlsafe_b64encode(json.dumps(claims).encode()).decode().rstrip("=")
    return f"{header}.{forged}.{signature}"


def write_hex_to_file(hex_dump, path):
    """Writes the bytes of an xxd -p dump to ${path} on the runner."""
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "wb") as out:
        out.write(_bytes(hex_dump))
    return path


def _cbor_head(major, value):
    if value < 24:
        return bytes([major << 5 | value])
    for code, size in ((24, 1), (25, 2), (26, 4), (27, 8)):
        if value < 1 << (8 * size):
            return bytes([major << 5 | code]) + value.to_bytes(size, "big")
    raise ValueError(f"{value} does not fit a CBOR head")


def _cbor(item):
    """Encodes the strings, byte strings, arrays and maps a CMW collection
    holds, with definite lengths."""
    if isinstance(item, bytes):
        return _cbor_head(2, len(item)) + item
    if isinstance(item, str):
        raw = item.encode("utf-8")
        return _cbor_head(3, len(raw)) + raw
    if isinstance(item, (list, tuple)):
        return _cbor_head(4, len(item)) + b"".join(_cbor(i) for i in item)
    if isinstance(item, dict):
        return _cbor_head(5, len(item)) + b"".join(
            _cbor(k) + _cbor(v) for k, v in item.items()
        )
    if isinstance(item, int) and item >= 0:
        return _cbor_head(0, item)
    raise TypeError(f"cannot encode {type(item).__name__}")


def make_evidence_bundle(items, collection_type):
    """Returns a CBOR CMW collection (draft-ietf-rats-msg-wrap) as hex: a map
    of the collection type (__cmwc_t) and one CMW record [media type, value]
    per entry of ${items}, a dict of label to (media type, value as hex)."""
    bundle = {"__cmwc_t": collection_type}
    for label, (media_type, value_hex) in items.items():
        bundle[label] = [media_type, _bytes(value_hex)]
    return _cbor(bundle).hex()


def submit_evidence_bundle_to_veraison(
    session_url, items, collection_type, ca=None, wait=60
):
    """Posts a CMW collection of ${items} (see Make Evidence Bundle), as
    application/cmw+cbor with the collection type, and returns the EAR."""
    return submit_evidence_to_veraison(
        session_url,
        make_evidence_bundle(items, collection_type),
        media_type=f'application/cmw+cbor; cmwc_t="{collection_type}"',
        ca=ca,
        wait=wait,
    )


# The Arm DRTM event log (DEN0113 1.4B, section 3.17): a TCG crypto-agile log
# whose DCE events end with the last EVTYPE_ARM_SEPARATOR. Events after it are
# the launched kernel's.
EV_NO_ACTION = 0x3
EVTYPE_ARM_SEPARATOR = 0x900A


def _event_log(data):
    """Returns the events of a crypto-agile log as (type, [(digest offset,
    digest size)], data)."""
    if len(data) < 32 or struct.unpack_from("<I", data, 4)[0] != EV_NO_ACTION:
        raise AssertionError("The event log does not start with a Spec ID event")
    (size,) = struct.unpack_from("<I", data, 28)
    spec = data[32 : 32 + size]
    if not spec.startswith(b"Spec ID Event03\0"):
        raise AssertionError("The event log is not crypto-agile")
    (count,) = struct.unpack_from("<I", spec, 24)
    sizes = dict(struct.unpack_from("<HH", spec, 28 + 4 * i) for i in range(count))
    offset, events = 32 + size, []
    while offset < len(data):
        try:
            _, ev_type, digests = struct.unpack_from("<III", data, offset)
            offset += 12
            spans = []
            for _ in range(digests):
                (alg,) = struct.unpack_from("<H", data, offset)
                spans.append((offset + 2, sizes[alg]))
                offset += 2 + sizes[alg]
            (data_size,) = struct.unpack_from("<I", data, offset)
            offset += 4
        except (struct.error, KeyError):
            raise AssertionError(
                f"The event log is malformed at event {len(events) + 1}"
            ) from None
        events.append((ev_type, spans, bytes(data[offset : offset + data_size])))
        offset += data_size
    return events


def change_event_digest(log_hex, description):
    """Returns the Arm DRTM event log with one byte of every digest of the
    kernel event ${description} flipped, the events and their data kept.
    The kernel's events are those after the DCE's last separator, and an
    event's description is its data as text, as Secure Launch logs it
    (CMDLINE, initrd, ...)."""
    data = bytearray(_bytes(log_hex))
    events = _event_log(data)
    separators = [
        i for i, (ev_type, _, _) in enumerate(events) if ev_type == EVTYPE_ARM_SEPARATOR
    ]
    if not separators:
        raise AssertionError("The event log has no EVTYPE_ARM_SEPARATOR")
    changed = 0
    for _, spans, event_data in events[separators[-1] + 1 :]:
        if event_data.rstrip(b"\0").decode("ascii", "replace") != description:
            continue
        for start, _ in spans:
            data[start] ^= 0x01
            changed += 1
    if not changed:
        raise AssertionError(f"The event log has no kernel event {description}")
    return data.hex()


def tamper_token(token_hex, offset_from_end=1):
    """Returns the token with one byte flipped, by default the last byte,
    which in a COSE_Sign1 or a collection ending with one is inside a
    signature."""
    data = bytearray(_bytes(token_hex))
    data[-int(offset_from_end)] ^= 0x01
    return data.hex()
