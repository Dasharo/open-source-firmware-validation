#!/usr/bin/env python3

# SPDX-FileCopyrightText: 2026 3mdeb <contact@3mdeb.com>
#
# SPDX-License-Identifier: Apache-2.0

"""Stage UEFI capsules with fwupdtool and report how the firmware handled them.

Runs on the DUT, as root, under Linux.

  capsule-helper.py stage [--require-cod] [--fwupdtool-args=ARGS] CAPSULE...
      Snapshot the firmware's capsule result variables, then stage every
      CAPSULE with `fwupdtool install-blob`. The caller reboots afterwards.

  capsule-helper.py results
      After the reboot, print the capsule result records (Capsule####
      variables) that the firmware wrote since `stage`, followed by the ESRT.

Output lines meant for parsing start with an upper-case keyword:
  METHOD capsule-on-disk|fwupd-efi
  RESULT Capsule0003 capsule=<guid> status=<EFI status> time=<time> [image=<guid>]
  UX Capsule0000 capsule=<guid> status=<EFI status> time=<time>
  LAST Capsule0003
  PENDING <what>
  ESRT fw_class=<guid> fw_type=<n> fw_version=<n> last_attempt_version=<n> last_attempt_status=<n>

UX lines are the splash screen capsules fwupd sends along with every update.
Firmware may not support them, so they are kept apart from the RESULT lines.
PENDING lines show that the firmware did not take a staged capsule: the
Capsule-on-Disk request is still set in OsIndications, or a capsule file is
still on the ESP.
"""

import argparse
import glob
import hashlib
import json
import os
import shutil
import struct
import subprocess
import sys
import uuid

STATE_FILE = "/root/capsule_testing/capsule_vars_before.json"
EFIVARS = "/sys/firmware/efi/efivars"
ESRT = "/sys/firmware/efi/esrt/entries"

CAPSULE_REPORT_GUID = "39b68c46-f7fb-441b-b6ec-16b0f69821f3"
EFI_GLOBAL_GUID = "8be4df61-93ca-11d2-aa0d-00e098032b8c"
FMP_CAPSULE_GUID = uuid.UUID("6dcbd5ed-e82d-4c44-bda1-7194199ad92a")
# EFI_DISPLAY_CAPSULE_GUID (Windows UX capsule), used by fwupd for the splash
UX_CAPSULE_GUID = uuid.UUID("3b8c8162-188c-46a4-aec9-be43f1d65697")
OS_INDICATIONS_FILE_CAPSULE_DELIVERY = 0x4
# Mount points where the ESP usually is, for finding Capsule-on-Disk files
ESP_MOUNTS = ("/boot/efi", "/efi", "/boot")
ESRT_FW_TYPE_SYSTEM = "1"

EFI_ERROR_BIT = 1 << 63
# Same spelling as EDK2's %r, which the old CapsuleApp-based checks matched.
EFI_ERRORS = {
    1: "Load Error",
    2: "Invalid Parameter",
    3: "Unsupported",
    4: "Bad Buffer Size",
    5: "Buffer Too Small",
    6: "Not Ready",
    7: "Device Error",
    8: "Write Protected",
    9: "Out of Resources",
    10: "Volume Corrupt",
    11: "Volume Full",
    12: "No Media",
    13: "Media changed",
    14: "Not Found",
    15: "Access Denied",
    16: "No Response",
    17: "No mapping",
    18: "Time out",
    19: "Not started",
    20: "Already started",
    21: "Aborted",
    22: "ICMP Error",
    23: "TFTP Error",
    24: "Protocol Error",
    25: "Incompatible Version",
    26: "Security Violation",
    27: "CRC Error",
}


def fail(msg):
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(1)


def read_efivar(name, guid):
    """Return the variable's data (without the attributes), or None."""
    try:
        with open(f"{EFIVARS}/{name}-{guid}", "rb") as f:
            return f.read()[4:]
    except FileNotFoundError:
        return None


def capsule_result_vars():
    """Map Capsule#### names to their raw EFI_CAPSULE_RESULT_VARIABLE data."""
    pattern = f"{EFIVARS}/Capsule[0-9A-F][0-9A-F][0-9A-F][0-9A-F]-{CAPSULE_REPORT_GUID}"
    result = {}
    for path in glob.glob(pattern):
        name = os.path.basename(path).split("-", 1)[0]
        with open(path, "rb") as f:
            result[name] = f.read()[4:]
    return result


def esrt_entries():
    entries = []
    for entry in sorted(glob.glob(f"{ESRT}/entry*")):
        fields = {}
        for key in (
            "fw_class",
            "fw_type",
            "fw_version",
            "last_attempt_version",
            "last_attempt_status",
        ):
            with open(f"{entry}/{key}") as f:
                fields[key] = f.read().strip().lower()
        entries.append(fields)
    return entries


