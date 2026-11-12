*** Settings ***
Library             Collections
Library             DateTime
Library             OperatingSystem
Library             Process
Library             String
Library             ConsoleDialogs
Library             TelnetLibrary    timeout=20 seconds    connection_timeout=120 seconds
Library             SSHLibrary    timeout=90 seconds
Library             RequestsLibrary
Library             CSVLibrary
Library             ../lib/fan_curve_tool/FanCurveTool.py
Library             ../lib/images.py
# TODO: maybe have a single file to include if we need to include the same
# stuff in all test cases
Resource            ../variables.robot
Resource            ../keywords.robot
Resource            ../keys.robot
Resource            ../lib/sensors/sensors.robot
Resource            ../lib/performance/cpu.robot

Suite Setup         Run Keywords
...                     Prepare Test Suite
...                     AND    Gather All Enabled Fan Profiles    ${ENV_ID_UBUNTU}
Suite Teardown      Run Keywords
...                     Fan Measure Stop Stress
...                     AND
...                     Log Out And Close Connection

Default Tags        semiauto


*** Variables ***
# Max speed is 128 instead of 100 due to a bug in current version of lm-sensors.
# Fixed on master branch
${PWM_FAN_SYS_PATH}=        /sys/devices/platform/DSHR0001\\:00/hwmon
${PWM_FAN_MAX_SPEED}=       128
${PWM_FAN_MID_SPEED}=       64
${PWM_FAN_MIN_SPEED}=       0


*** Test Cases ***
CFC007.101 Custom fan curve option present (EDK2 UEFI)
    [Documentation]    Checks if the Custom option for the Fan profile is present
    ...    in the setup menu.
    Skip If    not ${CUSTOM_FAN_CURVE_CUSTOM_MODE_SUPPORT}    CFC007.101 not supported
    Execute Manual Step    [1/2] Enter Setup Menu -> Dasharo System Features -> Power Management Options
    Execute Manual Step    [2/2] Set the Fan profile to "Custom" (Fail if option not present)

CFC008.101 Custom fan curve input validation (EDK2 UEFI)
    [Documentation]    Checks if the custom fan curve settings in the setup menu
    ...    correctly validate the data inputs.
    Skip If    not ${CUSTOM_FAN_CURVE_CUSTOM_MODE_SUPPORT}    CFC008.101 not supported
    Execute Manual Step    [1/7] Enter Setup Menu -> Dasharo System Features -> Power Management Options
    Execute Manual Step    [2/7] Set the Fan profile to "Custom" (Fail if option not present)
    Execute Manual Step    [3/7] Enter Custom fan curve menu
    Execute Manual Step    [3/7] Try to enter negative number for Point 1 fan duty. Should be blocked.
    Execute Manual Step    [4/7] Try to enter 110 for Point 1 fan duty. Should be blocked.    default_error
    Execute Manual Step    [5/7] Try to enter xyz for Point 1 fan duty. Should be blocked.    default_error
    Execute Manual Step
    ...    [6/7] Try to enter 100 for Point 1 fan duty and hit F10 to save settings (Should display error).

