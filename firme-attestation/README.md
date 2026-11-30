<!--
SPDX-FileCopyrightText: 2026 3mdeb <contact@3mdeb.com>

SPDX-License-Identifier: Apache-2.0
-->

# FIRME attestation tests

Remote attestation of a DUT whose firmware serves the FIRME attestation service
([Arm DEN0149]) to Linux through [configfs-tsm], in the background-check model of
the IETF RATS architecture ([RFC 9334]):

- the DUT is the attester: it answers a nonce with an attestation token through
  a configfs-tsm report, and its Arm DRTM event log, when it has one, records
  the launch the token measures;
- a [Veraison] deployment is the verifier: its challenge-response API picks the
  nonce and appraises the evidence with an attestation scheme for the token;
- the runner is the relying party: `lib/veraison_rp.py` checks the signature,
  the nonce and the claims of the attestation result, an [EAR].

The tests know no token format. The platform config sets the media types, the
submods of the result and the command that provisions the reference values, so
the same tests run with any scheme that meets the contract below, on hardware
or on the Arm RD-V3 FVP.

## The verifier's contract

The scheme of the Veraison deployment:

- takes the token alone as `FIRME_ATTESTATION_TOKEN_TYPE`, and, for a platform
  with an event log, a CBOR CMW collection ([draft-ietf-rats-msg-wrap]) of type
  `FIRME_ATTESTATION_COLLECTION_TYPE`, as
  `application/cmw+cbor; cmwc_t="<collection type>"`, with the token under
  `FIRME_ATTESTATION_TOKEN_LABEL` and the log under
  `FIRME_ATTESTATION_EVENT_LOG_LABEL`, each a record `[media type, bytes]`;
- rejects a token whose signature, chain or nonce does not verify (Veraison
  then sets every claim to 99);
- appraises the platform in `FIRME_ATTESTATION_PLATFORM_SUBMOD`: hardware 2
  once the token verified, instance-identity 2 only for a secured or
  non-platform-RoT debug lifecycle ([RFC 9783], section 4.3.1), configuration
  and executables 2 when they match the reference values;
- appraises the DRTM launch in `FIRME_ATTESTATION_LAUNCH_SUBMOD`:
  instance-identity 2 once the launch evidence is bound to the platform token;
  executables 2 when the launch measurements match the reference values, 96
  when the event log does not replay to them; configuration 2 when every
  kernel event of the log with reference values matches one, 96 when one does
  not, and no claim without a log.

`FIRME_ATTESTATION_PROVISION` is a command that takes a token file and, for a
platform with an event log, the log file of the same boot, and replaces the
verifier's trust anchor and reference values with those the files give.

### Provisioning

`lib/veraison_provision.py` is such a command for any scheme whose reference
values can be made into CoRIM templates, the JSON Veraison's `cocli` takes. The
scheme brings a CoRIM maker, a command run as
`MAKER --output-dir DIR TOKEN [LOG]` that writes `comid-*.json` and
`corim.json` to DIR; the script runs it, clears the verifier's stores when
given a command for it, builds `DIR/corim.cbor` with `cocli` and submits it to
the provisioning API under the profile of `corim.json`:

```bash
FIRME_ATTESTATION_PROVISION="lib/veraison_provision.py \
    --maker '/path/to/make-corim' \
    --cocli-image veraison/builder \
    --clear-stores '/path/to/services/deployments/docker/veraison clear-stores'"
```

The suite appends the token file and the log file. `cocli` runs from PATH, or
with `--cocli-image` in a container of that image with DIR mounted at its own
path. `--templates DIR` provisions templates made beforehand, and
`--corim FILE --profile PROFILE` a CoRIM built beforehand. The provisioning
API, its Keycloak and their CA are `VERAISON_PROVISIONING_URL`
(`https://localhost:9443`), `VERAISON_KEYCLOAK_URL` (`https://localhost:11111`)
and `VERAISON_CA`; the Keycloak client and user are those of Veraison's Docker
deployment unless `VERAISON_CLIENT_ID`, `VERAISON_CLIENT_SECRET`,
`VERAISON_PROVISIONER` and `VERAISON_PROVISIONER_PASSWORD` set others.

`lib/firme_rdv3_corim.py` is the CoRIM maker of the `firme-rdv3` scheme, for
the Arm RD-V3 FVP. Its evidence is a CMW collection of the platform token, a
TPM quote of the DRTM PCRs and its attestation key, and it makes the trust
anchors from the platform's initial attestation key, which the token does not
carry, and the attestation key, and the reference values from the token, the
quote and the event log:

```bash
FIRME_ATTESTATION_PROVISION="lib/veraison_provision.py \
    --maker 'lib/firme_rdv3_corim.py --iak /path/to/iak.pem' \
    --cocli-image veraison/builder \
    --clear-stores 'scripts/veraison.sh clear-stores'"
```

## Platform config

