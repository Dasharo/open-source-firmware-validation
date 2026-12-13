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
Suite Setup         Run Keywords
...                     Prepare Test Suite
...                     AND
...                     Skip If    not ${IPXE_BOOT_SUPPORT}    iPXE Network Boot not supported
...                     AND
...                     Run Keyword If    ${DASHARO_NETWORKING_MENU_SUPPORT}
...                     Make Sure That Network Boot Is Enabled
Suite Teardown      Run Keyword
...                     Log Out And Close Connection

Default Tags        automated


*** Test Cases ***
PXE001.101 Dasharo Network Boot is available (EDK2 UEFI)
    [Documentation]    This test aims to verify, that the iPXE Network boot
    ...    is bootable in the boot menu and whether, after selecting this boot
    ...    option, Dasharo Network Boot Menu is displayed.
    Skip If    not ${TESTS_IN_FIRMWARE_SUPPORT}    PXE001.101 not supported
    Power On
    ${boot_menu}=    Enter Boot Menu Tianocore And Return Construction
    Enter Submenu From Snapshot    ${boot_menu}    ${IPXE_BOOT_ENTRY}
    ${out}=    Read From Terminal Until    ${EDK2_IPXE_CHECKPOINT}
    Should Contain    ${out}    Dasharo Network Boot Menu

PXE002.101 Dasharo network boot menu boot options order is correct (EDK2 UEFI)
    [Documentation]    This test aims to verify that Dasharo Network Boot Menu
    ...    contains all of the needed options which are in the correct order.
    Skip If    not ${TESTS_IN_FIRMWARE_SUPPORT}    PXE002.101 not supported
    Power On
    ${boot_menu}=    Enter Boot Menu Tianocore And Return Construction
    Enter Submenu From Snapshot    ${boot_menu}    ${IPXE_BOOT_ENTRY}
    ${ipxe_menu}=    Get IPXE Boot Menu Construction
    Should Contain    ${ipxe_menu}[0]    Autoboot (DHCP)
    Should Contain    ${ipxe_menu}[1]    Dasharo Tools Suite
    Should Not Contain    ${ipxe_menu}[1]    Nightly
    IF    ${IPXE_NIGHTLY_DTS_SUPPORT}
        Should Contain    ${ipxe_menu}[2]    Dasharo Tools Suite (Nightly)
        Should Contain    ${ipxe_menu}[3]    OS installation (netboot.xyz official server)
        Should Contain    ${ipxe_menu}[4]    iPXE Shell
    ELSE
        Should Contain    ${ipxe_menu}[2]    OS installation (netboot.xyz official server)
        Should Contain    ${ipxe_menu}[3]    iPXE Shell
    END

PXE003.101 Autoboot option is available and works correctly (EDK2 UEFI)
    [Documentation]    This test aims to verify that the Autoboot option in
    ...    Dasharo Network Boot Menu works correctly.
    Skip If    not ${TESTS_IN_FIRMWARE_SUPPORT}    PXE003.101 not supported
    Power On
    ${boot_menu}=    Enter Boot Menu Tianocore And Return Construction
    Enter Submenu From Snapshot    ${boot_menu}    ${IPXE_BOOT_ENTRY}
    ${ipxe_menu}=    Get IPXE Boot Menu Construction
    Enter Submenu From Snapshot    ${ipxe_menu}    Autoboot (DHCP)
    ${out}=    Read From Terminal Until    ${IPXE_BOOT_ENTRY}
    Should Contain    ${out}    Please select boot device

PXE004.101 DTS option is available and works correctly (EDK2 UEFI)
    [Documentation]    This test aims to verify that the Dasharo Tools Suite
    ...    option in Dasharo Network Boot Menu allows booting into DTS.
    [Tags]    automated    minimal-regression
    Skip If    not ${TESTS_IN_FIRMWARE_SUPPORT}    PXE004.101 not supported
    Power On
    ${boot_menu}=    Enter Boot Menu Tianocore And Return Construction
    Enter Submenu From Snapshot    ${boot_menu}    ${IPXE_BOOT_ENTRY}
    ${ipxe_menu}=    Get IPXE Boot Menu Construction
    Enter Submenu From Snapshot    ${ipxe_menu}    Dasharo Tools Suite
    Set DUT Response Timeout    5m
    ${out}=    Read From Terminal Until    Enter an option
    Should Contain    ${out}    Dasharo HCL report
    Should Contain    ${out}    Load your DPP keys
    Should Contain    ${out}    launch SSH server
    Should Contain    ${out}    enter shell
    Should Contain    ${out}    poweroff
    Should Contain    ${out}    reboot