CFC009.101 Custom fan curve custom curve measure (EDK2 UEFI)
    [Documentation]    Checks if the custom fan curve set in the setup menu applies
    ...    correctly.
    Skip If    not ${CUSTOM_FAN_CURVE_CUSTOM_MODE_SUPPORT}    CFC009.101 not supported
    Skip If    not ${TESTS_IN_UBUNTU_SUPPORT}    CFC009.101 not supported
    Skip If    '${ENV_ID_UBUNTU}' not in ${TESTED_LINUX_DISTROS}    CFC009.101 not supported

    # Setting flat curve of 0%${PWM_FAN_MIN_SPEED}
    Execute Manual Step    [1/13] Enter Setup Menu -> Dasharo System Features -> Power Management Options
    Execute Manual Step    [2/13] Set the Fan profile to "Custom" (Fail if option not present)
    Execute Manual Step    [3/13] Enter Custom fan curve menu
    Execute Manual Step    [4/13] Set FAN DUTY for each step to 0
    Execute Manual Step    [5/13] Save and reset
    Power On
    Boot And Login To OS    ${ENV_ID_UBUNTU}
    Switch To Root User
    Get PWM Fan Hwmon Number
    ${fan_count}=    Get PWM Fan Count
    FOR    ${fan_number}    IN RANGE    1    ${fan_count}+1    1
        ${pwm_read}=    Wait For PWM Fan Speed    ${PWM_FAN_MIN_SPEED}    ${fan_number}
        Should Be Equal    ${PWM_FAN_MIN_SPEED}    ${pwm_read}
        ...    msg=Wrong percentage reported by sensors on pwm${fan_number}.
    END
    Write Into Terminal    reboot

    # Setting flat curve of 100%
    Execute Manual Step    [6/13] Enter Setup Menu -> Dasharo System Features -> Power Management Options
    Execute Manual Step    [7/13] Set the Fan profile to "Custom" (Fail if option not present)
    Execute Manual Step    [8/13] Enter Custom fan curve menu
    Execute Manual Step    [9/13] Set FAN DUTY for each step to 100
    Execute Manual Step    [10/13] Save and reset
    Power On
    Boot And Login To OS    ${ENV_ID_UBUNTU}
    Switch To Root User
    Get PWM Fan Hwmon Number
    ${fan_count}=    Get PWM Fan Count
    FOR    ${fan_number}    IN RANGE    1    ${fan_count}+1    1
        ${pwm_read}=    Wait For PWM Fan Speed    ${PWM_FAN_MAX_SPEED}    ${fan_number}
        Should Be Equal    ${PWM_FAN_MAX_SPEED}    ${pwm_read}
        ...    msg=Wrong percentage reported by sensors on pwm${fan_number}.
    END
    Write Into Terminal    reboot

    # Reset to defaults
    Execute Manual Step    [11/13] Enter Setup Menu
    Execute Manual Step    [12/13] Reset to defaults
    Execute Manual Step    [13/13] Save and reset

CFC001.201 Custom fan curve silent profile measure (Ubuntu)
    [Documentation]    Show the overlay plot of all gathered fan profiles and
    ...    ask the tester whether the Silent curve is correct relative to the
    ...    others (e.g. monotonic in temperature, below Performance, above Off).
    Skip If    not ${CUSTOM_FAN_CURVE_SILENT_MODE_SUPPORT}    CFC001.201 not supported
    Skip If    not ${TESTS_IN_UBUNTU_SUPPORT}    CFC001.201 not supported
    Show Fan Curve Overlay And Confirm
    ...    Silent: PASS if Silent is monotonic in temperature and lies between Off (lower) and Performance (higher) at matched temperatures.

CFC002.201 Custom fan curve performance profile measure (Ubuntu)
    [Documentation]    Show the overlay plot of all gathered fan profiles and
    ...    ask the tester whether the Performance curve is correct relative to
    ...    the others (faster than Silent at matched temperatures).
    Skip If    not ${CUSTOM_FAN_CURVE_PERFORMANCE_MODE_SUPPORT}    CFC002.201 not supported
    Skip If    not ${TESTS_IN_UBUNTU_SUPPORT}    CFC002.201 not supported
    Show Fan Curve Overlay And Confirm
    ...    Performance: PASS if Performance spins faster than Silent at matched temperatures across the reachable range.

CFC003.201 Custom fan curve OFF profile measure (Ubuntu)
    [Documentation]    Show the overlay plot of all gathered fan profiles and
    ...    ask the tester whether the Fans Off curve is correct (fan stays at
    ...    baseline RPM across the reachable temperature range).
    Skip If    not ${CUSTOM_FAN_CURVE_OFF_MODE_SUPPORT}    CFC003.201 not supported
    Skip If    not ${TESTS_IN_UBUNTU_SUPPORT}    CFC003.201 not supported
    Show Fan Curve Overlay And Confirm
    ...    Off: PASS if fan stays at baseline RPM across the reachable temperature range and below Silent.

