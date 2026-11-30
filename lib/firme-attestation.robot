*** Comments ***
# SPDX-FileCopyrightText: 2026 3mdeb <contact@3mdeb.com>
#
# SPDX-License-Identifier: Apache-2.0
#
# Keywords of the FIRME attestation tests, firme-attestation/README.md: the
# DUT's attestation token through configfs-tsm (Documentation/ABI/testing/
# configfs-tsm-report in Linux), its Arm DRTM event log, and their appraisal by
# a Veraison verifier, with lib/veraison_rp.py as the relying party. Nothing
# here knows the token format: the platform config sets the media types, the
# collection layout, the submods of the attestation result and the command that
# provisions reference values.


*** Settings ***
Library     Collections
Library     OperatingSystem
Library     Process
Library     veraison_rp.py
Resource    terminal.robot


*** Keywords ***
FIRME Attestation Suite Setup
    [Documentation]    Prepares the suite, skips unless the platform config
    ...    sets \${FIRME_ATTESTATION_SUPPORT}, logs in with the keyword
    ...    \${FIRME_ATTESTATION_LOGIN}, and skips when the OS has no
    ...    configfs-tsm report provider, or another one than
    ...    \${TSM_REPORT_PROVIDER}. Checks that the verifier takes the
    ...    evidence, reads the event log into \${FIRME_ATTESTATION_LOG}, and
    ...    provisions the references.
    Prepare Test Suite
    Skip If    not ${FIRME_ATTESTATION_SUPPORT}    FIRME attestation tests not supported
    Run Keyword    ${FIRME_ATTESTATION_LOGIN}
    ${provider}=    Open TSM Report
    Remove TSM Report
    Skip If    $provider == 'none'    No configfs-tsm report provider
    Skip If    $TSM_REPORT_PROVIDER and $provider != $TSM_REPORT_PROVIDER
    ...    configfs-tsm report provider ${provider}, expected ${TSM_REPORT_PROVIDER}
    VAR    @{types}=    ${FIRME_ATTESTATION_TOKEN_TYPE}
    IF    $FIRME_ATTESTATION_EVENT_LOG_PATH
        Append To List    ${types}    application/cmw+cbor; cmwc_t="${FIRME_ATTESTATION_COLLECTION_TYPE}"
    END
    ${info}=    Get Veraison Info    ${types}
    Log    Veraison ${info}[version], ${info}[service-state]
    VAR    ${log}=    ${EMPTY}
    IF    $FIRME_ATTESTATION_EVENT_LOG_PATH
        ${log}=    Execute Command In Terminal    xxd -p '${FIRME_ATTESTATION_EVENT_LOG_PATH}'    timeout=120s
    END
    VAR    ${FIRME_ATTESTATION_LOG}=    ${log}    scope=SUITE
    Provision FIRME Attestation References

FIRME Attestation Suite Teardown
    [Documentation]    Logs out with the keyword \${FIRME_ATTESTATION_LOGOUT}.
    Run Keyword    ${FIRME_ATTESTATION_LOGOUT}

FIRME Attestation Default Login
    [Documentation]    Powers the DUT on and logs in to Linux, for a platform
    ...    config that sets no \${FIRME_ATTESTATION_LOGIN}.
    Power On
    Login To Linux

Provision FIRME Attestation References
    [Documentation]    Provisions the trust anchor and the reference values
    ...    with \${FIRME_ATTESTATION_PROVISION}, a command that takes a token
    ...    file and, when the platform has an event log, the log file of the
    ...    same boot. They are \${FIRME_ATTESTATION_REFERENCE_TOKEN} and
    ...    \${FIRME_ATTESTATION_REFERENCE_LOG}, or else the first token and
    ...    the log of this boot (trust on first use, with a warning). Keeps
    ...    the files in \${FIRME_ATTESTATION_REFERENCES}.
    Skip If    not $FIRME_ATTESTATION_PROVISION    No FIRME_ATTESTATION_PROVISION command
    VAR    ${token_file}=    ${FIRME_ATTESTATION_REFERENCE_TOKEN}
    VAR    ${event_log_file}=    ${FIRME_ATTESTATION_REFERENCE_LOG}
    IF    not $token_file
        Log    No FIRME_ATTESTATION_REFERENCE_TOKEN: the references come from this boot (trust on first use)
        ...    level=WARN
        ${session}    ${nonce}=    New Veraison Session
        Delete Veraison Session    ${session}
        ${token}=    Get TSM Report For Nonce    ${nonce}
        ${token_file}=    Write Hex To File    ${token}    ${FIRME_ATTESTATION_WORK_DIR}/reference-token.bin
        IF    $FIRME_ATTESTATION_LOG
            ${event_log_file}=    Write Hex To File    ${FIRME_ATTESTATION_LOG}
            ...    ${FIRME_ATTESTATION_WORK_DIR}/reference-event-log.bin
        END
    END
    VAR    @{FIRME_ATTESTATION_REFERENCES}=    ${token_file}    ${event_log_file}    scope=SUITE
    Run FIRME Attestation Provisioning    ${token_file}    ${event_log_file}

