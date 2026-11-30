# SPDX-FileCopyrightText: 2026 3mdeb <contact@3mdeb.com>
#
# SPDX-License-Identifier: Apache-2.0

"""Tests of the firme-rdv3 CoRIM maker, on evidence built here: a CMW
collection of an unsigned platform token, a TPMS_ATTEST of a quote and an
attestation key, and a crypto-agile event log."""

import base64
import hashlib
import json
import os
import struct
import sys

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import firme_rdv3_corim as maker  # noqa: E402
import veraison_rp as rp  # noqa: E402

IMPL_ID = bytes([0x7F]) * 32
INSTANCE_ID = bytes([0x01]) + bytes([0xA0]) * 32

LAUNCH = [
    (17, 0x9001, b"DCE"),
    (17, 0x9004, b"DLME"),
    (17, 0x900D, b"note"),
    (17, 0x900A, b"separator"),
    (18, 0xD, b"CMDLINE"),
    (18, 0xD, b"initrd"),
    (18, 0xD, b"initrd"),
]


def sha384(data):
    return hashlib.sha384(data).digest()


def event_log(events, separator=True):
    spec = b"Spec ID Event03\x00" + bytes(8) + struct.pack("<IHHB", 1, 0x000C, 48, 0)
    out = struct.pack("<II", 0, 3) + bytes(20) + struct.pack("<I", len(spec)) + spec
    for pcr, typ, data in events:
        if typ == 0x900A and not separator:
            continue
        out += struct.pack("<IIIH", pcr, typ, 1, 0x000C) + sha384(data)
        out += struct.pack("<I", len(data)) + data
    return out