def capsule_fw_class(path):
    """ESRT fw_class of the device the capsule updates.

    The UEFI spec ties capsules to ESRT entries in two ways. An FMP capsule
    has the FMP capsule GUID in its header, and fw_class is the
    UpdateImageTypeId of its payload. Any other capsule is addressed by its
    header GUID, which is then the fw_class itself.
    """
    with open(path, "rb") as f:
        data = f.read()
    capsule_guid = uuid.UUID(bytes_le=data[0:16])
    if capsule_guid != FMP_CAPSULE_GUID:
        return str(capsule_guid)
    # EFI_CAPSULE_HEADER.HeaderSize, then EFI_FIRMWARE_MANAGEMENT_CAPSULE_HEADER:
    # UINT32 Version, UINT16 EmbeddedDriverCount, UINT16 PayloadItemCount,
    # UINT64 ItemOffsetList[] (drivers first, then payloads).
    fmp = struct.unpack_from("<I", data, 16)[0]
    _, drivers, payloads = struct.unpack_from("<IHH", data, fmp)
    if payloads < 1:
        fail(f"{path}: FMP capsule has no payload")
    offset = struct.unpack_from("<Q", data, fmp + 8 + 8 * drivers)[0]
    # EFI_FIRMWARE_MANAGEMENT_CAPSULE_IMAGE_HEADER: UINT32 Version, then the GUID.
    image = fmp + offset + 4
    return str(uuid.UUID(bytes_le=data[image : image + 16]))


def target_guid(path, entries):
    """ESRT GUID of the device to stage the capsule on.

    A capsule built with a wrong image GUID matches no ESRT entry. It is still
    staged on the system firmware device, so the firmware gets to reject it.
    """
    image = capsule_fw_class(path)
    if any(e["fw_class"] == image for e in entries):
        return image
    system = [e for e in entries if e["fw_type"] == ESRT_FW_TYPE_SYSTEM]
    if not system:
        fail("no system firmware entry in the ESRT")
    print(
        f"{path}: image GUID {image} is not in the ESRT, "
        f"staging it on the system firmware ({system[0]['fw_class']})"
    )
    return system[0]["fw_class"]


def find_fwupdtool():
    candidates = [
        shutil.which("fwupdtool"),
        "/usr/libexec/fwupd/fwupdtool",
        "/usr/lib/fwupd/fwupdtool",
    ]
    for candidate in candidates:
        if candidate and os.access(candidate, os.X_OK):
            return candidate
    fail("fwupdtool not found, install fwupd")


def fwupd_device_id(fwupdtool, guid):
    out = subprocess.run(
        [fwupdtool, "get-devices", "--json"],
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
    )
    try:
        devices = json.loads(out.stdout)["Devices"]
    except (ValueError, KeyError):
        fail(f"cannot parse `fwupdtool get-devices --json`:\n{out.stdout}{out.stderr}")
    for device in devices:
        if guid in (g.lower() for g in device.get("Guid", [])):
            return device["DeviceId"]
    known = ", ".join(f"{d.get('Name')} {d.get('Guid')}" for d in devices)
    fail(f"fwupd has no device with GUID {guid}. Devices: {known}")


def read_u64_efivar(name):
    data = read_efivar(name, EFI_GLOBAL_GUID)
    return struct.unpack("<Q", data[:8])[0] if data and len(data) >= 8 else 0


def os_indications():
    return read_u64_efivar("OsIndications")


def os_indications_supported():
    return read_u64_efivar("OsIndicationsSupported")


def stage(args):
    for capsule in args.capsules:
        if not os.path.isfile(capsule):
            fail(f"{capsule} does not exist")
    if args.require_cod and not (
        os_indications_supported() & OS_INDICATIONS_FILE_CAPSULE_DELIVERY
    ):
        fail(
            "Capsule-on-Disk is required, but the firmware does not advertise it "
            "in OsIndicationsSupported."
        )
    fwupdtool = find_fwupdtool()
    entries = esrt_entries()
    if not entries:
        fail("the firmware publishes no ESRT entries")

    os.makedirs(os.path.dirname(STATE_FILE), exist_ok=True)
    snapshot = {
        name: hashlib.sha256(data).hexdigest()
        for name, data in capsule_result_vars().items()
    }
    with open(STATE_FILE, "w") as f:
        json.dump(snapshot, f)

    # fwupdtool and the daemon must not stage updates at the same time.
    subprocess.run(["systemctl", "stop", "fwupd.service"], check=False)

    for capsule in args.capsules:
        device = fwupd_device_id(fwupdtool, target_guid(capsule, entries))
        cmd = [fwupdtool, "install-blob", capsule, device, *args.fwupdtool_args.split()]
        print("+ " + " ".join(cmd), flush=True)
        rc = subprocess.run(cmd, stdin=subprocess.DEVNULL).returncode
        if rc != 0:
            fail(f"fwupdtool install-blob returned {rc} for {capsule}")

    cod = bool(os_indications() & OS_INDICATIONS_FILE_CAPSULE_DELIVERY)
    print("METHOD", "capsule-on-disk" if cod else "fwupd-efi")
    if args.require_cod and not cod:
        fail(
            "Capsule-on-Disk is required and the firmware supports it, but fwupd "
            "staged the update differently. Check that DisableCapsuleUpdateOnDisk "
            "is not set in fwupd.conf."
        )


