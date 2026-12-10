# SPDX-License-Identifier: MIT OR Apache-2.0
cmake_minimum_required(VERSION 3.13)

# pico-sdk and TinyUSB come from the submodules in lib/.
set(PICO_SDK_PATH ${CMAKE_CURRENT_LIST_DIR}/lib/pico-sdk)
set(PICO_TINYUSB_PATH ${CMAKE_CURRENT_LIST_DIR}/lib/tinyusb)
set(PICO_BOARD_HEADER_DIRS ${CMAKE_CURRENT_LIST_DIR}/boards)
set(PICO_BOARD pico2_ice)
set(PICO_PLATFORM rp2350)

include(${PICO_SDK_PATH}/pico_sdk_init.cmake)

project(pico2_ice_usb_dfu C CXX ASM)
set(CMAKE_C_STANDARD 11)

pico_sdk_init()

# The version people see, such as 2026.12.08; CI passes the release's.
set(FIRMWARE_VERSION "local" CACHE STRING "Firmware version")

set(FIRMWARE_SOURCES
    src/main.c
    src/fpga.c
    src/fpga_flash.c
    src/fpga_cram.c
    src/dfu.c
    src/status_led.c
    src/uart_bridge.c
    src/usb_descriptors.c
)
add_executable(pico2-ice-usb-dfu ${FIRMWARE_SOURCES})

pico_generate_pio_header(pico2-ice-usb-dfu ${CMAKE_CURRENT_LIST_DIR}/src/fpga_cram.pio)

target_include_directories(pico2-ice-usb-dfu PRIVATE src)
# Warnings are errors in this repo's code (not in pico-sdk's or TinyUSB's).
set_source_files_properties(${FIRMWARE_SOURCES} PROPERTIES COMPILE_OPTIONS "-Wall;-Wextra;-Werror")

pico_set_program_name(pico2-ice-usb-dfu "pico2-ice-usb-dfu")
pico_set_program_version(pico2-ice-usb-dfu "${FIRMWARE_VERSION}")

target_link_libraries(pico2-ice-usb-dfu PRIVATE
    pico_stdlib
    pico_unique_id
    hardware_clocks
    hardware_pio
    hardware_pwm
    hardware_spi
    hardware_uart
    tinyusb_device
)

# The USB serial ports are the UART bridges, not a console.
pico_enable_stdio_uart(pico2-ice-usb-dfu 0)
pico_enable_stdio_usb(pico2-ice-usb-dfu 0)

pico_add_extra_outputs(pico2-ice-usb-dfu)
