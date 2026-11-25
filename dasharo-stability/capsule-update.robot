*** Settings ***
Metadata            ORDER_SENSITIVE

Library             Collections
Library             OperatingSystem
Library             Process
Library             String
Library             TelnetLibrary    timeout=20 seconds    connection_timeout=120 seconds
Library             SSHLibrary    timeout=90 seconds
Library             RequestsLibrary
# TODO: maybe have a single file to include if we need to include the same
# stuff in all test cases
Resource            ../variables.robot
Resource            ../keywords.robot
Resource            ../lib/dcu.robot

Suite Setup         Run Keywords
...                     Prepare Test Suite
...                     AND    Skip If    not ${CAPSULE_UPDATE_SUPPORT}    Capsule Update not supported
...                     AND    Display Preparation Instructions
...                     AND    Ensure Capsule Files Are Present
...                     AND    Check Platform Fused
...                     AND    Ensure BtG Testing Capsule Is Present
...                     AND    Prepare For ROMHOLE Persistence Test
...                     AND    Run Keyword If    ${CUSTOM_LOGO_SUPPORT}    Prepare For Logo Persistence Test
...                     AND    Flash Base Firmware
...                     AND    Upload Required Files
...                     AND    Get System Values
...                     AND    Set DUT Response Timeout    90s    # a boot can last longer than default 30s
# Only undo what the suite actually changed, so a failed setup does not
# trigger more updates on top of it.
# Restore the firmware first: a test can leave firmware that rejects the
# original EC capsule (CUP300 replaces the root key).
Suite Teardown      Run Keywords
...                     Run Keyword If    ${BASE_FW_FLASHED}    Restore Firmware
...                     AND    Run Keyword If    ${EC_CAPSULE_PATCHED}    Update To Original EC By Capsule
...                     AND    Log Out And Close Connection

Default Tags        automated


*** Variables ***
${CAPSULE_UPDATE_RC0_FW_FILE_NO_LOGO}=          ${NONE}    # Set in Suite Setup "Prepare For Logo Persistence Test"

# To be read from environment variables
${CAPSULE_UPDATE_RC0_FW_FILE}=                  ${NONE}

# variables to be set by setup
${CAPSULE_UPDATE_RC0_FW_FILE_ME_HAP}=           ${NONE}
${CAPSULE_UPDATE_RC0_FW_FILE_ME_ENABLED}=       ${NONE}
# Contains the base firmware used for most tests.
# Will contain CAPSULE_UPDATE_RC0_FW_FILE or CAPSULE_UPDATE_RC0_FW_FILE_ME_HAP depending on ME support
# The LOGO will be replaced in it if CUSTOM_LOGO_SUPPORT
${BASE_FW_FILE}=                                ${NONE}

# # V2 specific variables
${V2_CAP_HAS_TEST_KEYS}=                        ${FALSE}
${CAPSULE_UPDATE_RC0_HAS_TEST_KEYS}=            ${FALSE}

# EC Capsules specific variables
# Version string patched into the EC capsule, so the update is visible
${EC_PATCHED_VERSION}=                          2099-12-31_dasharo

# # Capsules used for testing filenames
${WRONG_KEYS_CAP}=                              ${NONE}
${INVALID_GUID_CAP}=                            ${NONE}

# What the suite changed on the DUT, for the teardown to undo
${BASE_FW_FLASHED}=                             ${FALSE}
${EC_CAPSULE_PATCHED}=                          ${FALSE}
${ORIGINAL_ME_MODE}=                            ${NONE}

# Serial console markers
${FUM_DIALOG_TOP}=                              Update Mode. All firmware write protections are disabled in this mode.
${FUM_DIALOG_BOTTOM}=                           The platform will automatically reboot and disable Firmware Update Mode
# # "P" omitted as it differs in case between the fail and succeed screens
${V2_RESULT_SCREEN_BOTTOM}=
...                                             ress ENTER to reboot

# EFI statuses the firmware records for rejected capsules. They appear both in
# the capsule result variables and on the V2 result screens.
${WRONG_KEYS_CAPSULE_STATUS}=                   Security Violation
${WRONG_GUID_CAPSULE_STATUS}=                   Not Ready

# Capsules are staged on the DUT with fwupdtool by capsule-helper.py
${DUT_CAPSULE_DIR}=                             /root/capsule_testing
${CAPSULE_HELPER}=                              ${DUT_CAPSULE_DIR}/capsule-helper.py
${FWUPDTOOL_ARGS}=                              --force --no-reboot-check
# How long a capsule update may keep the serial console busy
${CAPSULE_UPDATE_TIMEOUT}=                      500s

# Save V2 capsules result screens for verification
# to not run the updates multiple times
&{V2_RESULT_SCREENS}=                           &{EMPTY}

# Manual UX tests messages
${T}=                                           ${SPACE}${SPACE}${SPACE}
@{MANUAL_UX_PREP_MESSAGE}=
...                                             A capsule update will be performed shortly after choosing PASS.
...                                             This includes booting an OS and rebooting into the update and can take up to a minute or two.
...                                             Observe the screen and note the results. Directly after the update
...                                             ends, you will be asked to verify the following tests:\n
@{CUP_250_MESSAGE}=
...                                             CUP250:
...                                             ${T}The width of the progress bar matches docs regardless of whether the default
...                                             ${T}Dasharo logo or a custom one is set. See the screenshot at
...                                             ${T}https://docs.dasharo.com/guides/capsule-update for reference.
@{CUP_251_MESSAGE}=
...                                             CUP251:
...                                             ${T}The Update screen should show the hardware vendor logo for supported vendors:
...                                             ${T}NovaCustom, Protectli, Tuxedo.
...                                             ${T}Other platforms should show the Dasharo logo.
...                                             ${T}The logo should fill most of the screen and look sharp.
...                                             ${T}Refer to docs.dasharo.com: https://docs.dasharo.com/guides/capsule-update/#newer-versions-v2_1
@{CUP_252_MESSAGE}=
...                                             CUP252:
...                                             ${T}The progress bar should move smoothly. It should not look like it's frozen.
...                                             ${T}The time between updates should not exceed 3 seconds.
@{CUP_253_MESSAGE}=
...                                             CUP253:
...                                             ${T}The update should result in a green "Firmware Update Succeeded" screen.
...                                             ${T}It should correctly print the firmware versions:
...                                             ${T}- From which the update was run (BASE version)
...                                             ${T}- To which the firmware was updated (FW_FILE version)

@{CUP_280_MESSAGE}=
...                                             CUP280:
...                                             ${T}The update should result in an orange "Firmware Update Failed" screen.
...                                             ${T}The result screen should say: `Status of payload: Security Violation`
...                                             ${T}Refer to docs.dasharo.com: https://docs.dasharo.com/guides/capsule-update/#newer-versions-v2_2
@{CUP_281_MESSAGE}=
...                                             CUP281:
...                                             ${T}The update should result in an orange "Firmware Update Failed" screen.
...                                             ${T}The result screen should say: `Status of payload: Not Ready`
...                                             ${T}Refer to docs.dasharo.com: https://docs.dasharo.com/guides/capsule-update/#newer-versions-v2_2


*** Test Cases ***
CUP001.101 Capsule Update With Wrong Keys (EDK2 UEFI)
    [Documentation]    Check that DUT rejects flashing a capsule signed with invalid certificate.
    [Tags]    automated    semiauto
    ${manual_gui}=    Evaluate    ${CAPSULE_UPDATE_V2_SUPPORT} and ${SHOULD_RUN_SEMIAUTO_TESTS}
    IF    ${manual_gui}
        Manual UI Verification Prompt    ${CUP_280_MESSAGE}    prepare=${TRUE}
    END
    Set To Dictionary    ${V2_RESULT_SCREENS}    wrong_cert.cap    ${EMPTY}
    ${results}    ${version_changed}=    Perform Capsule Update And Return Status
    ...    wrong_cert.cap
    ...    manual_v2_results_screen=${manual_gui}
    Should Contain    ${results}    status=${WRONG_KEYS_CAPSULE_STATUS}
    Should Not Be True    ${version_changed}

CUP280.101 Capsule Update V2 Failure Screen Wrong Keys (EDK2 UEFI)
    [Documentation]    Check whether Capsules V2 failure result screen appears
    ...    and has expected contents.
    [Tags]    semiauto
    Skip If    not ${CAPSULE_UPDATE_V2_SUPPORT}    CUP280.101 not supported
    Skip If    not ${SHOULD_RUN_SEMIAUTO_TESTS}    CUP280.101 not supported

    # Populated in CUP001.101
    ${screen}=    Get From Dictionary    ${V2_RESULT_SCREENS}    wrong_cert.cap    default=${NONE}
    IF    $screen is ${None}
        Skip    CUP280 depends on CUP001. The dependency was not run.
    END
    IF    '${OPTIONS_LIB}' == 'options-lib_uefi-setup-menu'
        Should Contain    ${screen}    ${WRONG_KEYS_CAPSULE_STATUS}
    END

    Manual UI Verification Prompt    ${CUP_280_MESSAGE}

