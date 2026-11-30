#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 3mdeb <contact@3mdeb.com>
#
# SPDX-License-Identifier: Apache-2.0

"""CoRIM maker of the firme-rdv3 Veraison scheme.

Writes the CoMID and CoRIM templates (the JSON Veraison's cocli takes) of a
reference boot's evidence, for lib/veraison_provision.py --maker:

    firme_rdv3_corim.py --iak IAK.pem --output-dir DIR EVIDENCE [LOG]

EVIDENCE is the scheme's CBOR CMW collection: the platform token, the TPM
quote and its attestation key, and optionally the Arm DRTM event log, which
LOG, when given, replaces. DIR gets

- comid-ta.json: the trust anchors, the initial attestation key IAK.pem and
  the attestation key, for the token's implementation and instance IDs;
- comid-rv.json: the reference values, for the implementation ID: the
  platform config and software components of the token, the quote's PCR
  digest and, with a log, the fold of the DCE's events and every kernel
  event;
- corim.json: the CoRIM, with the scheme's profile.

The platform token does not carry the key that signs it, so IAK.pem, a PEM
public key, comes from the platform's provisioning (on the FVP, RSE's
attestation key).
"""

import argparse
import base64
import hashlib
import json
import os
import struct
import sys

from cryptography.hazmat.primitives import serialization

COLLECTION_TYPE = "tag:3mdeb.com,2026:firme-rdv3#1.0.0"
PROFILE = "tag:3mdeb.com,2026:firme-rdv3/corim#1.0.0"
TOKEN, QUOTE, AK, EVENT_LOG = "token", "quote", "ak-pub", "event-log"

CLAIM_INSTANCE_ID = 256
CLAIM_IMPL_ID = 2396
CLAIM_SW_COMPONENTS = 2399
CLAIM_PLATFORM_CONFIG = 2401
SW_TYPE, SW_VALUE = 1, 2

EV_NO_ACTION = 0x3
EVTYPE_ARM_NO_ACTION = 0x9000 + 13
EVTYPE_ARM_SEPARATOR = 0x9000 + 10
TPM_HASH = {0x000B: hashlib.sha256, 0x000C: hashlib.sha384, 0x000D: hashlib.sha512}
# IANA Named Information hash IDs of CoMID digests, by digest size.
NI_HASH = {32: 1, 48: 7, 64: 8}


class CBORError(ValueError):
    pass


def _cbor_decode(data, offset=0):
    """Decodes one CBOR item of definite length at ${offset}: integers, byte
    and text strings, arrays, maps, tags (as their content) and the simple
    values false, true and null. Returns the item and the next offset."""
    if offset >= len(data):
        raise CBORError("CBOR ends early")
    initial = data[offset]
    major, info = initial >> 5, initial & 0x1F
    offset += 1
    if info < 24:
        value = info
    elif info in (24, 25, 26, 27):
        size = 1 << (info - 24)
        if offset + size > len(data):
            raise CBORError("CBOR ends early")
        value = int.from_bytes(data[offset : offset + size], "big")
        offset += size
    else:
        raise CBORError(f"unsupported CBOR additional information {info}")

    if major == 0:
        return value, offset
    if major == 1:
        return -1 - value, offset
    if major in (2, 3):
        if offset + value > len(data):
            raise CBORError("CBOR ends inside a string")
        raw = bytes(data[offset : offset + value])
        return (raw if major == 2 else raw.decode("utf-8")), offset + value
    if major == 4:
        items = []
        for _ in range(value):
            item, offset = _cbor_decode(data, offset)
            items.append(item)
        return items, offset
    if major == 5:
        items = {}
        for _ in range(value):
            key, offset = _cbor_decode(data, offset)
            items[key], offset = _cbor_decode(data, offset)
        return items, offset
    if major == 6:
        return _cbor_decode(data, offset)
    if major == 7 and value in (20, 21, 22):
        return {20: False, 21: True, 22: None}[value], offset
    raise CBORError(f"unsupported CBOR major type {major}")


def cbor_loads(data):
    item, offset = _cbor_decode(data)
    if offset != len(data):
        raise CBORError(f"{len(data) - offset} bytes after the CBOR item")
    return item


def unpack_collection(data):
    """Returns the records of a CBOR CMW collection of the scheme, by label:
    the value of each [media type, value] record."""
    try:
        bundle = cbor_loads(data)
    except CBORError as error:
        raise SystemExit(f"evidence is not a CBOR CMW collection: {error}")
    if not isinstance(bundle, dict) or bundle.get("__cmwc_t") != COLLECTION_TYPE:
        raise SystemExit(f"evidence is not a CMW collection of type {COLLECTION_TYPE}")
    records = {}
    for label, record in bundle.items():
        if label == "__cmwc_t":
            continue
        if not isinstance(record, list) or len(record) < 2 or not isinstance(record[1], bytes):
            raise SystemExit(f"evidence {label} is not a CMW record")
        records[label] = record[1]
    for label in (TOKEN, QUOTE, AK):
        if label not in records:
            raise SystemExit(f"evidence has no {label}")
    return records