def pending_capsule_files():
    """Capsule-on-Disk files the firmware has not processed (and removed) yet."""
    files = []
    for mount in ESP_MOUNTS:
        files += glob.glob(f"{mount}/[Ee][Ff][Ii]/[Uu]pdate[Cc]apsule/*")
    return sorted(set(files))


def status_name(status):
    if status == 0:
        return "Success"
    if status & EFI_ERROR_BIT:
        code = status & ~EFI_ERROR_BIT
        return EFI_ERRORS.get(code, f"Error 0x{code:x}")
    return f"Warning 0x{status:x}"


def describe_result(name, data):
    # EFI_CAPSULE_RESULT_VARIABLE_HEADER: UINT32 VariableTotalSize,
    # UINT32 Reserved, EFI_GUID CapsuleGuid, EFI_TIME CapsuleProcessed,
    # EFI_STATUS CapsuleStatus.
    capsule = uuid.UUID(bytes_le=data[8:24])
    year, month, day, hour, minute, second = struct.unpack_from("<HBBBBB", data, 24)
    status = struct.unpack_from("<Q", data, 40)[0]
    kind = "UX" if capsule == UX_CAPSULE_GUID else "RESULT"
    line = (
        f"{kind} {name} capsule={capsule} status={status_name(status)} "
        f"time={year:04}-{month:02}-{day:02}T{hour:02}:{minute:02}:{second:02}"
    )
    # EFI_CAPSULE_RESULT_VARIABLE_FMP: UINT16 Version, UINT8 PayloadIndex,
    # UINT8 UpdateImageIndex, EFI_GUID UpdateImageTypeId, ...
    if capsule == FMP_CAPSULE_GUID and len(data) >= 68:
        line += f" image={uuid.UUID(bytes_le=data[52:68])}"
    return line


def record_index(name):
    return int(name[len("Capsule") :], 16)


def capsule_last():
    """Name of the last result record the firmware wrote, e.g. Capsule0003."""
    data = read_efivar("CapsuleLast", CAPSULE_REPORT_GUID)
    return data.decode("utf-16-le").rstrip("\0") if data else None


def results(_args):
    try:
        with open(STATE_FILE) as f:
            before = json.load(f)
    except FileNotFoundError:
        fail(f"{STATE_FILE} is missing, run `stage` first")

    records = capsule_result_vars()
    changed = {
        name
        for name, data in records.items()
        if before.get(name) != hashlib.sha256(data).hexdigest()
    }
    # The firmware writes one boot's records in sequence and ends at
    # CapsuleLast. A record can be byte-identical to an older one (e.g. when
    # the firmware does not fill in the time), so take the whole range from
    # the first changed record up to CapsuleLast, not only changed records.
    report = set(changed)
    last = capsule_last()
    if changed and last in records:
        first, end = min(map(record_index, changed)), record_index(last)
        if first <= end:
            report |= {n for n in records if first <= record_index(n) <= end}

    for name in sorted(report):
        print(describe_result(name, records[name]))
    print(f"LAST {last}")
    if os_indications() & OS_INDICATIONS_FILE_CAPSULE_DELIVERY:
        print("PENDING OsIndications still requests Capsule-on-Disk")
    for path in pending_capsule_files():
        print(f"PENDING {path}")
    for e in esrt_entries():
        print("ESRT " + " ".join(f"{k}={v}" for k, v in e.items()))


def main():
    if os.geteuid() != 0:
        fail("must run as root")
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)

    p_stage = sub.add_parser("stage", help="stage capsules with fwupdtool")
    p_stage.add_argument("capsules", nargs="+", metavar="CAPSULE")
    p_stage.add_argument(
        "--require-cod",
        action="store_true",
        help="fail unless fwupd used Capsule-on-Disk",
    )
    p_stage.add_argument(
        "--fwupdtool-args",
        default="--force --no-reboot-check",
        help="extra arguments for `fwupdtool install-blob`, pass as --fwupdtool-args=...",
    )
    p_stage.set_defaults(func=stage)

    p_results = sub.add_parser("results", help="report capsule results after reboot")
    p_results.set_defaults(func=results)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