CUP002.101 Capsule Update With Wrong GUID (EDK2 UEFI)
    [Documentation]    Check that DUT rejects flashing a capsule with invalid GUID.
    [Tags]    automated    semiauto
    Skip If    ${CAPSULE_UPDATE_V2_SUPPORT} and not ${CAPSULE_UPDATE_RC0_HAS_TEST_KEYS}
    ...    Capsule Update V2 - the test requires base firmware with testing keys - provided production firmware
    ${manual_gui}=    Evaluate    ${CAPSULE_UPDATE_V2_SUPPORT} and ${SHOULD_RUN_SEMIAUTO_TESTS}
    IF    ${manual_gui}
        Manual UI Verification Prompt    ${CUP_281_MESSAGE}    prepare=${TRUE}
    END
    Set To Dictionary    ${V2_RESULT_SCREENS}    invalid_guid.cap    ${EMPTY}
    ${results}    ${version_changed}=    Perform Capsule Update And Return Status
    ...    invalid_guid.cap
    ...    manual_v2_results_screen=${manual_gui}
    Should Contain    ${results}    status=${WRONG_GUID_CAPSULE_STATUS}
    Should Not Be True    ${version_changed}

CUP281.101 Capsule Update V2 Failure Screen Wrong GUID (EDK2 UEFI)
    [Documentation]    Check whether Capsules V2 failure result screen appears
    ...    and has expected contents.
    [Tags]    semiauto
    Skip If    not ${CAPSULE_UPDATE_V2_SUPPORT}    CUP281.101 not supported
    Skip If    not ${SHOULD_RUN_SEMIAUTO_TESTS}    CUP281.101 not supported

    # Populated in CUP002.101
    ${screen}=    Get From Dictionary    ${V2_RESULT_SCREENS}    invalid_guid.cap    default=${NONE}
    IF    $screen is ${None}
        Skip    CUP281 depends on CUP002. The dependency was not run.
    END
    IF    '${OPTIONS_LIB}' == 'options-lib_uefi-setup-menu'
        Should Contain    ${screen}    ${WRONG_GUID_CAPSULE_STATUS}
    END

    Manual UI Verification Prompt    ${CUP_281_MESSAGE}

CUP003.101 Capsule Update with wrong BtG key (EDK2 UEFI)
    [Documentation]    Check that the DUT rejects updates signed with the wrong BtG key on a fused platform.
    [Tags]    semiauto
    Skip If    not ${INTEL_CBNT_SUPPORT}    CUP003.101 not supported on this system
    Skip If    not ${INTEL_CBNT_BOOTGUARD_FUSED}    CUP003.101 not supported on this system
    ${btg_capsule}=    Get Variable Value    $BTG_CAPSULE_FW_FILE
    Skip If    $btg_capsule is None    CUP003.101 needs BTG_CAPSULE_FW_FILE
    Power On
    Boot System Or From Connected Disk    ${DEFAULT_BOOT_OS_ID}
    Login To Linux With Root Privileges
    Check The Update Screen For BtG Error Message    pre=${TRUE}
    Stage Capsules And Reboot    invalid_btg_signature.cap
    Check The Update Screen For BtG Error Message

CUP130.101 Verifying BIOS Settings Persistence After Update - PART 1 (EDK2 UEFI)
    [Documentation]    Check if BIOS settings didn't change after Capsule Update.
    Power On
    Boot System Or From Connected Disk    ${DEFAULT_BOOT_OS_ID}
    ${state}=    Get UEFI Option    ${DCU_SUPPORTED_BOOLEAN_SMMSTORE_VARIABLE}
    VAR    ${SMMSTORE_VARIABLE_PERSISTENCE_INITIAL_STATE}=    ${state}    scope=SUITE
    ${new_state}=    Evaluate    not ${state}
    Set UEFI Option    ${DCU_SUPPORTED_BOOLEAN_SMMSTORE_VARIABLE}    ${new_state}

CUP150.101 Capsule Update (EDK2 UEFI)
    [Documentation]    Check for a successful Capsule Update using EDK2 testing keys.
    ...    Please note that the test number is high on purpose. This test will flash FW! In future
    ...    if additional test cases will be created - when running the whole suite - It will be good
    ...    to keep the number of actual FW updates to minimum to prevent chip degradation.
    Skip If    ${CAPSULE_UPDATE_V2_SUPPORT} and not ${V2_CAP_HAS_TEST_KEYS}
    ...    Capsule Update V2 - production capsule provided, testing keys tests not supported
    IF    ${SHOULD_RUN_SEMIAUTO_TESTS}
        VAR    @{manual_gui_messages}=    ${CUP_250_MESSAGE}
        IF    ${CAPSULE_UPDATE_V2_SUPPORT}
            Append To List    ${manual_gui_messages}
            ...    ${CUP_251_MESSAGE}
            ...    ${CUP_252_MESSAGE}
            ...    ${CUP_253_MESSAGE}
        END
        Manual UI Verification Prompt    @{manual_gui_messages}    prepare=${TRUE}
    END
    ${verify_results_screen}=    Evaluate    ${CAPSULE_UPDATE_V2_SUPPORT} and ${SHOULD_RUN_SEMIAUTO_TESTS}
    # V2 firmware applies the BIOS and EC capsules staged together. V1
    # firmware loses the EC capsule when the BIOS update resets the platform,
    # and a V1 to V2 transitional BIOS capsule leaves V2 firmware that only
    # takes V2 EC capsules, so with V1 the EC gets its own update afterwards.
    ${ec_update}=    Evaluate    '${EC_CAPSULE_UPDATE_SUPPORT}' == '${TRUE}'
    ${ec_staged_together}=    Evaluate    ${ec_update} and ${CAPSULE_UPDATE_V2_SUPPORT}
    VAR    @{capsules}=    valid_capsule.cap
    IF    ${ec_staged_together}
        Append To List    ${capsules}    ec_capsule.cap
        # Set before the update, so the teardown restores the EC even if
        # the test fails after the EC got updated.
        VAR    ${EC_CAPSULE_PATCHED}=    ${TRUE}    scope=SUITE
    END
    ${results}    ${version_changed}=    Perform Capsule Update And Return Status
    ...    @{capsules}
    ...    manual_v2_results_screen=${verify_results_screen}
    ...    ec_update=${ec_staged_together}
    Capsule Results Should Be Successful    ${results}
    Should Be True    ${version_changed}
    IF    ${ec_staged_together}
        ${ec_version}=    Get EC Version Linux    After update
    ELSE IF    ${ec_update}
        VAR    ${EC_CAPSULE_PATCHED}=    ${TRUE}    scope=SUITE
        ${ec_version}=    Update EC By Capsule    ec_capsule.cap
    END
    IF    ${ec_update}
        Should Contain    ${ec_version}    ${EC_PATCHED_VERSION}
        ...    The EC still runs ${ec_version}, the EC capsule was not applied.
    END

CUP151.101 Capsule Update Production Keys (EDK2 UEFI)
    [Documentation]    Check for a successful Capsule Update using the production keys.
    ...    Please note that the test number is high on purpose. This test will flash FW! In future
    ...    if additional test cases will be created - when running the whole suite - It will be good
    ...    to keep the number of actual FW updates to minimum to prevent chip degradation.
    Skip If
    ...    not ${CAPSULE_UPDATE_V2_SUPPORT}
    ...    CAPSULE_UPDATE_V2_SUPPORT==False, Production Capsule Update keys only supported in V2 capsules
    Skip If
    ...    ${V2_CAP_HAS_TEST_KEYS}
    ...    CAPSULE_FW_FILE contains testing keys, provide production capsule to test Capsule Update with Production keys
    IF    ${SHOULD_RUN_SEMIAUTO_TESTS}
        VAR    @{manual_gui_messages}=    ${CUP_250_MESSAGE}
        IF    ${CAPSULE_UPDATE_V2_SUPPORT}
            Append To List    ${manual_gui_messages}
            ...    ${CUP_251_MESSAGE}
            ...    ${CUP_252_MESSAGE}
            ...    ${CUP_253_MESSAGE}
        END
        Manual UI Verification Prompt    @{manual_gui_messages}    prepare=${TRUE}
    END
    ${verify_results_screen}=    Evaluate    ${CAPSULE_UPDATE_V2_SUPPORT} and ${SHOULD_RUN_SEMIAUTO_TESTS}
    # V2 EC capsules are signed with production keys too, so stage the
    # original EC capsule along. It usually has the version the EC already
    # runs, so only the recorded results show whether it was accepted.
    ${ec_update}=    Evaluate    '${EC_CAPSULE_UPDATE_SUPPORT}' == '${TRUE}'
    VAR    @{capsules}=    valid_capsule.cap
    IF    ${ec_update}
        Append To List    ${capsules}    ec_capsule_unpatched.cap
    END
    ${results}    ${version_changed}=    Perform Capsule Update And Return Status
    ...    @{capsules}
    ...    manual_v2_results_screen=${verify_results_screen}
    ...    ec_update=${ec_update}
    Capsule Results Should Be Successful    ${results}
    Should Be True    ${version_changed}