def token_claims(token):
    """Returns the claims of a COSE_Sign1 platform token, tagged or not."""
    sign1 = cbor_loads(token)
    if not isinstance(sign1, list) or len(sign1) != 4 or not isinstance(sign1[2], bytes):
        raise SystemExit("platform token is not a COSE_Sign1")
    claims = cbor_loads(sign1[2])
    if not isinstance(claims, dict):
        raise SystemExit("platform token payload is not a claims map")
    for key in (CLAIM_IMPL_ID, CLAIM_INSTANCE_ID, CLAIM_PLATFORM_CONFIG):
        if not isinstance(claims.get(key), bytes):
            raise SystemExit(f"platform token has no claim {key}")
    if not isinstance(claims.get(CLAIM_SW_COMPONENTS), list):
        raise SystemExit(f"platform token has no claim {CLAIM_SW_COMPONENTS}")
    return claims


def parse_quote(attest):
    """Returns the PCR bank, the PCRs and the PCR digest of a TPMS_ATTEST of
    a quote of one bank."""
    try:
        magic, typ = struct.unpack_from(">IH", attest, 0)
        offset = 6
        for _ in range(2):  # qualifiedSigner, extraData
            (size,) = struct.unpack_from(">H", attest, offset)
            offset += 2 + size
        offset += 17 + 8  # clockInfo, firmwareVersion
        (count,) = struct.unpack_from(">I", attest, offset)
        offset += 4
        if magic != 0xFF544347 or typ != 0x8018:
            raise SystemExit("quote is not a TPMS_ATTEST of a quote")
        if count != 1:
            raise SystemExit(f"quote selects {count} PCR banks, the scheme takes one")
        bank, select_size = struct.unpack_from(">HB", attest, offset)
        offset += 3
        select = attest[offset : offset + select_size]
        offset += select_size
        (size,) = struct.unpack_from(">H", attest, offset)
        digest = attest[offset + 2 : offset + 2 + size]
        if len(digest) != size:
            raise struct.error("quote ends inside its PCR digest")
    except struct.error as error:
        raise SystemExit(f"quote is not a TPMS_ATTEST: {error}")
    pcrs = [8 * i + bit for i, byte in enumerate(select) for bit in range(8) if byte >> bit & 1]
    return bank, pcrs, digest


def parse_event_log(data):
    """Returns the events of a crypto-agile event log, (PCR, type, digests by
    algorithm, data), and the number of events up to the last separator."""
    try:
        if struct.unpack_from("<I", data, 4)[0] != EV_NO_ACTION:
            raise SystemExit("event log does not start with a Spec ID event")
        (spec_size,) = struct.unpack_from("<I", data, 28)
        spec = data[32 : 32 + spec_size]
        if not spec.startswith(b"Spec ID Event03\x00"):
            raise SystemExit("event log is not crypto-agile")
        (count,) = struct.unpack_from("<I", spec, 24)
        sizes = dict(struct.unpack_from("<HH", spec, 28 + 4 * i) for i in range(count))
        events, offset = [], 32 + spec_size
        while offset < len(data):
            pcr, typ, ndigests = struct.unpack_from("<III", data, offset)
            offset += 12
            digests = {}
            for _ in range(ndigests):
                (alg,) = struct.unpack_from("<H", data, offset)
                if alg not in sizes:
                    raise SystemExit(f"event log has a digest of algorithm 0x{alg:x} its Spec ID event does not list")
                digests[alg] = data[offset + 2 : offset + 2 + sizes[alg]]
                offset += 2 + sizes[alg]
            (size,) = struct.unpack_from("<I", data, offset)
            events.append((pcr, typ, digests, data[offset + 4 : offset + 4 + size]))
            offset += 4 + size
    except struct.error as error:
        raise SystemExit(f"event log ends early: {error}")
    separators = [i for i, ev in enumerate(events) if ev[1] == EVTYPE_ARM_SEPARATOR]
    if not separators:
        raise SystemExit("event log has no EVTYPE_ARM_SEPARATOR")
    return events, separators[-1] + 1


def _extended(event):
    return event[1] not in (EV_NO_ACTION, EVTYPE_ARM_NO_ACTION)


def dce_fold(events, dce, bank):
    """Folds the DCE's extended events of the bank into a zero register."""
    new_hash = TPM_HASH.get(bank)
    if new_hash is None:
        raise SystemExit(f"quote selects PCR bank 0x{bank:x}")
    reg = bytes(new_hash().digest_size)
    for event in filter(_extended, events[:dce]):
        if bank not in event[2]:
            raise SystemExit(f"event of type 0x{event[1]:x} has no digest of algorithm 0x{bank:x}")
        reg = new_hash(reg + event[2][bank]).digest()
    return reg


