# OSFV validation report

Date: 2026-12-26

Scope: `Dasharo/open-source-firmware-validation`

## Executive summary

Two findings were reproduced safely in a local environment. Neither test used
real credentials, a real CouchDB instance, an RTE, firmware hardware, or a
project runner.

| ID | Finding | Severity | Status |
| --- | --- | --- | --- |
| OSFV-01 | Unescaped values reach `eval` in `scripts/lib/robot.sh` | High, subject to input control | Public issue [#1288](https://github.com/Dasharo/open-source-firmware-validation/issues/1288) |
| OSFV-02 | CouchDB Basic Auth is sent over HTTP in `scripts/synchronize-db.py` | High if the server is remote | Not yet reported |

## OSFV-01: command injection through `eval`

Location: `scripts/lib/robot.sh`, command construction and `eval` execution.

The runner concatenates values such as `RTE_IP`, `FW_FILE`, `DEVICE_IP`,
`CAPSULE_FW_FILE`, `DIR_PREFIX`, and Robot arguments into a command string and
executes it with `eval`.

### Validation

The following harmless local input was used:

```bash
RTE_IP="127.0.0.1; touch /tmp/osfv-eval-poc-marker #"
```

The same command-construction pattern created `/tmp/osfv-eval-poc-marker`.
No Robot test, device, credential, or network service was accessed.

### Impact

If an attacker can influence one of the interpolated values, the OSFV host can
execute arbitrary shell commands.

### Recommended fix

Remove `eval` and build the command as a Bash array:

```bash
command=(robot -L TRACE -l "$log" ...)
"${command[@]}"
```

Add a regression test proving that shell metacharacters remain data.

## OSFV-02: Basic Auth over plaintext HTTP

Location: `scripts/synchronize-db.py`.

The script constructs the CouchDB URL with `http://` and sends credentials with
HTTP Basic Auth:

```python
couchdb_url = f"http://{args.server}/test_cases"
auth = HTTPBasicAuth(args.user, args.password)
```

### Validation

A local HTTP server received the request:

```text
Authorization: Basic ZGVtby11c2VyOmRlbW8tc2VjcmV0
decoded: demo-user:demo-secret
```

The request path was:

```text
/test_cases/_all_docs?include_docs=true
```

The test used dummy credentials and a local server only.

### Impact

On a remote or shared network, an observer can recover `DB_USER` and
`DB_PASSWORD`. The same credentials are used by the script to read and modify
test-case documents, so compromise can affect the central test database.

### Recommended fix

Require HTTPS, verify the server certificate, and reject plaintext HTTP. Avoid
passing passwords on the command line because they can appear in shell history
and process listings.

### Severity caveat

The final severity depends on deployment. If CouchDB is guaranteed to run on
localhost or inside an authenticated tunnel, the network exposure is lower.

## Validation limitations

- No production CouchDB was contacted.
- No real credentials were used.
- No self-hosted runner or internal network was accessed.
- Hardware-specific firmware behavior was not tested.

