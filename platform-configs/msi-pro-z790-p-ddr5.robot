*** Settings ***
Resource    include/msi-13600k.robot
Resource    include/msi-z690-z790-common.robot


*** Variables ***
${FW_VERSION}=                          v0.9.5-rc2
${DMIDECODE_SERIAL_NUMBER}=             N/A
${DMIDECODE_FIRMWARE_VERSION}=          Dasharo (coreboot+UEFI) ${FW_VERSION}
${DMIDECODE_PRODUCT_NAME}=              MS-7E06
${DMIDECODE_RELEASE_DATE}=              05/30/2026

${WIFI_CARD}=                           Intel(R) Wi-Fi 6E AX211 160MHz
${WIFI_CARD_UBUNTU}=                    Intel Corporation 700 Series Chipset CNVi WiFi
${EXPECTED_FW_SHA256}=                  ea8bafa11b93902cab3a9803fac37468343870fe7637aeb3ff0024eff5c1945b

${TPM_MULTIPLE_BANK_SUPPORT}=           ${FALSE}

${WIRELESS_CARD_SUPPORT}=               ${TRUE}
${WIRELESS_CARD_WIFI_SUPPORT}=          ${TRUE}
${WIRELESS_CARD_BLUETOOTH_SUPPORT}=     ${TRUE}
# DTS E2E variables
${DTS_TEST_BOARD_MODEL}=                PRO Z790-P WIFI (MS-7E06)
@{DTS_TEST_DEFAULT_RELEASES}=           DPP
&{DTS_TEST_VERSIONS}=
...                                     &{DTS_TEST_VERSIONS_BASE}
...                                     UEFI->Heads Transition=Dasharo (coreboot+UEFI) 0.9.4
...                                     UEFI Update=Dasharo (coreboot+UEFI) 0.9.3
&{DTS_TEST_EXPORTS}=
...                                     &{DTS_TEST_BASE_EXPORTS}
...                                     TEST_BOARD_HAS_BOOTSPLASH=false
...                                     TEST_VBOOT_KEYS=true
...                                     TEST_ME_HAP_DISABLED=true
...                                     TEST_SOUND_CARD_PRESENT=false
...                                     TEST_BOARD_HAS_GBE_REGION=false
...                                     TEST_INTEL_IS_FUSED=true
...                                     TEST_HCI_PRESENT=true
...                                     TEST_BOARD_FD_REGION_RW=false
...                                     TEST_BOARD_ME_REGION_RW=false
# robocop: off=LEN08
&{DTS_TEST_EXPORTS_PER_WORKFLOW}=
...                                     &{DTS_TEST_EXPORTS_PER_WORKFLOW_BASE}
...                                     UEFI Update=&{{ {"TEST_IS_COREBOOT": "true", "TEST_FMAP_REGIONS": "BOOTSPLASH", "TEST_HCI_PRESENT": "false", "TEST_BOARD_FD_REGION_RW": "true", "TEST_BOARD_ME_REGION_RW": "true", "TEST_ME_OP_MODE": "2"} }}
# robocop: off=LEN08
...                                     UEFI->Heads Transition=&{{ {"TEST_IS_COREBOOT": "true", "TEST_FMAP_REGIONS": "BOOTSPLASH", "TEST_HCI_PRESENT": "false", "TEST_BOARD_FD_REGION_RW": "true", "TEST_BOARD_ME_REGION_RW": "true", "TEST_ROMHOLE_MIGRATION_FROM": "flashmap", "TEST_ROMHOLE_MIGRATION_TO": "cbfs"} }}
# robocop: on=LEN08
...                                     Initial Deployment=&{{ {"TEST_HCI_PRESENT": "true", "TEST_FMAP_REGIONS": "", "TEST_ROMHOLE_MIGRATION_FROM": "flashmap", "TEST_ROMHOLE_MIGRATION_TO": "flashmap"} }}

@{DTS_TEST_WORKFLOW_PROFILES}=
...                                     ${{ ("UEFI->Heads Transition", "DPP") }}
...                                     ${{ ("UEFI Update", "DPP") }}
...                                     ${{ ("Initial Deployment", "DPP") }}

${PLATFORM_RAM_SPEED}=                  4000
${PLATFORM_RAM_SIZE}=                   32768