CUP250.101 Capsule Update Progress Bar - Default Logo (EDK2 UEFI)
    [Documentation]    Verify that the Capsule Update screen looks as expected
    ...    and the progress bar is scaled properly using a default logo.
    [Tags]    semiauto
    Manual UI Verification Prompt    ${CUP_250_MESSAGE}

CUP251.101 Capsule Update V2 UX Custom Logo (EDK2 UEFI)
    [Documentation]    Verify that the Capsule Update V2 screen shows the
    ...    expected logo for a given platform.
    [Tags]    semiauto
    Skip If    not ${CAPSULE_UPDATE_V2_SUPPORT}    CUP251.101 not supported
    Manual UI Verification Prompt    ${CUP_251_MESSAGE}

CUP252.101 Capsule Update V2 UX Smooth Progress Bar (EDK2 UEFI)
    [Documentation]    Verify that the Capsule Update V2 screen progress bar
    ...    advances smoothly and doesn't freeze.
    [Tags]    semiauto
    Skip If    not ${CAPSULE_UPDATE_V2_SUPPORT}    CUP252.101 not supported
    Manual UI Verification Prompt    ${CUP_252_MESSAGE}

CUP253.101 Capsule Update V2 UX Success Screen (EDK2 UEFI)
    [Documentation]    Verify that the Capsule Update V2 success result screen appears
    ...    and has expected contents.
    [Tags]    semiauto
    Skip If    not ${CAPSULE_UPDATE_V2_SUPPORT}    CUP253.101 not supported
    Manual UI Verification Prompt    ${CUP_253_MESSAGE}

CUP160.101 Verifying BIOS Settings Persistence After Update - PART 2 (EDK2 UEFI)
    Power On
    Boot System Or From Connected Disk    ${DEFAULT_BOOT_OS_ID}
    ${state}=    Get UEFI Option    ${DCU_SUPPORTED_BOOLEAN_SMMSTORE_VARIABLE}
    Should Not Be Equal    ${state}    ${SMMSTORE_VARIABLE_PERSISTENCE_INITIAL_STATE}

CUP170.201 Verifying UUID (Ubuntu)
    [Documentation]    Check if UUID didn't change after Capsule Update.
    Skip If    not ${TESTS_IN_UBUNTU_SUPPORT}    CUP170.201 not supported
    Power On
    Boot And Login To OS    ${ENV_ID_UBUNTU}
    Switch To Root User
    Get Ubuntu System Values    UPDATED_SERIAL    UPDATED_UUID    UPDATED_LOGO_SHA256

    Log To Console    \n[Before Update] ${ORIGINAL_UUID}
    Log To Console    \n[After Update] ${UPDATED_UUID}

    Should Be Equal    ${ORIGINAL_UUID}    ${UPDATED_UUID}
    IF    ${ROMHOLE_SUPPORT} == ${TRUE}
        # dmidecode reports all FFs as "Not Present":
        # https://github.com/mirror/dmidecode/blob/b70f6ee0f2e879deebc630da20d27d350407889e/dmidecode.c#L461
        Should Be Equal    ${UPDATED_UUID}    Not Present
    END

CUP170.301 Verifying UUID (Windows)
    [Documentation]    Check if UUID didn't change after Capsule Update.
    Skip If    not ${TESTS_IN_WINDOWS_SUPPORT}    CUP170.301 not supported

    Power On
    Boot And Login To OS    ${ENV_ID_WINDOWS}
    Get Windows System Values    WIN_UPDATED_SERIAL    WIN_UPDATED_UUID

    Log To Console    \n[Before Update] ${WIN_ORIGINAL_UUID}
    Log To Console    \n[After Update] ${WIN_UPDATED_UUID}

    Should Be Equal    ${WIN_ORIGINAL_UUID}    ${WIN_UPDATED_UUID}
    IF    ${ROMHOLE_SUPPORT} == ${TRUE}
        Should Be Equal    ${WIN_UPDATED_UUID}    ffffffff-ffff-ffff-ffff-ffffffffffff
    END

CUP180.201 Verifying Serial Number (Ubuntu)
    [Documentation]    Check if serial number didn't change after Capsule Update.
    Skip If    not ${TESTS_IN_UBUNTU_SUPPORT}    CUP180.201 not supported
    ${tmp}=    Get Variable Value    $UPDATED_SERIAL
    IF    $tmp is None
        Power On
        Boot And Login To OS    ${ENV_ID_UBUNTU}
        Switch To Root User
        Get Ubuntu System Values    UPDATED_SERIAL    UPDATED_UUID    UPDATED_LOGO_SHA256
    END

    Log To Console    \n[Before Update] ${ORIGINAL_SERIAL}
    Log To Console    \n[After Update] ${UPDATED_SERIAL}

    Should Be Equal    ${ORIGINAL_SERIAL}    ${UPDATED_SERIAL}

CUP180.301 Verifying Serial Number (Windows)
    [Documentation]    Check if serial number didn't change after Capsule Update.
    Skip If    not ${TESTS_IN_WINDOWS_SUPPORT}    CUP180.301 not supported
    ${tmp}=    Get Variable Value    $WIN_UPDATED_SERIAL
    IF    $tmp is None
        Power On
        Boot And Login To OS    ${ENV_ID_WINDOWS}
        Get Windows System Values    WIN_UPDATED_SERIAL    WIN_UPDATED_UUID
    END

    Log To Console    \n[Before Update] ${WIN_ORIGINAL_SERIAL}
    Log To Console    \n[After Update] ${WIN_UPDATED_SERIAL}

    Should Be Equal    ${WIN_ORIGINAL_SERIAL}    ${WIN_UPDATED_SERIAL}

CUP190.201 Verifying If Custom Logo Persists Across updates (Ubuntu)
    [Documentation]    Check if Logo didn't change after Capsule Update.
    Skip If    not ${CUSTOM_LOGO_SUPPORT}    CUP190.201 not supported
    Skip If    not ${TESTS_IN_UBUNTU_SUPPORT}    CUP190.201 not supported
    Power On
    Boot And Login To OS    ${ENV_ID_UBUNTU}
    Switch To Root User
    Get Ubuntu System Values    UPDATED_SERIAL    UPDATED_UUID    UPDATED_LOGO_SHA256
    Should Be Equal    ${ORIGINAL_LOGO_SHA256}    ${UPDATED_LOGO_SHA256}

CUP240.101 Capsule Update UX Tests - Observation (EDK2 UEFI)
    [Documentation]    Collect the observations about how the capsule update UX looks.
    ...    Use them later to confirm it looks as expected.
    [Tags]    semiauto
    # RF doesn't permit empty tests and marking it as skipped would be
    # distracting.
    Skip If    ${FALSE}    No-op/removed test: functionality merged into CUP150.

