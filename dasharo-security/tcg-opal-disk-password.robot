*** Settings ***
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
Resource            ../keys.robot

# TODO:
# - document which setup/teardown keywords to use and what are they doing
# - go threough them and make sure they are doing what the name suggest (not
# exactly the case right now)
Suite Setup         Run Keyword
...                     Prepare Test Suite
Suite Teardown      Run Keyword
...                     Log Out And Close Connection

Default Tags        automated


*** Test Cases ***
DMP001.101 TCG OPAL disk password set and check (EDK2 UEFI)
    [Documentation]    This test doesn't have documentation
    VAR    @{password}=    1    2    3
    VAR    ${DISK_PASSWORD_SET}=    ${FALSE}    scope=TEST
    Skip If    not ${TESTS_IN_FIRMWARE_SUPPORT}    DMP001.101 not supported
    Skip If    not ${TCG_OPAL_DISK_PASSWORD_SUPPORT}    DMP001.101 not supported
    Power On
    ${setup_menu}=    Enter Setup Menu Tianocore And Return Construction
    ${device_mgr_menu}=    Enter Submenu From Snapshot And Return Construction
    ...    ${setup_menu}
    ...    Device Manager
    ${tcg_drive_menu}=    Enter Submenu From Snapshot And Return Construction
    ...    ${device_mgr_menu}
    ...    TCG Drive Management
    # test assumes that only the first disk is bootable or there is only
    # one disk
    ${has_connected_disks}=    Run Keyword And Return Status
    ...    Should Not Contain    ${tcg_drive_menu}    No disks connected to system
    IF    not ${has_connected_disks}
        Fail    Cannot test disk password feature, no supported disk connected to the system
    END
    Press Key N Times    1    ${ENTER}
    Log    Enable Feature
    Press Key N Times And Enter    2    ${ARROW_DOWN}
    Save Changes And Reset
    Type In New Disk Password    ${password}
    VAR    ${DISK_PASSWORD_SET}=    ${TRUE}    scope=TEST
    ${setup_menu}=    Enter Setup Menu Tianocore And Return Construction
    Enter Submenu From Snapshot    ${setup_menu}    Reset
    Log    Test if disk password works
    Type In Disk Password    ${password}
    Remove Disk Password    ${password}
    [Teardown]    Remove Disk Password If Test Failed    ${password}


*** Keywords ***
Remove Disk Password If Test Failed
    [Documentation]    If the test failed after the disk password was set,
    ...    unlock the disk and remove the password. Otherwise the disk stays
    ...    locked and every following test hangs on the Unlock prompt.
    [Arguments]    ${keys_password}
    IF    '${TEST_STATUS}' == 'PASS' or not ${DISK_PASSWORD_SET}    RETURN
    Power On
    Type In Disk Password    ${keys_password}
    Remove Disk Password    ${keys_password}