CFC004.201 Custom fan curve Manual mode measure (Ubuntu)
    [Documentation]    Checks if the manual mode fan speeds set in the OS apply
    ...    correctly.
    [Tags]    automated
    Skip If    not ${CUSTOM_FAN_CURVE_CUSTOM_MODE_SUPPORT}    CFC004.201 not supported
    Skip If    not ${TESTS_IN_UBUNTU_SUPPORT}    CFC004.201 not supported
    Skip If    '${ENV_ID_UBUNTU}' not in ${TESTED_LINUX_DISTROS}    CFC004.201 not supported
    Power On
    Boot And Login To OS    ${ENV_ID_UBUNTU}
    Switch To Root User
    Get PWM Fan Hwmon Number
    ${fan_count}=    Get PWM Fan Count
    FOR    ${fan_number}    IN RANGE    1    ${fan_count}+1    1
        Set Fan Control Mode    1    ${fan_number}

        # Set all fans to 100%
        Set PWM Fan Speed    255    ${fan_number}
        Sleep    2s
        ${pwm_read}=    Wait For PWM Fan Speed
        ...    ${PWM_FAN_MAX_SPEED}    ${fan_number}    timeout=10s
        Should Be Equal
        ...    ${PWM_FAN_MAX_SPEED}
        ...    ${pwm_read}
        ...    msg=Wrong percentage reported by sensors on pwm${fan_number}.

        # Set all fans to 0%
        Set PWM Fan Speed    0    ${fan_number}
        Sleep    2s
        ${pwm_read}=    Wait For PWM Fan Speed
        ...    ${PWM_FAN_MIN_SPEED}    ${fan_number}    timeout=10s
        Should Be Equal
        ...    ${PWM_FAN_MIN_SPEED}
        ...    ${pwm_read}
        ...    msg=Wrong percentage reported by sensors on pwm${fan_number}.

        # Revert to automatic mode
        Set Fan Control Mode    2    ${fan_number}
    END

CFC005.201 Custom fan curve Automatic mode ignores writes (Ubuntu)
    [Documentation]    Checks if the custom fan curve settings in the os
    ...    correctly validate the data inputs.
    [Tags]    automated
    Skip If    not ${CUSTOM_FAN_CURVE_CUSTOM_MODE_SUPPORT}    CFC005.201 not supported
    Skip If    not ${TESTS_IN_UBUNTU_SUPPORT}    CFC005.201 not supported
    Skip If    '${ENV_ID_UBUNTU}' not in ${TESTED_LINUX_DISTROS}    CFC005.201 not supported
    Power On
    Boot And Login To OS    ${ENV_ID_UBUNTU}
    Switch To Root User
    Get PWM Fan Hwmon Number
    ${fan_count}=    Get PWM Fan Count
    FOR    ${fan_number}    IN RANGE    1    ${fan_count}+1    1
        Set Fan Control Mode    2    ${fan_number}
        Sleep    10s

        # Set all fans to 100%
        # If the speed is close to 100% then try setting to 50%
        VAR    ${set_pwm}=    255
        VAR    ${target_percentage}=    ${PWM_FAN_MAX_SPEED}
        ${current_pwm}=    Get PWM Fan Value    ${fan_number}
        ${pwm_diff}=    Evaluate    abs(${current_pwm}-255)
        IF    ${pwm_diff} < 10
            VAR    ${set_pwm}=    128
            VAR    ${target_percentage}=    ${PWM_FAN_MID_SPEED}
        END
        Set PWM Fan Speed    ${set_pwm}    ${fan_number}
        Sleep    5s
        ${pwm_read}=    Get PWM Fan Percentage    ${fan_number}
        Should Not Be Equal
        ...    ${target_percentage}
        ...    ${pwm_read}
        ...    msg=Wrong percentage reported by sensors on pwm${fan_number}.

        # Set all fans to 0%
        # If the speed is close to 0% then try setting to 50%
        VAR    ${set_pwm}=    0
        VAR    ${target_percentage}=    ${PWM_FAN_MIN_SPEED}
        ${current_pwm}=    Get PWM Fan Value    ${fan_number}
        ${pwm_diff}=    Evaluate    abs(${current_pwm}-255)
        IF    ${pwm_diff} < 10
            VAR    ${set_pwm}=    128
            VAR    ${target_percentage}=    ${PWM_FAN_MID_SPEED}
        END
        Set PWM Fan Speed    ${set_pwm}    ${fan_number}
        Sleep    5s
        ${pwm_read}=    Get PWM Fan Percentage    ${fan_number}
        Should Not Be Equal
        ...    ${target_percentage}
        ...    ${pwm_read}
        ...    msg=Wrong percentage reported by sensors on pwm${fan_number}.
    END