CUP260.101 Capsule update in Firmware Update Mode works (EDK2 UEFI)
    [Documentation]    Check if capsule update works when in Firmware Update
    ...    Mode
    Skip If    not ${TESTS_IN_FIRMWARE_SUPPORT}
    Skip If    ${CAPSULE_DOES_NOT_PERSIST_ACROSS_RESET}    Capsules do not survive reset on this platform
    Skip If    "${OPTIONS_LIB}" == "options-lib_dcu"
    Skip If
    ...    not ${CAPSULE_UPDATE_IN_FUM_SUPPORT}
    ...    CUP260.101 requires iPXE+DTS FUM boot, not supported on this platform
    IF    ${FUM_BOOT_IPXE_FOR_AUTO_UPDATE}
        Power On
    ELSE
        Set UEFI Option    NetworkBoot    ${TRUE}
    END
    # Enable FUM
    ${setup_menu}=    Enter Setup Menu Tianocore And Return Construction
    ${dasharo_menu}=    Enter Dasharo System Features    ${setup_menu}
    ${security_menu}=    Enter Dasharo Submenu    ${dasharo_menu}    Dasharo Security Options
    Enter Submenu From Snapshot    ${security_menu}    Enter Firmware Update Mode
    Read From Terminal Until    Press ENTER to continue and reboot
    Press Enter
    ${fum_appeared}    ${menu}=    Handle FUM Screen
    IF    ${FUM_BOOT_IPXE_FOR_AUTO_UPDATE}
        # Stop iPXE from booting default option as it contains workaround for this
        # issue
        Read From Terminal Until    efi/FirmwareUpdateMode:hex = 01
        IF    '${DUT_CONNECTION_METHOD}' == 'pikvm'
            VAR    @{combo}=    ControlLeft    KeyC
            Key Combination PiKVM    ${combo}
        ELSE
            Press Key N Times    1    ${CTRL_C}
        END
        Enter IPXE Shell Submenu
    ELSE
        IF    ${fum_appeared}
            Enter Submenu From Snapshot    ${menu}    ${IPXE_BOOT_ENTRY}
            Enter IPXE Shell Submenu
        ELSE
            Enter IPXE
        END
    END
    Execute Command In Terminal    dhcp
    # Write Bare allows to set interval between each character which might be
    # needed on slower platforms/serial connection
    Write Bare Into Terminal    chain http://boot.dasharo.com/dts/dts-no-fum-fix.ipxe\n    interval=0.2
    # Boot into DTS shell
    Set DUT Response Timeout    5m
    Read From Terminal Until Regexp    \.cpio\.gz\.\.\.|\.efi
    Read From Terminal Until    ok
    Wait For DTS To Boot    fum=${TRUE}
    Write Into Terminal    ${DTS_FUM_MENU_OPT}
    Enter Shell In DTS
    # Upload capsule
    Execute Command In Terminal    systemctl start sshd
    VAR    ${DEVICE_OS_USERNAME}=    root    scope=Test
    VAR    ${DEVICE_OS_PASSWORD}=    ${EMPTY}    scope=Test
    Send File To DUT    ${CAPSULE_FW_FILE}    /valid_capsule.cap
    Execute Command In Terminal Should Succeed
    ...    cp /valid_capsule.cap /dev/efi_capsule_loader
    ...    Failed to queue capsule update via /dev/efi_capsule_loader
    # Verify
    ${dmesg}=    Execute Command In Terminal    dmesg | tail
    Should Contain    ${dmesg}    efi: Successfully uploaded capsule
    Write Into Terminal    reboot
    Restore Initial DUT Connection Method
    Set DUT Response Timeout    5m
    Enter Setup Menu Tianocore

CUP270.101 Automatic ME Disable Works (EDK2 UEFI)
    [Documentation]    By using on-disk capsules it is possible to automatically
    ...    disable ME prior to an update making the process much more
    ...    straightforward. The tests verifies whether a capsule update can be
    ...    performed with ME Enabled when the capsule is loaded.
    Skip If    not ${DASHARO_INTEL_ME_MENU_SUPPORT}    CUP270.101 not supported
    Skip If    not ${CAPSULE_UPDATE_V2_SUPPORT}    CUP270.101 not supported
    Flash Firmware With ME Mode    ${CAPSULE_UPDATE_RC0_FW_FILE_ME_ENABLED}    Enabled
    ${results}    ${version_changed}=    Perform Capsule Update And Return Status
    ...    valid_capsule.cap
    ...    ondisk=${TRUE}
    Capsule Results Should Be Successful    ${results}
    Should Be True    ${version_changed}

CUP300.101 Can replace root key by editing CBFS (EDK2 UEFI)
    [Documentation]    Verify that capsules are authenticated against root key
    ...    stored in CBFS. Flash firmware with the root key used for signing
    ...    wrong_cert.cap and observe it working this time after checking that
    ...    valid_capsule.cap now causes a security violation.

    # Editing CBFS requires resigning, so skipping if IBG is in use. The test
    # should still work on an unfused unit that doesn't block boot on
    # verification issues.
    Skip If    ${INTEL_CBNT_BOOTGUARD_FUSED}    CUP300.101 is incompatible with IBG

    # Should work, but root key from CBFS doesn't really have an effect for V1,
    # so no point testing it.
    Skip If    not ${CAPSULE_UPDATE_V2_SUPPORT}    CUP300.101 is useless for V1

    VAR    ${fw_with_customkey}=    ${BASE_FW_FILE}_customkey.rom

    # Prepare and flash firmware image with our custom root key.

    ${rc}=    Run And Return Rc    cp -f ${BASE_FW_FILE} ${fw_with_customkey}
    Should Be Equal As Integers    ${rc}    0
    ...    Failed to copy base ROM for root key editing.

    # "COREBOOT" must be there and operations on it must succeed, or the
    # firmware is wrong.
    ${rc}=    Run And Return Rc    cbfstool ${fw_with_customkey} remove -n root_key
    Should Be Equal As Integers    ${rc}    0    Base ROM has no root key?
    ${rc}=    Run And Return Rc    cbfstool ${fw_with_customkey} add -n root_key -f ./scripts/capsules/root.xdr -t raw
    Should Be Equal As Integers    ${rc}    0    Failed to replace root key.

    # Other regions are optional and can fail. Running commands one by one
    # instead of pasting regions as a comma-separated list, to update all that
    # are present. "COREBOOT_B" is "how" COREBOOT_TS was renamed by upstream.
    VAR    @{regions}=    FW_MAIN_A    FW_MAIN_B    COREBOOT_TS    COREBOOT_B
    FOR    ${region}    IN    @{regions}
        ${rc}=    Run And Return Rc    cbfstool ${fw_with_customkey} remove -r ${region} -n root_key 2>&1
        IF    ${rc} == 0
            # If the file was removed, the region exists, so adding the file
            # must succeed.
            ${rc}=    Run And Return Rc
            ...    cbfstool ${fw_with_customkey} add -r ${region} -n root_key -f ./scripts/capsules/root.xdr -t raw
            Should Be Equal As Integers    ${rc}    0    Failed to replace root key in ${region}.
        END
    END

    # Firmware with vboot enabled needs to be resigned to not end up using
    # read-only partition and spam pop-ups that break tests. When BootGuard
    # signing isn't enforced, can use any keys as long as firmware is internally
    # consistent.
    Resign Vboot Firmware With Temporary Keys    ${fw_with_customkey}

    Flash Firmware    ${fw_with_customkey}

    # Previously "good" capsule is no longer accepted.
    ${results}    ${version_changed}=    Perform Capsule Update And Return Status
    ...    valid_capsule.cap
    Should Contain    ${results}    status=${WRONG_KEYS_CAPSULE_STATUS}
    Should Not Be True    ${version_changed}

    # Previously "bad" capsule now succeeds.
    ${results}    ${version_changed}=    Perform Capsule Update And Return Status
    ...    wrong_cert.cap
    Capsule Results Should Be Successful    ${results}
    Should Be True    ${version_changed}


*** Keywords ***
Check Platform Fused
    [Documentation]    Check if the platform FPFs are committed and set a
    ...    variable for use by other keywords.
    IF    not ${INTEL_CBNT_BOOTGUARD_FUSING_SUPPORT}
        Log To Console    Platform cannot be fused. Will skip tests that depend
        ...    on platform fusing.
        VAR    ${INTEL_CBNT_BOOTGUARD_FUSED}=    ${FALSE}    scope=GLOBAL
        RETURN
    END
    Power On
    Boot And Login To OS    ${DEFAULT_BOOT_OS_ID}
    Switch To Root User
    ${out_cbmem}=    Execute Command In Terminal    cbmem -1 | grep ME
    ${fused}=    Run Keyword And Return Status
    ...    Should Match Regexp    ${out_cbmem}    FPFs Committed\\s+:\\s+YES\\b
    VAR    ${INTEL_CBNT_BOOTGUARD_FUSED}=    ${fused}    scope=GLOBAL
    Log To Console    Boot Guard FPFs committed: ${fused}
    Exit From Root User

Perform Capsule Update And Return Status
    [Documentation]    Stages the given capsules (file names in
    ...    ${DUT_CAPSULE_DIR}) with fwupd, reboots into the update and returns
    ...    the capsule results recorded by the firmware, plus whether the
    ...    firmware version changed. A successful BIOS update can leave no
    ...    record (see Get Capsule Results), so success shows in the version;
    ...    rejected capsules are recorded.
    ...    Set ec_update when an EC capsule is staged, to log the EC version.
    [Arguments]    @{capsules}    ${ondisk}=${FALSE}    ${manual_v2_results_screen}=${FALSE}    ${ec_update}=${FALSE}
    Power On
    Boot System Or From Connected Disk    ${DEFAULT_BOOT_OS_ID}
    Login To Linux With Root Privileges
    ${original_bios_version}=    Get BIOS Version Linux    Before update
    IF    ${ec_update}    Get EC Version Linux    Before update

    Stage Capsules And Reboot    @{capsules}
    ...    ondisk=${ondisk}
    ...    manual_v2_results_screen=${manual_v2_results_screen}

    Boot System Or From Connected Disk    ${DEFAULT_BOOT_OS_ID}
    Login To Linux With Root Privileges
    ${updated_bios_version}=    Get BIOS Version Linux    After update
    ${version_changed}=    Evaluate    $original_bios_version != $updated_bios_version

    ${results}=    Get Capsule Results
    RETURN    ${results}    ${version_changed}