def kernel_events(events, dce, bank):
    """Returns the kernel's extended events' digests of the bank, by
    description, in order."""
    out = {}
    for event in filter(_extended, events[dce:]):
        if bank in event[2]:
            description = event[3].rstrip(b"\x00").decode("utf-8", "replace")
            out.setdefault(description, [])
            if event[2][bank] not in out[description]:
                out[description].append(event[2][bank])
    return out


def _b64(raw):
    return base64.b64encode(raw).decode()


def _digest(raw):
    """A CoMID digest: its algorithm and its value in unpadded base64url, as
    the CoRIM library reads digests (other byte strings are in base64)."""
    if len(raw) not in NI_HASH:
        raise SystemExit(f"a digest of {len(raw)} bytes has no hash algorithm")
    return [NI_HASH[len(raw)], base64.urlsafe_b64encode(raw).decode().rstrip("=")]


def _measurement(key, value):
    return {"key": {"type": "string", "value": key}, "value": value}


def _class(impl_id):
    return {"id": {"type": "bytes", "value": _b64(impl_id)}}


def _comid(tag_id, triples):
    return {
        "tag-identity": {"id": tag_id},
        "entities": [{"name": "OSFV", "roles": ["tagCreator"]}],
        "triples": triples,
    }


def make_templates(evidence, log, iak_pem):
    """Returns the CoMID and CoRIM templates, by file name."""
    records = unpack_collection(evidence)
    claims = token_claims(records[TOKEN])
    bank, _, pcr_digest = parse_quote(records[QUOTE])
    ak_pem = serialization.load_der_public_key(records[AK]).public_bytes(
        serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo
    )
    iak = serialization.load_pem_public_key(iak_pem).public_bytes(
        serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo
    )
    impl_id, instance_id = claims[CLAIM_IMPL_ID], claims[CLAIM_INSTANCE_ID]

    trust_anchors = _comid(
        "firme-rdv3-trust-anchors",
        {
            "attester-verification-keys": [
                {
                    "environment": {
                        "class": _class(impl_id),
                        "instance": {"type": "ueid", "value": _b64(instance_id)},
                    },
                    "verification-keys": [
                        {"type": "pkix-base64-key", "value": iak.decode()},
                        {"type": "pkix-base64-key", "value": ak_pem.decode()},
                    ],
                }
            ]
        },
    )

    measurements = [
        _measurement(
            "platform-config",
            {"raw-value": {"type": "bytes", "value": _b64(claims[CLAIM_PLATFORM_CONFIG])}},
        )
    ]
    for component in claims[CLAIM_SW_COMPONENTS]:
        value = component.get(SW_VALUE) if isinstance(component, dict) else None
        if not isinstance(value, bytes):
            raise SystemExit("platform token has a software component without a measurement value")
        entry = {"digests": [_digest(value)]}
        if isinstance(component.get(SW_TYPE), str):
            entry["name"] = component[SW_TYPE]
        measurements.append(_measurement("sw-component", entry))
    measurements.append(_measurement("pcr-digest", {"digests": [_digest(pcr_digest)]}))

    log = log if log is not None else records.get(EVENT_LOG)
    if log is not None:
        events, dce = parse_event_log(log)
        measurements.append(_measurement("dce-events", {"digests": [_digest(dce_fold(events, dce, bank))]}))
        for description, digests in kernel_events(events, dce, bank).items():
            measurements.append(
                _measurement("kernel-event", {"name": description, "digests": [_digest(d) for d in digests]})
            )

    reference_values = _comid(
        "firme-rdv3-reference-values",
        {"reference-values": [{"environment": {"class": _class(impl_id)}, "measurements": measurements}]},
    )
    corim = {"corim-id": "firme-rdv3", "profile": {"type": "uri", "value": PROFILE}}
    return {"comid-ta.json": trust_anchors, "comid-rv.json": reference_values, "corim.json": corim}


def main(argv=None):
    parser = argparse.ArgumentParser(
        description=__doc__.splitlines()[0], epilog=__doc__.split("\n\n", 1)[1],
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )  # fmt: skip
    parser.add_argument("evidence", metavar="EVIDENCE", help="the scheme's CMW collection")
    parser.add_argument("log", metavar="LOG", nargs="?", help="the Arm DRTM event log of the same boot")
    parser.add_argument("--iak", required=True, help="the platform's initial attestation key, a PEM public key")
    parser.add_argument("--output-dir", required=True, help="where the templates go")
    args = parser.parse_args(argv)

    with open(args.evidence, "rb") as f:
        evidence = f.read()
    log = None
    if args.log:
        with open(args.log, "rb") as f:
            log = f.read()
    with open(args.iak, "rb") as f:
        iak = f.read()
    os.makedirs(args.output_dir, exist_ok=True)
    for name, template in make_templates(evidence, log, iak).items():
        with open(os.path.join(args.output_dir, name), "w") as f:
            json.dump(template, f, indent=2)
            f.write("\n")
        print(os.path.join(args.output_dir, name))


if __name__ == "__main__":
    sys.exit(main())
