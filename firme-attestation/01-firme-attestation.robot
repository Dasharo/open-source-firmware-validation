*** Settings ***
Library             OperatingSystem
Library             TelnetLibrary    timeout=20 seconds    connection_timeout=120 seconds
Library             SSHLibrary    timeout=90 seconds
Resource            ../variables.robot
Resource            ../keywords.robot
Resource            ../keys.robot
Resource            ../lib/firme-attestation.robot

Suite Setup         FIRME Attestation Suite Setup
Suite Teardown      FIRME Attestation Suite Teardown
# FAT -- FIRME ATtestation
#
# Remote attestation of a DUT whose firmware serves the FIRME attestation
# service (Arm DEN0149) to Linux through configfs-tsm, appraised by a Veraison
# verifier whose scheme follows the contract of README.md. The FAT002 checks
# need the Arm DRTM event log of the launch.


*** Test Cases ***
FAT001.001 Fresh evidence is appraised against the reference values
    [Documentation]    The verifier picks a 64-byte nonce, the DUT answers it
    ...    with a token, and the token, with the event log when the platform
    ...    has one, goes to the verifier. The EAR's signature verifies with
    ...    the key the verifier publishes and its eat_nonce is the nonce. The
    ...    launch submod is affirming, with executables 2, and configuration
    ...    2 with an event log; the platform submod has genuine hardware and
    ...    approved configuration and executables.
    ${claims}    ${nonce}=    Attest Fresh FIRME Evidence
    Ear Nonce Should Be    ${claims}    ${nonce}
    Ear Status Should Be    ${claims}    ${FIRME_ATTESTATION_LAUNCH_SUBMOD}    affirming
    Trust Vector Should Include    ${claims}    ${FIRME_ATTESTATION_LAUNCH_SUBMOD}
    ...    instance-identity=2    executables=2
    IF    $FIRME_ATTESTATION_LOG
        Trust Vector Should Include    ${claims}    ${FIRME_ATTESTATION_LAUNCH_SUBMOD}    configuration=2
    END
    Trust Vector Should Include    ${claims}    ${FIRME_ATTESTATION_PLATFORM_SUBMOD}
    ...    hardware=2    configuration=2    executables=2

FAT001.002 The platform root of trust is not in a debug lifecycle
    [Documentation]    The platform submod's instance identity is
    ...    trustworthy (2), which needs the platform root of trust's security
    ...    lifecycle to be secured or non-platform-RoT debug (RFC 9783,
    ...    section 4.3.1). A recoverable platform RoT debug lifecycle makes it
    ...    untrustworthy (96).
    ${claims}    ${nonce}=    Attest Fresh FIRME Evidence
    Trust Vector Should Include    ${claims}    ${FIRME_ATTESTATION_PLATFORM_SUBMOD}    instance-identity=2

FAT001.003 A token for another session's nonce is rejected
    [Documentation]    The DUT answers the nonce of one session, and the
    ...    token goes to a second session with its own nonce. The verifier
    ...    rejects it as stale: every claim is 99, crypto validation failed.
    ${first}    ${first_nonce}=    New Veraison Session
    ${token}=    Get TSM Report For Nonce    ${first_nonce}
    Delete Veraison Session    ${first}
    ${second}    ${second_nonce}=    New Veraison Session
    ${claims}=    Appraise FIRME Evidence    ${second}    ${token}
    Ear Should Report Failed Verification    ${claims}

FAT001.004 A tampered token is rejected
    [Documentation]    One bit of a fresh token's last byte, inside a
    ...    signature, is flipped. The verifier rejects it: every claim is 99,
    ...    crypto validation failed.
    ${session}    ${nonce}=    New Veraison Session
    ${token}=    Get TSM Report For Nonce    ${nonce}
    ${tampered}=    Tamper Token    ${token}
    ${claims}=    Appraise FIRME Evidence    ${session}    ${tampered}
    Ear Should Report Failed Verification    ${claims}