Stage Capsules And Reboot
    [Documentation]    Stages capsules with `fwupdtool install-blob` and
    ...    reboots into the update. Requires a root shell on the DUT. Returns
    ...    after the update has finished and the platform has rebooted again.
    [Arguments]    @{capsules}    ${ondisk}=${FALSE}    ${manual_v2_results_screen}=${FALSE}
    VAR    @{paths}=    @{EMPTY}
    FOR    ${capsule}    IN    @{capsules}
        Append To List    ${paths}    ${DUT_CAPSULE_DIR}/${capsule}
    END
    VAR    ${paths}=    @{paths}    separator=${SPACE}
    # Capsules that do not survive a reset can only be delivered on disk.
    VAR    ${cod_option}=    ${EMPTY}
    IF    ${ondisk} or ${CAPSULE_DOES_NOT_PERSIST_ACROSS_RESET}
        VAR    ${cod_option}=    --require-cod
    END
    VAR    ${command}=
    ...    python3 ${CAPSULE_HELPER} stage ${cod_option}
    ...    --fwupdtool-args='${FWUPDTOOL_ARGS}' ${paths}; echo "HELPER_RC=$?"
    ...    separator=${SPACE}
    ${out}=    Execute Command In Terminal    ${command}    timeout=2m
    Should Match Regexp    ${out}    (?m)^HELPER_RC=0\\s*$
    ...    Staging ${capsules} with fwupd failed:\n${out}

    ${boot_id}=    Execute Command In Terminal    cat /proc/sys/kernel/random/boot_id
    Execute Reboot Command    assume_correct_boot=${TRUE}
    IF    '${DUT_CONNECTION_METHOD}' == 'SSH'
        Wait For Capsule Update To Finish Over SSH    ${boot_id}
    ELSE IF    '${OPTIONS_LIB}' == 'options-lib_uefi-setup-menu'
        Wait For Capsule Update To Finish    ${capsules}[0]    ${manual_v2_results_screen}
    END

Wait For Capsule Update To Finish
    [Documentation]    Follows the serial console through the update. The POST
    ...    screen appears twice: when rebooting into the update, and after the
    ...    update finishes and the platform resets.
    [Arguments]    ${capsule}    ${manual_v2_results_screen}=${FALSE}
    ${prev_timeout}=    Set DUT Response Timeout    ${CAPSULE_UPDATE_TIMEOUT}
    VAR    ${post_screen_counter}=    ${0}
    FOR    ${_}    IN RANGE    5
        ${screen}=    Handle Capsule Update Screens    manual_v2_results_screen=${manual_v2_results_screen}
        IF    '${TIANOCORE_STRING}' in $screen
            ${post_screen_counter}=    Evaluate    ${post_screen_counter} + 1
        END
        IF    '${V2_RESULT_SCREEN_BOTTOM}' in $screen
            # For use in tests that verify the UI
            Set To Dictionary    ${V2_RESULT_SCREENS}    ${capsule}    ${screen}
        END
        IF    ${post_screen_counter} == 2    BREAK
    END
    Set DUT Response Timeout    ${prev_timeout}

Wait For Capsule Update To Finish Over SSH
    [Documentation]    Without a serial console, the end of the update shows
    ...    only as the OS coming back. Logs in again until the OS reports a
    ...    boot ID other than ${old_boot_id}, so the suite does not log in to
    ...    the OS that is still shutting down.
    [Arguments]    ${old_boot_id}
    Wait Until Keyword Succeeds    ${CAPSULE_UPDATE_TIMEOUT}    10s
    ...    OS Should Have Rebooted    ${old_boot_id}

OS Should Have Rebooted
    [Arguments]    ${old_boot_id}
    # No boot order recovery: it would power cycle the DUT during the update.
    Login To Booted OS    try_recover_from_invalid_os_booted=${FALSE}
    Switch To Root User
    ${boot_id}=    Execute Command In Terminal    cat /proc/sys/kernel/random/boot_id
    Should Not Be Equal    ${boot_id.strip()}    ${old_boot_id.strip()}
    ...    The OS has not rebooted yet.

Get Capsule Results
    [Documentation]    Returns the capsule results the firmware recorded since
    ...    the last staging, one `RESULT` line per processed firmware capsule.
    ...    fwupd's splash screen capsules are reported as `UX` lines and left
    ...    out. A successful update can leave no record at all: while it
    ...    writes the BIOS region, the firmware does not write EFI variables,
    ...    and firmware without the Capsule-on-Disk reporting fix records only
    ...    capsules flagged PersistAcrossReset, which release capsules may not
    ...    be. So the callers check the firmware versions to confirm an update
    ...    and the recorded status to confirm a rejection.
    ${out}=    Execute Command In Terminal    python3 ${CAPSULE_HELPER} results
    ${recorded}=    Run Keyword And Return Status
    ...    Should Match Regexp    ${out}    (?m)^(RESULT|UX) Capsule
    IF    not ${recorded}
        Log    The firmware recorded no capsule result. Helper output:\n${out}    WARN
    END
    ${results}=    Get Lines Matching Regexp    ${out}    RESULT .*
    RETURN    ${results}

Capsule Results Should Be Successful
    [Documentation]    Fails if the firmware rejected any firmware capsule. The
    ...    version check in the tests confirms the update itself.
    [Arguments]    ${results}
    ${failed}=    Get Lines Matching Regexp    ${results}    (?!.*status=Success).+
    Should Be Empty    ${failed}    The firmware rejected capsules:\n${failed}

Check The Update Screen For BtG Error Message
    [Arguments]    ${pre}=${FALSE}
    VAR    ${message}=
    ...    Verify that the orange BtG
    ...    error message popup screen appears on the screen. Ensure that the
    ...    update abort reason and the fused OEM RK hash are printed, and that
    ...    the popup fits on the screen and is readable. See the screenshot at
    ...    https://docs.dasharo.com/guides/capsule-update#troubleshooting for
    ...    reference.
    ...    separator=\n
    IF    ${pre}
        VAR    ${message}=
        ...    A capsule update will be performed after choosing PASS.
        ...    Observe the screen and verify the following:
        ...    ${message}
        ...    separator=\n
    END
    Execute Manual Step    ${message}

Get Key To Press
    [Arguments]    ${text}
    ${matches}=    Get Regexp Matches    ${text}    [0-9]
    VAR    ${digit}=    ${matches[0]}
    Log    Found digit: ${digit}
    RETURN    ${digit}

Get BIOS Version Linux
    [Arguments]    ${label}
    ${bios_version}=    Get Firmware Version From Dmidecode
    Log To Console    \n[${label}] ${bios_version}
    RETURN    ${bios_version}

Get EC Version Linux
    [Arguments]    ${label}
    ${ec_version}=    Get EC Firmware Version From Dmidecode
    Log To Console    \n[${label}] ${ec_version}
    RETURN    ${ec_version}

Handle Capsule Update Screens
    [Arguments]    ${expect_fum}=${FALSE}    ${manual_v2_results_screen}=${FALSE}
    # If there is no FUM screen and the update finishes, we land in the POST screen
    # If the update did not start yet as the FUM mode must be authorized
    VAR    ${potential_screens_regex}=
    ...    (${TIANOCORE_STRING})
    ...    (${FUM_DIALOG_TOP})
    ...    separator=|

    IF    ${CAPSULE_UPDATE_V2_SUPPORT}
        # Then after the update finishes, a result screen will be presented
        VAR    ${potential_screens_regex}=    ${potential_screens_regex}|(${V2_RESULT_SCREEN_BOTTOM})
    END
    ${out}=    Read From Terminal Until Regexp    ${potential_screens_regex}

    IF    '${FUM_DIALOG_TOP}' in $out
        IF    not ${expect_fum}
            Log
            ...    Unexpected FUM dialog - capsule may be corrupted, skipped by coreboot, or firmware is an older version that always enters FUM
            ...    WARN
        END
        ${fum_screen}=    Read From Terminal Until    ${FUM_DIALOG_BOTTOM}
        ${digit}=    Get Key To Press    ${fum_screen}
        Write Bare Into Terminal    ${digit}
    ELSE IF    '${TIANOCORE_STRING}' in $out
        Log    Tianocore string
    ELSE IF    '${V2_RESULT_SCREEN_BOTTOM}' in $out
        IF    ${manual_v2_results_screen}
            Execute Manual Step    message=Note the result screen
        END
        # The ENTER key is not picked up immediately after the result screen
        # is drawn, likely because the firmware is still redrawing it.
        Sleep    3s
        Press Enter
    END
    RETURN    ${out}