| Variable                            | Meaning                                                                    | Default                              |
| ----------------------------------- | -------------------------------------------------------------------------- | ------------------------------------ |
| `FIRME_ATTESTATION_SUPPORT`         | the platform runs the tests                                                | `${FALSE}`                           |
| `FIRME_ATTESTATION_LOGIN`           | the keyword that boots the DUT and logs in to Linux                        | `FIRME Attestation Default Login`    |
| `FIRME_ATTESTATION_LOGOUT`          | the keyword the suite teardown runs                                        | `Log Out And Close Connection`       |
| `TSM_REPORT_DIR`                    | the configfs-tsm report the tests create                                   | `/sys/kernel/config/tsm/report/osfv` |
| `TSM_REPORT_PROVIDER`               | the provider the report has to have; empty: any                            | empty                                |
| `TSM_REPORT_MODULE`                 | a module to load before creating the report                                | empty                                |
| `FIRME_ATTESTATION_TOKEN_TYPE`      | the evidence media type of the token alone                                 | empty                                |
| `FIRME_ATTESTATION_EVENT_LOG_PATH`  | the Arm DRTM event log in the DUT's OS; empty: no log                      | empty                                |
| `FIRME_ATTESTATION_EVENT_LOG_TYPE`  | the media type of the log's record in the collection                       | empty                                |
| `FIRME_ATTESTATION_COLLECTION_TYPE` | the CMW collection type of token and log                                   | empty                                |
| `FIRME_ATTESTATION_TOKEN_LABEL`, `FIRME_ATTESTATION_EVENT_LOG_LABEL` | the collection's labels of the two records | `token`, `event-log`               |
| `FIRME_ATTESTATION_PLATFORM_SUBMOD`, `FIRME_ATTESTATION_LAUNCH_SUBMOD` | the EAR submods of the platform and the launch |                               |
| `FIRME_ATTESTATION_PROVISION`       | the provisioning command                                                   | empty: the suite skips               |
| `FIRME_ATTESTATION_REFERENCE_TOKEN`, `FIRME_ATTESTATION_REFERENCE_LOG` | the files the references come from; empty: this boot's, trust on first use | empty |
| `FIRME_ATTESTATION_WORK_DIR`        | where the runner keeps the reference files                                 | `${TEMPDIR}/osfv-firme-attestation`  |
| `FIRME_ATTESTATION_REPLAY_EVENT`    | the kernel event FAT002.001 changes                                        | `initrd`                             |
| `FIRME_ATTESTATION_CONFIG_EVENT`    | the kernel event FAT002.002 changes in the references                      | `CMDLINE`                            |

The verifier is `VERAISON_URL` (default `https://localhost:8443`) with
`VERAISON_CA`, the CA of its TLS certificates, both from the environment.

## Verifier deployment

`scripts/veraison.sh` deploys Veraison's Docker deployment at a pinned
revision, with the scheme of the platform built in, on the host that runs the
tests (its certificates name only `localhost`):

```bash
scripts/veraison.sh deploy -s <name>=<scheme directory>
eval "$(scripts/veraison.sh env)"
scripts/veraison.sh check '<FIRME_ATTESTATION_TOKEN_TYPE>'
```

When the build cannot reach Canonical's archive, set `VERAISON_UBUNTU_MIRROR`
to another `http://` Ubuntu mirror, such as
`http://mirrors.edge.kernel.org/ubuntu`, for `deploy`.

`check` passes once the verifier is ready and takes the media type, a
challenge-response session opens and Keycloak grants the provisioning token.

## Tests

| ID         | Stimulus                                                    | Pass                                                                     |
| ---------- | ----------------------------------------------------------- | ------------------------------------------------------------------------ |
| FAT001.001 | a token for the verifier's nonce, with the log              | the EAR verifies and answers the nonce; launch affirming; platform hardware, configuration and executables 2 |
| FAT001.002 | the same                                                    | platform instance-identity 2                                             |
| FAT001.003 | a token for another session's nonce                         | every claim 99                                                           |
| FAT001.004 | a token with a bit of its last byte flipped                 | every claim 99                                                           |
| FAT001.005 | the EAR with every submod set to affirming                  | the relying party's signature check fails                                |
| FAT001.006 | the token without the log                                   | launch affirming, configuration 0                                        |
| FAT002.001 | the log with the replay event's digests changed             | launch contraindicated, executables 96                                   |
| FAT002.002 | references from a log with the config event's digests changed | launch contraindicated, configuration 96                               |

## Example usage

```bash
VERAISON_CA=/path/to/rootCA.crt CONFIG=<platform> RTE_IP=<rte> SNIPEIT_NO=1 \
    scripts/run.sh firme-attestation
```

[arm den0149]: https://developer.arm.com/documentation/den0149/latest
[configfs-tsm]: https://www.kernel.org/doc/Documentation/ABI/testing/configfs-tsm-report
[draft-ietf-rats-msg-wrap]: https://datatracker.ietf.org/doc/draft-ietf-rats-msg-wrap/
[ear]: https://datatracker.ietf.org/doc/draft-ietf-rats-ear/
[rfc 9334]: https://www.rfc-editor.org/rfc/rfc9334
[rfc 9783]: https://www.rfc-editor.org/rfc/rfc9783
[veraison]: https://github.com/veraison/services
