# SPDX-FileCopyrightText: 2026 3mdeb <contact@3mdeb.com>
#
# SPDX-License-Identifier: Apache-2.0

"""Tests of the relying party's EAR checks, on EARs signed here, and of its
evidence helpers, on a CMW collection and an Arm DRTM event log built here."""

import base64
import json
import os
import struct
import sys
import time

import pytest
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric import utils as ec_utils

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import veraison_rp as rp  # noqa: E402


def _b64url(data):
    return base64.urlsafe_b64encode(data).decode().rstrip("=")


@pytest.fixture(name="key")
def fixture_key():
    return ec.generate_private_key(ec.SECP256R1())


def _info(key):
    numbers = key.public_key().public_numbers()
    jwk = {
        "kty": "EC",
        "crv": "P-256",
        "x": _b64url(numbers.x.to_bytes(32, "big")),
        "y": _b64url(numbers.y.to_bytes(32, "big")),
    }
    return {
        "ear-verification-key": jwk,
        "media-types": ["application/example"],
        "service-state": "READY",
    }


def _sign(key, claims, alg="ES256"):
    header = _b64url(json.dumps({"alg": alg, "typ": "JWT"}).encode())
    payload = _b64url(json.dumps(claims).encode())
    der = key.sign(f"{header}.{payload}".encode(), ec.ECDSA(hashes.SHA256()))
    r, s = ec_utils.decode_dss_signature(der)
    return (
        f"{header}.{payload}.{_b64url(r.to_bytes(32, 'big') + s.to_bytes(32, 'big'))}"
    )


NONCE = bytes(range(64))


def _claims(**overrides):
    claims = {
        "eat_profile": "tag:github.com,2023:veraison/ear",
        "iat": int(time.time()),
        "eat_nonce": _b64url(NONCE),
        "submods": {
            "PLATFORM": {
                "ear.status": "contraindicated",
                "ear.trustworthiness-vector": {
                    "hardware": 2,
                    "instance-identity": 96,
                    "executables": 2,
                },
            },
            "LAUNCH": {
                "ear.status": "affirming",
                "ear.trustworthiness-vector": {
                    "instance-identity": 2,
                    "executables": 2,
                },
            },
        },
    }
    claims.update(overrides)
    return claims


def test_ear_verifies(key):
    claims = rp.ear_should_verify(_sign(key, _claims()), info=_info(key))
    rp.ear_nonce_should_be(claims, NONCE.hex())
    rp.ear_status_should_be(claims, "LAUNCH", "affirming")
    rp.trust_vector_should_include(claims, "PLATFORM", hardware=2, executables=2)
    assert "PLATFORM contraindicated" in rp.summarize_ear(claims)


def test_forged_ear_fails(key):
    forged = rp.tamper_ear(_sign(key, _claims()))
    with pytest.raises(AssertionError, match="does not verify"):
        rp.ear_should_verify(forged, info=_info(key))


def test_ear_of_another_key_fails(key):
    other = ec.generate_private_key(ec.SECP256R1())
    with pytest.raises(AssertionError, match="does not verify"):
        rp.ear_should_verify(_sign(other, _claims()), info=_info(key))


def test_old_ear_fails(key):
    with pytest.raises(AssertionError, match="not in the last"):
        rp.ear_should_verify(
            _sign(key, _claims(iat=int(time.time()) - 3600)), info=_info(key)
        )


def test_other_nonce_fails(key):
    claims = rp.ear_should_verify(_sign(key, _claims()), info=_info(key))
    with pytest.raises(AssertionError, match="session nonce"):
        rp.ear_nonce_should_be(claims, bytes(64).hex())


def test_trust_vector_mismatch_fails(key):
    claims = rp.ear_should_verify(_sign(key, _claims()), info=_info(key))
    with pytest.raises(AssertionError, match="instance-identity"):
        rp.trust_vector_should_include(claims, "PLATFORM", **{"instance-identity": 2})
    with pytest.raises(AssertionError, match="no submod"):
        rp.ear_status_should_be(claims, "OTHER", "affirming")


def test_failed_verification():
    rejected = {
        "submods": {
            "SCHEME": {
                "ear.status": "contraindicated",
                "ear.trustworthiness-vector": {
                    name: 99 for name in ("hardware", "executables", "configuration")
                },
            }
        }
    }
    rp.ear_should_report_failed_verification(rejected)
    with pytest.raises(AssertionError, match="was appraised"):
        rp.ear_should_report_failed_verification(_claims())


def test_tamper_token_flips_last_byte():
    assert rp.tamper_token("00ff") == "00fe"


def test_tier():
    assert [rp.tier(v) for v in (0, 2, 33, 99)] == [
        "none",
        "affirming",
        "warning",
        "contraindicated",
    ]


def test_evidence_bundle_encoding():
    bundle = rp.make_evidence_bundle({"a": ("t", "0102")}, "tag:example.com,2026:c")
    expected = (
        b"\xa2"  # a map of 2
        + b"\x68__cmwc_t"
        + b"\x76tag:example.com,2026:c"
        + b"\x61a"
        + b"\x82"
        + b"\x61t"
        + b"\x42\x01\x02"
    )
    assert bytes.fromhex(bundle) == expected


def _event(ev_type, digest, data):
    return (
        struct.pack("<III", 17, ev_type, 1)
        + struct.pack("<H", 0xC)
        + digest
        + struct.pack("<I", len(data))
        + data
    )


def _log():
    spec = (
        b"Spec ID Event03\0"
        + bytes(8)
        + struct.pack("<I", 1)
        + struct.pack("<HH", 0xC, 48)
        + b"\0"
    )
    header = (
        struct.pack("<II", 0, rp.EV_NO_ACTION)
        + bytes(20)
        + struct.pack("<I", len(spec))
        + spec
    )
    return (
        header
        + _event(0x9004, b"\x11" * 48, b"")  # DLME
        + _event(rp.EVTYPE_ARM_SEPARATOR, b"\x22" * 48, b"ARM_DRTM")
        + _event(0x6, b"\x33" * 48, b"CMDLINE")
        + _event(0x6, b"\x44" * 48, b"initrd")
    )


def test_change_event_digest():
    log = _log()
    changed = bytes.fromhex(rp.change_event_digest(log.hex(), "CMDLINE"))
    assert len(changed) == len(log)
    assert b"\x32" + b"\x33" * 47 in changed and b"\x33" * 48 not in changed
    assert b"\x44" * 48 in changed and b"\x11" * 48 in changed
    with pytest.raises(AssertionError, match="no kernel event"):
        rp.change_event_digest(log.hex(), "DLME")


def test_ear_verifies_with_the_published_key(key, monkeypatch):
    calls = []

    def fake_info(media_types=(), url=None, ca=None):
        calls.append((media_types, url, ca))
        return _info(key)

    monkeypatch.setattr(rp, "get_veraison_info", fake_info)
    rp.ear_should_verify(_sign(key, _claims()), url="https://verifier.example", ca="ca.pem")
    assert calls == [((), "https://verifier.example", "ca.pem")]