Handle FUM Screen
    ${out}=    Read From Terminal Until Regexp    (${TIANOCORE_STRING})|(${FUM_DIALOG_TOP})
    IF    '${FUM_DIALOG_TOP}' in $out
        ${fum_screen}=    Read From Terminal Until    ${FUM_DIALOG_BOTTOM}
        ${digit}=    Get Key To Press    ${fum_screen}
        Write Bare Into Terminal    ${digit}
        RETURN    ${TRUE}    NOT_SET
    ELSE
        Log    FUM screen did not appear    WARN
        # If FUM screen did not apper, we already have consumed
        # the TIANOCORE_STRING. So any keyword that attempts to boot an OS
        # after Handle FUM Screen will fail waiting for TIANOCORE_STRING again.
        # Thus we return the boot menu construction and the state of FUM screen,
        # so that we can pass the menu to OS booting keyword.
        IF    '${TIANOCORE_STRING}' in $out
            Press Boot Menu Key
            ${menu}=    Get Boot Menu Construction
            RETURN    ${FALSE}    ${menu}
        END
        RETURN    ${FALSE}    NOT_SET
    END

Get File Name Without Extension
    [Arguments]    ${file_path}
    ${path_components}=    Split String    ${file_path}    /
    ${base_name}=    Get From List    ${path_components}    -1
    ${name_parts}=    Split String From Right    ${base_name}    .    1
    ${result}=    Get From List    ${name_parts}    0
    RETURN    ${result}

File Should Be A Capsule
    [Documentation]    Fails unless ${path} is a UEFI capsule. A capsule
    ...    starts with an EFI_CAPSULE_HEADER, whose CapsuleImageSize (offset 24)
    ...    is the size of the whole file.
    [Arguments]    ${path}    ${name}
    OperatingSystem.File Should Exist    ${path}    ${name} does not point to a file: "${path}"
    ${rc}=    Run And Return Rc
    ...    test "$(od -An -tu4 -j24 -N4 '${path}' | tr -d ' ')" = "$(stat -c %s '${path}')"
    Should Be Equal As Integers    ${rc}    0
    ...    ${name} is not a UEFI capsule: "${path}". Pass the .cap file (a .cab is an fwupd cabinet that contains it).

Get Required File From Environment
    [Arguments]    ${name}
    ${path}=    Get Environment Variable    ${name}    default=${EMPTY}
    Should Not Be Empty    ${path}    The ${name} environment variable is not set.
    OperatingSystem.File Should Exist    ${path}    ${name} does not point to a file: "${path}"
    RETURN    ${path}

Ensure Capsule Files Are Present
    [Documentation]    Validates that all required firmware files exist before
    ...    anything is flashed, and prepares the derived test capsules.
    Variable Should Exist    ${FW_FILE}
    ...    fw_file parameter missing. The suite flashes it back at the end. Please add: -v fw_file:<firmware>.rom
    OperatingSystem.File Should Exist    ${FW_FILE}    FW_FILE does not point to a file: "${FW_FILE}"

    Variable Should Exist
    ...    ${CAPSULE_FW_FILE}
    ...    capsule_fw_file parameter missing. Please add: -v capsule_fw_file:<capsule_to_be_tested>.cap to the robot command line and try again.
    File Should Be A Capsule    ${CAPSULE_FW_FILE}    CAPSULE_FW_FILE

    ${rc0}=    Get Required File From Environment    CAPSULE_UPDATE_RC0_FW_FILE
    VAR    ${CAPSULE_UPDATE_RC0_FW_FILE}=    ${rc0}    scope=SUITE

    IF    ${CAPSULE_UPDATE_V2_SUPPORT}
        Ensure V2 Capsule Key Variables Are Set
    END

    IF    '${EC_CAPSULE_UPDATE_SUPPORT}' == '${TRUE}'
        ${ec_capsule}=    Get Required File From Environment    CAPSULE_UPDATE_EC_FW_FILE
        File Should Be A Capsule    ${ec_capsule}    CAPSULE_UPDATE_EC_FW_FILE
        VAR    ${CAPSULE_UPDATE_EC_FW_FILE}=    ${ec_capsule}    scope=SUITE
    ELSE
        VAR    ${CAPSULE_UPDATE_EC_FW_FILE}=    ${EMPTY}    scope=SUITE
    END

    Ensure Derived Capsule Files Are Present
    ...    ${CAPSULE_FW_FILE}
    ...    ${CAPSULE_UPDATE_RC0_FW_FILE}
    ...    ${CAPSULE_UPDATE_EC_FW_FILE}

Ensure V2 Capsule Key Variables Are Set
    [Documentation]    Detects whether the provided capsule uses testing or production keys and sets
    ...    suite variables accordingly. Optionally reads TEST_KEYS_* env variables when the main
    ...    capsule uses production keys, so the GUID test can still run.
    ...
    ...    For V2 capsules, several cases are handled to keep tests backwards-compatible:
    ...    The `CAPSULE_UPDATE_RC0_FW_FILE` is always assumed to be a test variant.
    ...    The `FW_FILE` and `CAPSULE_FW_FILE` can be test or production variants.
    ...    - Setup: CAPSULE_FW_FILE is used regardless of key type. It will be repacked with test keys for CUP002.
    ...    - Update test: Run CUP150 or CUP151 depending on whether `CAPSULE_FW_FILE` uses test or prod keys.
    ...    The base `CAPSULE_UPDATE_RC0_FW_FILE` is always a testing variant to simplify usage.
    ${rc}=    Run And Return Rc    ./scripts/capsules/verify_testing_keys.sh ${CAPSULE_FW_FILE}
    IF    ${rc} == 0
        Log
        ...    Detected testing keys in the $CAPSULE_FW_FILE (${CAPSULE_FW_FILE}).
        ...    level=WARN
        VAR    ${V2_CAP_HAS_TEST_KEYS}=    ${TRUE}    scope=SUITE
    END
    ${test_rc0}=    Get Environment Variable    name=CAPSULE_UPDATE_RC0_HAS_TEST_KEYS    default=${EMPTY}
    IF    $test_rc0 == '${EMPTY}'
        VAR    ${msg}=    Assuming CAPSULE_UPDATE_RC0_FW_FILE uses test keys.
        ...    The tests won't work properly if that's not the case.
        ...    Set the CAPSULE_UPDATE_RC0_HAS_TEST_KEYS env variable to silence this warning.
        ...    separator=\n
        Log    ${msg}
        ...    WARN
    END
    # TODO verify what keys does the firmware trust when that's possible.
    VAR    ${CAPSULE_UPDATE_RC0_HAS_TEST_KEYS}=    ${TRUE}    scope=SUITE

Ensure Derived Capsule Files Are Present
    [Documentation]    Ensures wrong_cert and invalid_guid capsule variants exist for the given capsule,
    ...    generating them via capsule_update_tests.sh if not already present.
    [Arguments]    ${capsule_for_decoding}    ${base_rom}    ${ec_capsule}=${EMPTY}
    ${file_name}=    Get File Name Without Extension    ${capsule_for_decoding}
    VAR    ${WRONG_KEYS_CAP}=    ./dl-cache/edk2/${file_name}_wrong_cert.cap    scope=SUITE
    VAR    ${INVALID_GUID_CAP}=    ./dl-cache/edk2/${file_name}_invalid_guid.cap    scope=SUITE
    VAR    ${hash_file}=    ./dl-cache/edk2/${file_name}.sha256

    ${wrong_keys_cached}=    Run Keyword And Return Status
    ...    OperatingSystem.File Should Exist    ${WRONG_KEYS_CAP}
    ${invalid_guid_cached}=    Run Keyword And Return Status
    ...    OperatingSystem.File Should Exist    ${INVALID_GUID_CAP}
    ${actual_hash}=    Run    sha256sum '${capsule_for_decoding}' | cut -d' ' -f1
    ${cached_hash}=    Run    cat '${hash_file}' 2>/dev/null
    IF    not ${wrong_keys_cached} or not ${invalid_guid_cached} or $cached_hash != $actual_hash
        ${rc}    ${out}=    Run And Return Rc And Output
        ...    ./scripts/capsules/capsule_update_tests.sh '${capsule_for_decoding}'
        Should Be Equal As Integers    ${rc}    0
        ...    Failed to generate the wrong-key and wrong-GUID capsules from ${capsule_for_decoding}:\n${out}
        OperatingSystem.File Should Exist    ${WRONG_KEYS_CAP}
        OperatingSystem.File Should Exist    ${INVALID_GUID_CAP}
        OperatingSystem.Create File    ${hash_file}    ${actual_hash}
    END

    IF    '${ec_capsule}' != '${EMPTY}'
        ${rc}    ${out}=    Run And Return Rc And Output
        ...    ./scripts/capsules/capsule_ec_version_patch.sh '${ec_capsule}' ${EC_PATCHED_VERSION}
        Should Be Equal As Integers    ${rc}    0
        ...    Failed to patch the EC version in ${ec_capsule}:\n${out}
        VAR    ${VER_PATCH_EC_CAP}=    ec_ver.cap    scope=SUITE
        File Should Be A Capsule    ${VER_PATCH_EC_CAP}    The patched EC capsule
    END

    IF    ${DASHARO_INTEL_ME_MENU_SUPPORT}
        VAR    ${CAPSULE_UPDATE_RC0_FW_FILE_ME_HAP}=    ${base_rom}_me_hap.rom    scope=SUITE
        ${rc}=    Run And Return Rc    cp -f ${base_rom} ${CAPSULE_UPDATE_RC0_FW_FILE_ME_HAP}
        Should Be Equal As Integers    ${rc}    0
        ...    Failed to copy base ROM: `cp ${base_rom} ${CAPSULE_UPDATE_RC0_FW_FILE_ME_HAP}`
        DCU Variable Set UEFI Option In File    ${CAPSULE_UPDATE_RC0_FW_FILE_ME_HAP}    MeMode    Disabled (HAP)

        VAR    ${CAPSULE_UPDATE_RC0_FW_FILE_ME_ENABLED}=    ${base_rom}_me_enabled.rom    scope=SUITE
        ${rc}=    Run And Return Rc    cp -f ${base_rom} ${CAPSULE_UPDATE_RC0_FW_FILE_ME_ENABLED}
        Should Be Equal As Integers    ${rc}    0
        ...    Failed to copy base ROM: `cp ${base_rom} ${CAPSULE_UPDATE_RC0_FW_FILE_ME_ENABLED}`
        DCU Variable Set UEFI Option In File    ${CAPSULE_UPDATE_RC0_FW_FILE_ME_ENABLED}    MeMode    Enabled
        VAR    ${BASE_FW_FILE}=    ${CAPSULE_UPDATE_RC0_FW_FILE_ME_HAP}    scope=SUITE
    ELSE
        VAR    ${BASE_FW_FILE}=    ${CAPSULE_UPDATE_RC0_FW_FILE}    scope=SUITE
    END