PXE005.101 OS installation option is available and works correctly (EDK2 UEFI)
    [Documentation]    This test aims to verify that the OS installation option
    ...    in Dasharo Network Boot Menu allows booting into netboot.xyz server.
    Skip If    not ${TESTS_IN_FIRMWARE_SUPPORT}    PXE005.101 not supported
    Power On
    ${boot_menu}=    Enter Boot Menu Tianocore And Return Construction
    Enter Submenu From Snapshot    ${boot_menu}    ${IPXE_BOOT_ENTRY}
    ${ipxe_menu}=    Get IPXE Boot Menu Construction
    Enter Submenu From Snapshot    ${ipxe_menu}    OS installation
    ${out}=    Read From Terminal Until    netboot.xyz [ enabled: true ]
    Should Contain    ${out}    netboot.xyz
    Should Contain    ${out}    Distributions:
    Should Contain    ${out}    Linux Network Installs
    Should Contain    ${out}    Live CDs
    Should Contain    ${out}    Windows
    Should Contain    ${out}    Tools:

PXE006.101 iPXE shell option is available and works correctly (EDK2 UEFI)
    [Documentation]    This test aims to verify that the iPXE Shell option in
    ...    Dasharo Network Boot Menu works correctly.
    Skip If    not ${TESTS_IN_FIRMWARE_SUPPORT}    PXE006.101 not supported
    Power On
    ${boot_menu}=    Enter Boot Menu Tianocore And Return Construction
    Enter Submenu From Snapshot    ${boot_menu}    ${IPXE_BOOT_ENTRY}
    ${ipxe_menu}=    Get IPXE Boot Menu Construction
    Enter Submenu From Snapshot    ${ipxe_menu}    iPXE Shell
    Read From Terminal Until    iPXE>

PXE007.101 Dasharo Network Boot over https not http (EDK2 UEFI)
    [Documentation]    This test aims to verify, if the boot takes place via
    ...    https:// and not via http://.
    Skip If    not ${IPXE_BOOT_SUPPORT}    PXE007.101 not supported
    Skip If    not ${TESTS_IN_FIRMWARE_SUPPORT}    PXE007.101 not supported
    Power On
    ${boot_menu}=    Enter Boot Menu Tianocore And Return Construction
    Enter Submenu From Snapshot    ${boot_menu}    ${IPXE_BOOT_ENTRY}
    ${ipxe_menu}=    Get IPXE Boot Menu Construction
    Enter Submenu From Snapshot    ${ipxe_menu}    Dasharo Tools Suite
    ${out}=    Read From Terminal Until    Enter an option
    Log    ${out}
    Should Contain    ${out}    https://
    Should Not Contain    ${out}    http://

PXE008.101 Firmware Update Mode (EDK2 UEFI)
    [Documentation]    Check whether Firmware Update Mode boots DTS automatically and begins checking for firmware updates.
    [Tags]    semiauto
    Skip If    not ${TESTS_IN_FIRMWARE_SUPPORT}    PXE008.101 not supported
    Execute Manual Step    [1/8] Power on the DUT.
    Execute Manual Step    [2/8] Ensure network cable is connected to the DUT.
    Execute Manual Step    [3/8] Hold the SETUP_MENU_KEY to enter the UEFI Boot Menu.
    Execute Manual Step    [4/8] Select the Dasharo System Features option using the arrow keys and press Enter.
    Execute Manual Step    [5/8] Select the Dasharo Security Options option using the arrow keys and press Enter.
    Execute Manual Step    [6/8] Select the Firmware Update Mode option using the arrow keys and press Enter.
    Execute Manual Step    [7/8] Press Enter when prompted. The DUT will reboot at this point.
    Execute Manual Step    [8/8] Press the requested number on the keyboard when prompted.
    Execute Manual Step
    ...    [Expected result] DTS is booted automatically when Firmware Update Mode is entered. DTS automatically begins to check for a firmware update.

PXE009.101 DTS Nightly option is available and works correctly (EDK2 UEFI)
    [Documentation]    This test aims to verify that the Dasharo Tools Suite
    ...    (Nightly) option in Dasharo Network Boot Menu allows booting into
    ...    the nightly DTS build, which is built from the develop branch.
    Skip If    not ${TESTS_IN_FIRMWARE_SUPPORT}    PXE009.101 not supported
    Skip If    not ${IPXE_NIGHTLY_DTS_SUPPORT}    PXE009.101 not supported
    Power On
    ${boot_menu}=    Enter Boot Menu Tianocore And Return Construction
    Enter Submenu From Snapshot    ${boot_menu}    ${IPXE_BOOT_ENTRY}
    ${ipxe_menu}=    Get IPXE Boot Menu Construction
    Enter Submenu From Snapshot    ${ipxe_menu}    Dasharo Tools Suite (Nightly)
    Set DUT Response Timeout    5m
    ${out}=    Read From Terminal Until    Enter an option
    Should Contain    ${out}    Dasharo HCL report
    Should Contain    ${out}    Load your DPP keys
    Should Contain    ${out}    launch SSH server
    Should Contain    ${out}    enter shell
    Should Contain    ${out}    poweroff
    Should Contain    ${out}    reboot