CFC009.201 Custom fan curve custom curve measure (Ubuntu)
    [Documentation]    Checks if the custom fan curve set in the OS applies
    ...    correctly.
    [Tags]    automated
    Skip If    not ${CUSTOM_FAN_CURVE_CUSTOM_MODE_SUPPORT}    CFC009.201 not supported
    Skip If    not ${TESTS_IN_UBUNTU_SUPPORT}    CFC009.201 not supported
    Skip If    '${ENV_ID_UBUNTU}' not in ${TESTED_LINUX_DISTROS}    CFC009.201 not supported
    Power On
    Boot And Login To OS    ${ENV_ID_UBUNTU}
    Switch To Root User
    Get PWM Fan Hwmon Number
    ${fan_count}=    Get PWM Fan Count

    FOR    ${fan_number}    IN RANGE    1    ${fan_count}+1    1
        Set Fan Control Mode    2    ${fan_number}
        VAR    @{steps_default}=    @{EMPTY}
        # Get original step values
        FOR    ${step}    IN RANGE    1    5    1
            ${step_default}=    Get PWM Fan Step Speed    ${fan_number}    ${step}
            Append To List    ${steps_default}    ${step_default}
        END

        # Set a flat curve of 100%
        FOR    ${step}    IN RANGE    4    0    -1
            Set PWM Fan Step Speed    255    ${fan_number}    ${step}
        END
        ${pwm_read}=    Wait For PWM Fan Speed    ${PWM_FAN_MAX_SPEED}    ${fan_number}
        Should Be Equal
        ...    ${PWM_FAN_MAX_SPEED}
        ...    ${pwm_read}
        ...    msg=Wrong percentage reported by sensors on pwm${fan_number}.

        # Set a flat curve of 0%
        FOR    ${step}    IN RANGE    1    5    1
            Set PWM Fan Step Speed    0    ${fan_number}    ${step}
        END
        ${pwm_read}=    Wait For PWM Fan Speed    ${PWM_FAN_MIN_SPEED}    ${fan_number}
        Should Be Equal
        ...    ${PWM_FAN_MIN_SPEED}
        ...    ${pwm_read}
        ...    msg=Wrong percentage reported by sensors on pwm${fan_number}.

        # Revert to original curve
        FOR    ${step}    IN RANGE    4    0    -1
            ${step_index}=    Evaluate    ${step}-1
            Set PWM Fan Step Speed    ${steps_default}[${step_index}]    ${fan_number}    ${step}
        END
    END


*** Keywords ***
Gather All Enabled Fan Profiles
    [Documentation]    Suite setup. Initialises the fan-measure tool and then,
    ...    for each enabled profile, sets FanCurveOption (reboots the DUT),
    ...    boots Ubuntu, becomes root, and runs Fan Measure Gather. Failures of
    ...    a single profile are logged as WARN so the remaining profiles still
    ...    gather and the test cases run with partial data.
    [Arguments]    ${os_id}
    # Do not run if only automated tests are to be run
    IF    ${INCLUDE_TAGS} is not ${None} and 'semiauto' not in ${INCLUDE_TAGS}
        RETURN
    END
    IF    $CUSTOM_FAN_CURVE_FILE is not None
        Import Variables    ${CURDIR}/../platform-configs/${CUSTOM_FAN_CURVE_FILE}
    END
    Power On
    Boot And Login To OS    ${os_id}
    VAR    ${DUT_CONNECTION_METHOD}=    SSH    scope=SUITE
    Login To Booted OS
    Fan Measure Init    ${SENSORS_CONFIG_FILE}    ${CUSTOM_FAN_CURVE_FILE}
    IF    ${CUSTOM_FAN_CURVE_SILENT_MODE_SUPPORT}
        Log To Console    Gathering Silent curve
        Gather One Fan Profile    Silent    silent    ${os_id}
    END
    IF    ${CUSTOM_FAN_CURVE_PERFORMANCE_MODE_SUPPORT}
        Log To Console    Gathering Performance curve
        Gather One Fan Profile    Performance    performance    ${os_id}
    END
    IF    ${CUSTOM_FAN_CURVE_OFF_MODE_SUPPORT}
        Log To Console    Gathering Fans Off curve
        Gather One Fan Profile    Fans Off    off    ${os_id}
    END