Run FIRME Attestation Provisioning
    [Documentation]    Runs \${FIRME_ATTESTATION_PROVISION} on \${token_file}
    ...    and, when set, \${event_log_file}, and fails unless it succeeds.
    [Arguments]    ${token_file}    ${event_log_file}=${EMPTY}
    @{command}=    Split Command Line    ${FIRME_ATTESTATION_PROVISION}
    IF    $event_log_file
        ${result}=    Run Process    @{command}    ${token_file}    ${event_log_file}    stderr=STDOUT
    ELSE
        ${result}=    Run Process    @{command}    ${token_file}    stderr=STDOUT
    END
    Log    ${result.stdout}
    Should Be Equal As Integers    ${result.rc}    0    Provisioning failed: ${result.stdout}

Open TSM Report
    [Documentation]    Creates the configfs-tsm report \${TSM_REPORT_DIR},
    ...    loading \${TSM_REPORT_MODULE} first when it is set, and returns its
    ...    provider, or "none" when the OS has none.
    VAR    ${load}=    ${EMPTY}
    IF    $TSM_REPORT_MODULE
        VAR    ${load}=    modprobe -q '${TSM_REPORT_MODULE}' 2>/dev/null;
    END
    VAR    ${open_report}=
    ...    ${load}
    ...    mountpoint -q /sys/kernel/config
    ...    || mount -t configfs configfs /sys/kernel/config 2>/dev/null;
    ...    mkdir -p '${TSM_REPORT_DIR}' 2>/dev/null
    ...    && cat '${TSM_REPORT_DIR}/provider' 2>/dev/null || echo none
    ...    separator=${SPACE}
    ${provider}=    Execute Command In Terminal    ${open_report}
    RETURN    ${provider.strip()}

Remove TSM Report
    [Documentation]    Removes \${TSM_REPORT_DIR} and the files the token
    ...    request left in /tmp.
    VAR    ${remove_report}=
    ...    rm -f /tmp/osfv-tsm-inblob /tmp/osfv-tsm-outblob /tmp/osfv-tsm-error;
    ...    if [ -d '${TSM_REPORT_DIR}' ]; then rmdir '${TSM_REPORT_DIR}'; fi
    ...    separator=${SPACE}
    Execute Command In Terminal    ${remove_report}

Get TSM Report For Nonce
    [Documentation]    Writes \${nonce}, hex, to the report's inblob, reads
    ...    the outblob and returns it as an xxd -p dump. Fails when the
    ...    provider issues nothing.
    [Arguments]    ${nonce}
    Open TSM Report
    TRY
        VAR    ${request}=
        ...    echo '${nonce}' | xxd -r -p > /tmp/osfv-tsm-inblob
        ...    && cp /tmp/osfv-tsm-inblob '${TSM_REPORT_DIR}/inblob'
        ...    && if cat '${TSM_REPORT_DIR}/outblob' > /tmp/osfv-tsm-outblob 2> /tmp/osfv-tsm-error;
        ...    then echo "size $(wc -c < /tmp/osfv-tsm-outblob)";
        ...    else echo "error $(cat /tmp/osfv-tsm-error)"; fi
        ...    separator=${SPACE}
        ${out}=    Execute Command In Terminal    ${request}    timeout=60s
        Should Match Regexp    ${out}    (?m)^size [1-9][0-9]*$    The provider issued no report: ${out}
        ${report}=    Execute Command In Terminal    xxd -p /tmp/osfv-tsm-outblob    timeout=120s
    FINALLY
        Remove TSM Report
    END
    RETURN    ${report}

Appraise FIRME Evidence
    [Documentation]    Submits the token, with \${log} as one CMW collection
    ...    when it is set, to \${session}, checks the EAR's signature and
    ...    returns its claims.
    [Arguments]    ${session}    ${token}    ${log}=${EMPTY}
    IF    $log
        VAR    &{items}=    &{EMPTY}
        Set To Dictionary    ${items}    ${FIRME_ATTESTATION_TOKEN_LABEL}
        ...    ${{ ($FIRME_ATTESTATION_TOKEN_TYPE, $token) }}
        Set To Dictionary    ${items}    ${FIRME_ATTESTATION_EVENT_LOG_LABEL}
        ...    ${{ ($FIRME_ATTESTATION_EVENT_LOG_TYPE, $log) }}
        ${ear}=    Submit Evidence Bundle To Veraison    ${session}    ${items}
        ...    ${FIRME_ATTESTATION_COLLECTION_TYPE}
    ELSE
        ${ear}=    Submit Evidence To Veraison    ${session}    ${token}    ${FIRME_ATTESTATION_TOKEN_TYPE}
    END
    ${claims}=    Ear Should Verify    ${ear}
    ${summary}=    Summarize Ear    ${claims}
    Log    ${summary}
    RETURN    ${claims}

Attest Fresh FIRME Evidence
    [Documentation]    Opens a session, has the DUT answer its nonce, and
    ...    submits the token with the boot's event log, when the platform has
    ...    one. Returns the claims of the EAR and the nonce.
    ${session}    ${nonce}=    New Veraison Session
    ${token}=    Get TSM Report For Nonce    ${nonce}
    ${claims}=    Appraise FIRME Evidence    ${session}    ${token}    ${FIRME_ATTESTATION_LOG}
    RETURN    ${claims}    ${nonce}