def quote(pcrs=(17, 18), banks=1, digest=b"\x42" * 32):
    select = bytearray(3)
    for pcr in pcrs:
        select[pcr // 8] |= 1 << (pcr % 8)
    out = struct.pack(">IH", 0xFF544347, 0x8018)
    out += struct.pack(">H", 34) + struct.pack(">H", 0x000B) + bytes(32)  # qualifiedSigner
    out += struct.pack(">H", 4) + b"nonc"  # extraData
    out += bytes(17 + 8)  # clockInfo, firmwareVersion
    out += struct.pack(">I", banks)
    for _ in range(banks):
        out += struct.pack(">HB", 0x000C, 3) + bytes(select)
    out += struct.pack(">H", len(digest)) + digest
    return out


def token(components=None):
    claims = {
        265: "tag:arm.com,2023:cca_platform#1.0.0",
        10: bytes(64),
        2396: IMPL_ID,
        256: INSTANCE_ID,
        2395: 0x3000,
        2401: b"cfg",
        2402: "sha-256",
        2399: components
        if components is not None
        else [{1: "BL2", 2: sha384(b"bl2")}, {2: hashlib.sha256(b"bl31").digest()}],
    }
    return rp._cbor([b"", {}, rp._cbor(claims), b"signature"])


def evidence(ak_der, log=None, token_bytes=None, quote_bytes=None, collection_type=maker.COLLECTION_TYPE):
    items = {
        "token": ("application/eat+cose", (token_bytes or token()).hex()),
        "quote": ("application/vnd.tcg.tpms-attest", (quote_bytes or quote()).hex()),
        "quote-sig": ("application/vnd.tcg.tpmt-signature", "00"),
        "ak-pub": ("application/pkix-key", ak_der.hex()),
    }
    if log is not None:
        items["event-log"] = ("application/vnd.arm.drtm-event-log", log.hex())
    return bytes.fromhex(rp.make_evidence_bundle(items, collection_type))


@pytest.fixture(name="keys")
def fixture_keys():
    ak = ec.generate_private_key(ec.SECP256R1()).public_key()
    iak = ec.generate_private_key(ec.SECP384R1()).public_key()
    der = ak.public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
    pem = iak.public_bytes(serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo)
    return der, pem, ak


def measurements(templates, key):
    rv = templates["comid-rv.json"]["triples"]["reference-values"][0]
    return [m["value"] for m in rv["measurements"] if m["key"]["value"] == key]


def digest_of(value):
    alg, b64 = value["digests"][0]
    return alg, base64.urlsafe_b64decode(b64 + "=" * (-len(b64) % 4))


def test_cbor_loads():
    assert maker.cbor_loads(bytes.fromhex("3863")) == -100
    assert maker.cbor_loads(bytes.fromhex("d8184401020304")) == b"\x01\x02\x03\x04"
    assert maker.cbor_loads(bytes.fromhex("a2016161f5f6")) == {1: "a", True: None}
    assert maker.cbor_loads(rp._cbor({"k": [1, b"x"]})) == {"k": [1, b"x"]}
    with pytest.raises(maker.CBORError, match="after"):
        maker.cbor_loads(bytes.fromhex("0101"))
    with pytest.raises(maker.CBORError, match="ends"):
        maker.cbor_loads(bytes.fromhex("44010203"))
    with pytest.raises(maker.CBORError, match="additional information"):
        maker.cbor_loads(bytes.fromhex("5f"))


def test_templates_with_log(keys):
    der, pem, ak = keys
    templates = maker.make_templates(evidence(der, event_log(LAUNCH)), None, pem)
    assert set(templates) == {"comid-ta.json", "comid-rv.json", "corim.json"}
    assert templates["corim.json"]["profile"] == {"type": "uri", "value": maker.PROFILE}

    ta = templates["comid-ta.json"]["triples"]["attester-verification-keys"][0]
    assert ta["environment"]["class"]["id"] == {"type": "bytes", "value": base64.b64encode(IMPL_ID).decode()}
    assert ta["environment"]["instance"] == {"type": "ueid", "value": base64.b64encode(INSTANCE_ID).decode()}
    keys_pem = [k["value"].encode() for k in ta["verification-keys"]]
    assert keys_pem[0] == pem
    assert serialization.load_pem_public_key(keys_pem[1]) == ak
    rv = templates["comid-rv.json"]["triples"]["reference-values"][0]
    assert "instance" not in rv["environment"]

    assert measurements(templates, "platform-config") == [
        {"raw-value": {"type": "bytes", "value": base64.b64encode(b"cfg").decode()}}
    ]
    components = measurements(templates, "sw-component")
    assert components[0]["name"] == "BL2" and digest_of(components[0]) == (7, sha384(b"bl2"))
    assert "name" not in components[1] and digest_of(components[1]) == (1, hashlib.sha256(b"bl31").digest())
    assert digest_of(measurements(templates, "pcr-digest")[0]) == (1, b"\x42" * 32)

    reg = bytes(48)
    for data in (b"DCE", b"DLME", b"separator"):
        reg = sha384(reg + sha384(data))
    assert digest_of(measurements(templates, "dce-events")[0]) == (7, reg)

    kernel = {m["name"]: m["digests"] for m in measurements(templates, "kernel-event")}
    assert set(kernel) == {"CMDLINE", "initrd"}
    assert len(kernel["initrd"]) == 1, "a digest that occurs twice is listed once"


def test_templates_without_log(keys):
    der, pem, _ = keys
    templates = maker.make_templates(evidence(der), None, pem)
    assert measurements(templates, "dce-events") == []
    assert measurements(templates, "kernel-event") == []
    assert len(measurements(templates, "pcr-digest")) == 1


def test_log_argument_replaces_the_collections(keys):
    der, pem, _ = keys
    other = [ev if ev[2] != b"CMDLINE" else (18, 0xD, b"CMDLINE") for ev in LAUNCH[:5]]
    templates = maker.make_templates(evidence(der, event_log(LAUNCH)), event_log(other), pem)
    kernel = {m["name"] for m in measurements(templates, "kernel-event")}
    assert kernel == {"CMDLINE"}


def test_rejects(keys):
    der, pem, _ = keys
    with pytest.raises(SystemExit, match="not a CMW collection of type"):
        maker.make_templates(evidence(der, collection_type="tag:example.com,2026:other"), None, pem)
    with pytest.raises(SystemExit, match="not a CBOR CMW collection"):
        maker.make_templates(b"\x5f", None, pem)
    with pytest.raises(SystemExit, match="selects 2 PCR banks"):
        maker.make_templates(evidence(der, quote_bytes=quote(banks=2)), None, pem)
    with pytest.raises(SystemExit, match="not a TPMS_ATTEST"):
        maker.make_templates(evidence(der, quote_bytes=b"\xff\x54"), None, pem)
    with pytest.raises(SystemExit, match="no EVTYPE_ARM_SEPARATOR"):
        maker.make_templates(evidence(der, event_log(LAUNCH, separator=False)), None, pem)
    with pytest.raises(SystemExit, match="without a measurement value"):
        maker.make_templates(evidence(der, token_bytes=token([{1: "BL2"}])), None, pem)
    with pytest.raises(SystemExit, match="not a COSE_Sign1"):
        maker.make_templates(evidence(der, token_bytes=rp._cbor([1, 2])), None, pem)


def test_main_writes_the_templates(keys, tmp_path, capsys):
    der, pem, _ = keys
    (tmp_path / "evidence.cbor").write_bytes(evidence(der))
    (tmp_path / "log.bin").write_bytes(event_log(LAUNCH))
    (tmp_path / "iak.pem").write_bytes(pem)
    out = tmp_path / "out"
    maker.main(["--iak", str(tmp_path / "iak.pem"), "--output-dir", str(out),
                str(tmp_path / "evidence.cbor"), str(tmp_path / "log.bin")])  # fmt: skip
    assert sorted(os.listdir(out)) == ["comid-rv.json", "comid-ta.json", "corim.json"]
    assert len(capsys.readouterr().out.splitlines()) == 3
    rv = json.loads((out / "comid-rv.json").read_text())
    assert any(m["key"]["value"] == "dce-events" for m in rv["triples"]["reference-values"][0]["measurements"])