Ensure BtG Testing Capsule Is Present
    [Documentation]    CUP003 needs a capsule signed with a different BtG key.
    ...    Only fused platforms run it, and it is skipped if none is given.
    IF    not ${INTEL_CBNT_BOOTGUARD_FUSED}    RETURN
    ${btg_capsule}=    Get Variable Value    $BTG_CAPSULE_FW_FILE
    IF    $btg_capsule is None
        Log    The platform is fused, but BTG_CAPSULE_FW_FILE is not set. CUP003 will be skipped.    WARN
        RETURN
    END
    File Should Be A Capsule    ${BTG_CAPSULE_FW_FILE}    BTG_CAPSULE_FW_FILE

Display Preparation Instructions
    VAR    ${msg}=    To run tests you need to set a couple environment variables:
    ...    1. FW_FILE contains path to the `.rom` file of tested release.
    ...    ${T}It is flashed back when the suite ends.
    ...    2. CAPSULE_FW_FILE contains path to the `.cap` file with the same
    ...    ${T}firmware version as FW_FILE
    ...    3. CAPSULE_UPDATE_RC0_FW_FILE contains path to a `.rom` file with
    ...    ${T}either a lower RC version, or to the RC0 rom in case of first RC that
    ...    ${T}supports capsule updates
    ...    ${EMPTY}
    ...    If the DUT supports EC capsule updates you additionally need to set:
    ...    4. CAPSULE_UPDATE_EC_FW_FILE which contains path to the `.cap` file
    ...    ${T}with EC firmware.
    ...    ${EMPTY}
    ...    On Boot Guard fused platforms, CUP003 also needs BTG_CAPSULE_FW_FILE:
    ...    ${T}a `.cap` signed with a different Boot Guard key.
    ...    ${EMPTY}
    ...    To test V2 Capsules, there are two paths depending whether the production
    ...    firmware is available:
    ...    - opt. A) - only testing firmware
    ...    ${T} Use FW_FILE, CAPSULE_FW_FILE and CAPSULE_UPDATE_RC0_FW_FILE as before.
    ...    ${T} Set all to testing keys variants.
    ...    ${T} Tests that require production firmware will be skipped.
    ...    - opt. B) - providing both variants
    ...    ${T} 1. Set FW_FILE and CAPSULE_FW_FILE to the production variants.
    ...    ${T} 2. Set CAPSULE_UPDATE_RC0_FW_FILE to the testing variant.
    ...    This way all the tests can be run at the same time.
    ...    ${EMPTY}
    ...    Be careful if the tested device needs some additional setup menu changes
    ...    to the default setup menu options to work, e.g. enabling
    ...    Serial Redirection or Power After AC Loss. These UEFI options need
    ...    to be set in all the firmware files used for these tests prior to starting.
    ...    ${EMPTY}
    ...    separator=\r\n
    Log To Console    ******************************************************************************
    Log To Console    ${msg}
    Log To Console    ******************************************************************************

Prepare For Logo Persistence Test
    Log To Console    PREPARE: Logo Persistence Test
    # Cannot flash a custom logo binary to QEMU
    IF    '${MANUFACTURER}'=='QEMU'    RETURN

    ${name}=    Evaluate    '${BASE_FW_FILE}'.split("/")[-1]

    VAR    ${CUSTOM_LOGO_RC0_FW_FILE}=    dcu/custom_logo_${name}    scope=SUITE
    Run    cp ${BASE_FW_FILE} ${CUSTOM_LOGO_RC0_FW_FILE}
    DCU Logo Set In File    ${CUSTOM_LOGO_RC0_FW_FILE}    ${TEST_DATA_DIR}/dcu/logo.bmp

    VAR    ${BASE_FW_FILE_NO_LOGO}=    ${BASE_FW_FILE}    scope=SUITE
    VAR    ${BASE_FW_FILE}=    ${CUSTOM_LOGO_RC0_FW_FILE}    scope=SUITE

Flash Base Firmware
    [Documentation]    Flashes the firmware the capsule updates start from,
    ...    with ME disabled (HAP) where the platform has the ME menu. On DCU
    ...    platforms the DUT's ME mode is saved first, for the teardown.
    IF    ${DASHARO_INTEL_ME_MENU_SUPPORT} and '${OPTIONS_LIB}' == 'options-lib_dcu'
        Power On
        Boot System Or From Connected Disk    ${DEFAULT_BOOT_OS_ID}
        ${me_mode}=    Get UEFI Option    MeMode
        VAR    ${ORIGINAL_ME_MODE}=    ${me_mode}    scope=SUITE
    END
    # Set first: even a partial flash has to be undone by the teardown.
    VAR    ${BASE_FW_FLASHED}=    ${TRUE}    scope=SUITE
    Flash Firmware With ME Mode    ${BASE_FW_FILE}    Disabled (HAP)

Flash Firmware With ME Mode
    [Documentation]    Flashes ${fw_file} and makes sure ME runs in ${me_mode}.
    ...    The ROMs already carry MeMode, but on DCU platforms flashing restores
    ...    the DUT's own SMMSTORE (to keep the boot order), which overrides it.
    ...    There, MeMode is set on the DUT after flashing and then verified.
    [Arguments]    ${fw_file}    ${me_mode}
    Flash Firmware    ${fw_file}
    IF    not ${DASHARO_INTEL_ME_MENU_SUPPORT} or '${OPTIONS_LIB}' != 'options-lib_dcu'
        RETURN
    END
    Set UEFI Option    MeMode    ${me_mode}
    Boot System Or From Connected Disk    ${DEFAULT_BOOT_OS_ID}
    Login To Linux
    Switch To Root User
    ${actual}=    Check ME Out
    Log To Console    ME state after flashing: ${actual}
    IF    '${me_mode}' == 'Enabled'
        Should Be Equal    ${actual}    Enabled
        ...    ME should be enabled after flashing, but it is ${actual}.
    ELSE
        Should Start With    ${actual}    Disabled
        ...    ME should be disabled (${me_mode}) after flashing, but it is ${actual}.
    END

Restore Firmware
    [Documentation]    Teardown: flashes FW_FILE back and restores the ME mode
    ...    the DUT had before the suite.
    Flash Firmware    ${FW_FILE}
    IF    $ORIGINAL_ME_MODE is not None
        Set UEFI Option    MeMode    ${ORIGINAL_ME_MODE}
    END

Get System Values
    IF    ${TESTS_IN_UBUNTU_SUPPORT}
        Power On
        Boot And Login To OS    ${ENV_ID_UBUNTU}
        Switch To Root User
        Get Ubuntu System Values    ORIGINAL_SERIAL    ORIGINAL_UUID    ORIGINAL_LOGO_SHA256
    END
    IF    ${TESTS_IN_WINDOWS_SUPPORT}
        Power On
        Boot And Login To OS    ${ENV_ID_WINDOWS}
        Get Windows System Values    WIN_ORIGINAL_SERIAL    WIN_ORIGINAL_UUID
    END