Gather One Fan Profile
    [Documentation]    Reboots into the requested FanCurveOption, boots Ubuntu,
    ...    becomes root, and runs Fan Measure Gather for the named profile.
    [Arguments]    ${uefi_value}    ${profile}    ${os_id}
    Set UEFI Option    FanCurveOption    ${uefi_value}
    Power On
    Boot System Or From Connected Disk    ${os_id}
    Login To Linux
    Switch To Root User
    Run Keyword And Warn On Failure    Fan Measure Gather    ${profile}    ${os_id}

Show Fan Curve Overlay And Confirm
    [Documentation]    Renders the combined fan-curve overlay, embeds it inline
    ...    in the Robot report, and asks the tester to PASS/FAIL via dialog.
    [Arguments]    ${dialog_message}
    ${img}=    Fan Measure Show Graphs

    Log Image    ${img}
    Start Process    xdg-open    ${img}
    Sleep    1s
    Execute Manual Step    ${dialog_message}\n\nOverlay: ${img}

Get PWM Fan Hwmon Number
    [Documentation]    Get the hwmon number for the pwm fan controls
    ${hwmon_path}=    Execute Command In Terminal    ls ${PWM_FAN_SYS_PATH}
    VAR    ${PWM_FAN_SYS_PATH_HWMON}=    ${hwmon_path}    scope=SUITE

Get PWM Fan Count
    [Documentation]    Get the PWM fan count for the DUT
    ${count}=    Execute Command In Terminal
    ...    ls -l /sys/class/hwmon/${PWM_FAN_SYS_PATH_HWMON}/pwm\[0-9\] | wc -l
    RETURN    ${count}

Set Fan Control Mode
    [Documentation]    Set the fan control mode for the DUT
    [Arguments]    ${mode}    ${fan_number}
    Execute Command In Terminal
    ...    echo ${mode} > ${PWM_FAN_SYS_PATH}/${PWM_FAN_SYS_PATH_HWMON}/pwm${fan_number}_enable

Set PWM Fan Speed
    [Documentation]    Set the manual mode PWM fan speed for the DUT
    [Arguments]    ${speed}    ${fan_number}
    Execute Command In Terminal
    ...    echo ${speed} > ${PWM_FAN_SYS_PATH}/${PWM_FAN_SYS_PATH_HWMON}/pwm${fan_number}

Set PWM Fan Step Speed
    [Documentation]    Set the PWM speed for a custom curve step (0-255)
    [Arguments]    ${speed}    ${fan_number}    ${step_number}
    Execute Command In Terminal
    ...    echo ${speed} > ${PWM_FAN_SYS_PATH}/${PWM_FAN_SYS_PATH_HWMON}/pwm${fan_number}_auto_point${step_number}_pwm

Get PWM Fan Step Speed
    [Documentation]    Get the PWM speed for a custom curve step
    [Arguments]    ${fan_number}    ${step_number}
    ${fan_step_speed}=    Execute Command In Terminal
    ...    cat ${PWM_FAN_SYS_PATH}/${PWM_FAN_SYS_PATH_HWMON}/pwm${fan_number}_auto_point${step_number}_pwm
    RETURN    ${fan_step_speed}

Get PWM Fan Percentage
    [Documentation]    Get the PWM percentage (0-100) for a fan
    [Arguments]    ${fan_number}
    ${percentage}=    Execute Command In Terminal
    ...    sensors | awk '/^pwm${fan_number}:/ {sub(/%/, "", $2); print $2}'
    RETURN    ${percentage}

Get PWM Fan Value
    [Documentation]    Get the PWM value (0-255) for a fan
    [Arguments]    ${fan_number}
    ${value}=    Execute Command In Terminal
    ...    cat ${PWM_FAN_SYS_PATH}/${PWM_FAN_SYS_PATH_HWMON}/pwm${fan_number}
    RETURN    ${value}

Wait For PWM Fan Speed
    [Documentation]    Wait until a certain PWM speed is reached.
    ...    Returns the speed at the end of the keyword regardless if
    ...    the correct speed was reached or not.
    [Arguments]    ${speed}    ${fan_number}    ${timeout}=100s
    ${pwm_read}=    Get PWM Fan Percentage    ${fan_number}
    WHILE    '${pwm_read}' != '${speed}'    limit=${timeout}    on_limit=pass
        ${pwm_read}=    Get PWM Fan Percentage    ${fan_number}
        Sleep    4s
    END
    ${pwm_read}=    Get PWM Fan Percentage    ${fan_number}
    RETURN    ${pwm_read}