FAT001.005 A forged attestation result is detected
    [Documentation]    The relying party's check of the EAR fails when its
    ...    payload is changed: every submod set to affirming, the verifier's
    ...    signature kept.
    ${session}    ${nonce}=    New Veraison Session
    ${token}=    Get TSM Report For Nonce    ${nonce}
    ${ear}=    Submit Evidence To Veraison    ${session}    ${token}    ${FIRME_ATTESTATION_TOKEN_TYPE}
    ${forged}=    Tamper Ear    ${ear}
    Run Keyword And Expect Error    *does not verify*    Ear Should Verify    ${forged}

FAT001.006 A token without an event log is appraised on its measurements
    [Documentation]    The token alone, with no event log, is affirming on
    ...    the launch measurements it carries, and the launch submod has no
    ...    configuration claim (0): nothing says which events the measurements
    ...    fold. Skips without an event log, where FAT001.001 covers it.
    Skip If    not $FIRME_ATTESTATION_LOG    No event log: FAT001.001 sends the token alone
    ${session}    ${nonce}=    New Veraison Session
    ${token}=    Get TSM Report For Nonce    ${nonce}
    ${claims}=    Appraise FIRME Evidence    ${session}    ${token}
    Ear Status Should Be    ${claims}    ${FIRME_ATTESTATION_LAUNCH_SUBMOD}    affirming
    Trust Vector Should Include    ${claims}    ${FIRME_ATTESTATION_LAUNCH_SUBMOD}
    ...    executables=2    configuration=0

FAT002.001 An event log that does not replay to the token is contraindicated
    [Documentation]    The digests of the log's \${FIRME_ATTESTATION_REPLAY_EVENT}
    ...    event are changed, so the log no longer folds to the token's
    ...    measurements: the token vouches for a launch the log does not
    ...    describe. The launch submod is contraindicated, executables 96.
    Skip If    not $FIRME_ATTESTATION_LOG    No event log
    ${session}    ${nonce}=    New Veraison Session
    ${token}=    Get TSM Report For Nonce    ${nonce}
    ${log}=    Change Event Digest    ${FIRME_ATTESTATION_LOG}    ${FIRME_ATTESTATION_REPLAY_EVENT}
    ${claims}=    Appraise FIRME Evidence    ${session}    ${token}    ${log}
    Ear Status Should Be    ${claims}    ${FIRME_ATTESTATION_LAUNCH_SUBMOD}    contraindicated
    Trust Vector Should Include    ${claims}    ${FIRME_ATTESTATION_LAUNCH_SUBMOD}    executables=96

FAT002.002 A kernel event that differs from its reference value is unsupportable
    [Documentation]    The references are provisioned again from a copy of
    ...    the log with the \${FIRME_ATTESTATION_CONFIG_EVENT} digests
    ...    changed, as for a relying party that expects another value. The log
    ...    replays and the measurements match, but that event matches no
    ...    reference value: the launch submod is contraindicated,
    ...    configuration 96. The suite setup's references come back after.
    Skip If    not $FIRME_ATTESTATION_LOG    No event log
    ${changed}=    Change Event Digest    ${FIRME_ATTESTATION_LOG}    ${FIRME_ATTESTATION_CONFIG_EVENT}
    ${changed_log}=    Write Hex To File    ${changed}
    ...    ${FIRME_ATTESTATION_WORK_DIR}/reference-event-log-changed.bin
    TRY
        Run FIRME Attestation Provisioning    ${FIRME_ATTESTATION_REFERENCES}[0]    ${changed_log}
        ${claims}    ${nonce}=    Attest Fresh FIRME Evidence
        Ear Status Should Be    ${claims}    ${FIRME_ATTESTATION_LAUNCH_SUBMOD}    contraindicated
        Trust Vector Should Include    ${claims}    ${FIRME_ATTESTATION_LAUNCH_SUBMOD}
        ...    configuration=96    executables=2
    FINALLY
        Run FIRME Attestation Provisioning    @{FIRME_ATTESTATION_REFERENCES}
    END