Get Ubuntu System Values
    [Arguments]    ${var_serial}    ${var_uuid}    ${var_logo_sha256}
    ${serial}=    Get Firmware Serial Number
    VAR    ${${var_serial}}=    ${serial}    scope=SUITE

    ${uuid}=    Get Firmware UUID
    VAR    ${${var_uuid}}=    ${uuid}    scope=SUITE

    IF    ${CUSTOM_LOGO_SUPPORT} == ${TRUE}
        ${out}=    Execute Command In Terminal
        ...    sha256sum /sys/firmware/acpi/bgrt/image
        ${unplugged}=    Run Keyword And Return Status
        ...    Should Contain    ${out}    No such file
        IF    ${unplugged} == ${TRUE}
            Fail    Please make sure that a display device is connected to the DUT
        END
        VAR    ${${var_logo_sha256}}=    ${out}    scope=SUITE
    END

Get Windows System Values
    [Arguments]    ${var_serial}    ${var_uuid}
    ${serial}=    Get Firmware Serial Number (Windows)
    VAR    ${${var_serial}}=    ${serial}    scope=SUITE

    ${uuid}=    Get Firmware UUID (Windows)
    VAR    ${${var_uuid}}=    ${uuid}    scope=SUITE

Upload Required Files
    [Documentation]    Copies the helper and all test capsules to
    ...    ${DUT_CAPSULE_DIR}. BPS006 installs what the helper needs.
    Power On
    Boot And Login To OS    ${DEFAULT_BOOT_OS_ID}
    Switch To Root User
    # The previous, UEFI Shell based version of this suite left a
    # startup.nsh on the ESP that would run capsule updates whenever a UEFI
    # Shell boots.
    Execute Command In Terminal
    ...    rm -rf /boot/efi/capsule_testing /boot/efi/startup.nsh /boot/efi/CapsuleApp.efi
    Execute Command In Terminal    rm -rf ${DUT_CAPSULE_DIR} && mkdir -p ${DUT_CAPSULE_DIR}

    Send File To DUT    dasharo-stability/capsule-update-files/capsule-helper.py    ${CAPSULE_HELPER}
    Send File To DUT    ${CAPSULE_FW_FILE}    ${DUT_CAPSULE_DIR}/valid_capsule.cap
    Send File To DUT    ${WRONG_KEYS_CAP}    ${DUT_CAPSULE_DIR}/wrong_cert.cap
    Send File To DUT    ${INVALID_GUID_CAP}    ${DUT_CAPSULE_DIR}/invalid_guid.cap
    ${btg_capsule}=    Get Variable Value    $BTG_CAPSULE_FW_FILE
    IF    ${INTEL_CBNT_BOOTGUARD_FUSED} and $btg_capsule is not None
        Send File To DUT    ${BTG_CAPSULE_FW_FILE}    ${DUT_CAPSULE_DIR}/invalid_btg_signature.cap
    END
    IF    '${EC_CAPSULE_UPDATE_SUPPORT}' == '${TRUE}'
        # EC capsule with a patched version, so the update is visible
        Send File To DUT    ${VER_PATCH_EC_CAP}    ${DUT_CAPSULE_DIR}/ec_capsule.cap
        # Original EC capsule, applied by the teardown
        Send File To DUT    ${CAPSULE_UPDATE_EC_FW_FILE}    ${DUT_CAPSULE_DIR}/ec_capsule_unpatched.cap
    END

Prepare For ROMHOLE Persistence Test
    [Documentation]    This is a part which works only on MSI platforms.
    Log To Console    PREPARE: ROMHOLE Persistence Test

    IF    ${ROMHOLE_SUPPORT} == ${TRUE}
        Run    dd if=dasharo-stability/capsule-update-files/romhole of=dcu/coreboot.rom seek=24903680 bs=1 conv=notrunc
    ELSE
        Log To Console    ${T}ROMHOLE not supported - skipping
    END

Get Firmware UUID (Windows)
    ${uuid}=    Execute Command In Terminal    Get-CimInstance Win32_ComputerSystemProduct | Select-Object UUID
    @{uuid}=    Split To Lines    ${uuid}
    VAR    ${var}=    ${uuid}[-1]
    ${var}=    Strip String    ${var}
    ${var}=    Convert To Lower Case    ${var}
    RETURN    ${var}

Get Firmware Serial Number (Windows)
    ${serial}=    Execute Command In Terminal    Get-CimInstance Win32_BIOS | Select-Object SerialNumber
    @{serial}=    Split To Lines    ${serial}
    VAR    ${var}=    ${serial}[-1]
    ${var}=    Strip String    ${var}
    RETURN    ${var}

Manual UI Verification Prompt
    [Arguments]    @{messages}    ${prepare}=${False}
    VAR    @{msg}=    @{EMPTY}
    IF    ${prepare}    Append To List    ${msg}    @{MANUAL_UX_PREP_MESSAGE}

    FOR    ${message}    IN    @{messages}
        Append To List    ${msg}    @{message}
    END
    VAR    ${msg}=    @{msg}    separator=\n
    IF    ${prepare}
        Run Keyword And Ignore Error    Execute Manual Step    ${msg}
    ELSE
        Execute Manual Step    ${msg}
    END

Resign Vboot Firmware With Temporary Keys
    [Arguments]    ${in_fw_image}

    # ${VERIFIED_BOOT_SUPPORT} doesn't guarantee that vboot is enabled in the
    # current build, so check for it.
    ${rc}=    Run And Return Rc    cbfstool ${in_fw_image} layout | grep "'VBLOCK_A'"
    IF    ${rc} != 0    RETURN

    ${have_tools}=    Run Keyword And Return Status
    ...    OperatingSystem.Directory Should Not Be Empty    ./dl-cache/dasharo-tools
    IF    not ${have_tools}
        Run    git clone https://github.com/Dasharo/dasharo-tools.git ./dl-cache/dasharo-tools
    END

    VAR    ${base_dir}=    dl-cache/vboot
    VAR    ${keys_dir}=    ${base_dir}/keys
    ${have_keys}=    Run Keyword And Return Status
    ...    OperatingSystem.Directory Should Not Be Empty    ${keys_dir}
    IF    not ${have_keys}
        Run    rm -rf ${keys_dir}
        Run    mkdir -p ${base_dir}
        ${out_genkey}=    Run    ./dl-cache/dasharo-tools/vboot/generate_keys ${keys_dir}
        Run    chmod -R a+rwX ${base_dir}
        Should Contain    ${out_genkey}    The Verified Boot keys were generated into following directory
    END

    # Copying source file to get the output file at a path which is writable
    # from within a container (no handling of user credentials).
    Run    cp ${in_fw_image} ${base_dir}/fw.rom
    ${out_resign}=    Run    ./dl-cache/dasharo-tools/vboot/resign ${base_dir}/fw.rom ${keys_dir}
    Run    rm ${base_dir}/fw.rom

    VAR    ${tmp_fw_image}=    ${base_dir}/fw_resigned.rom
    Should Contain    ${out_resign}    successfully saved new image to
    Should Contain    ${out_resign}    ${tmp_fw_image}
    ${size_original}=    OperatingSystem.Get File Size    ${in_fw_image}
    ${size_resigned}=    OperatingSystem.Get File Size    ${tmp_fw_image}
    Should Be Equal As Integers
    ...    ${size_original}
    ...    ${size_resigned}
    ...    msg=Size of resigned firmware is incorrect. Resigning failed.

    Run    mv ${tmp_fw_image} ${in_fw_image}

Update EC By Capsule
    [Documentation]    Updates the EC with ${capsule} (a file name in
    ...    ${DUT_CAPSULE_DIR}) on its own and returns the EC version afterwards.
    ...    Fails if the firmware rejected the capsule.
    [Arguments]    ${capsule}
    Power On
    Boot System Or From Connected Disk    ${DEFAULT_BOOT_OS_ID}
    Login To Linux With Root Privileges
    Get EC Version Linux    Before EC update
    Stage Capsules And Reboot    ${capsule}

    Boot System Or From Connected Disk    ${DEFAULT_BOOT_OS_ID}
    Login To Linux With Root Privileges
    ${results}=    Get Capsule Results
    Capsule Results Should Be Successful    ${results}
    ${ec_version}=    Get EC Version Linux    After EC update
    RETURN    ${ec_version}

Update To Original EC By Capsule
    [Documentation]    Restores the original EC firmware with a capsule update,
    ...    if the DUT still runs the EC firmware patched by CUP150.
    Power On
    Boot System Or From Connected Disk    ${DEFAULT_BOOT_OS_ID}
    Login To Linux With Root Privileges
    ${ec_version}=    Get EC Version Linux    Before EC restore
    IF    '${EC_PATCHED_VERSION}' not in $ec_version
        Log    The EC does not run the patched test firmware, nothing to restore.
        RETURN
    END
    ${restored_ec_version}=    Update EC By Capsule    ec_capsule_unpatched.cap
    Should Not Contain    ${restored_ec_version}    ${EC_PATCHED_VERSION}
    ...    The original EC firmware was not restored.
