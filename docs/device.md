# MF800-2 device findings

## Enabled LTE bands and capability table

NV item 6828 enables **B1, B3, B5, B7, B8, B20, B38, B40 and B41.** The read over USB DIAG returned status 0 and the little-endian mask `0x000001A0000800D5`. Raw mask and decoded bands

**The separate modem capability table was not obtained.** The QMI request timed out before returning a table. The three AT band queries returned `ERROR`, and the separate LTE preference file was absent at the queried path. The unit’s full hardware capabilities and live band preference therefore remain unverified. QMI capture · AT transcript · Preference file check

The owner confirmed that no SIM was installed. This inventory evaluates configuration and capability reads only.

## Hardware and software

| Item | Observed result |
| --- | --- |
| SoC | Qualcomm MSM8916, named explicitly in `/proc/cpuinfo`. |
| Android | 4.4.4, API 19, 32-bit ARM userdebug build `eng..20230823`. |
| Kernel | Linux 3.10.28, armv7l, built August 23, 2023. BusyBox supplied `uname`. |
| ADB and root | The owner reports enabling the vendor USB-debugging toggle. USB enumerated as `05c6:90b6`. `adb root` reported that adbd already ran as root, and `id` returned UID 0. |
| RAM | Linux reported 385,704 KiB (376.7 MiB) usable. The product identifier is `msm8916_32_512`. Physical RAM capacity was not independently measured. |
| Flash | eMMC user area of 3,875,536,896 bytes (3.61 GiB), with 28 named partitions. |
| System firmware | Web login reported `MF800-V2.4`. Android display build is `V2.4`. |
| Radio firmware | Android baseband property `MD8610 1935 14W23`. The radio itself reported `MF800_V01R01B03  1  [Nov 26 2015 00:00:00]`. |
| USB configurations observed | `05c6:f000` mass storage, `05c6:f00e` RNDIS, and `05c6:90b6` with `rndis,serial_smd,diag,adb`. |
| Web service | The Jetty document root is `/data/data/com.mifiservice.hello/files/jetty`. |

Root verification · System inventory · Version properties · AT firmware response · Web service layout

The process list and network interfaces, installed app and executable listings, and MiFi startup script are saved on the host. The script was read as text. During follow-up diagnostics, the QMI attempt timed out and ADB subsequently went offline. A host-side ADB reconnect and server restart did not restore the shell at the final check. No NV, band, APN, property, filesystem or partition changes were issued to the modem. Processes and interfaces · System listings · Startup script · Final ADB state

## eMMC partition table

The 28 named partitions include a 64 MiB modem partition, 16 MiB each for boot and recovery, 800 MiB for system, 32 MiB for persist, and 128 MiB for cache. Numbers and sizes come from `/proc/partitions`. The names come from the device’s by-name symlinks. The `userdata` partition spans about 2.44 GiB, while its mounted `/data` filesystem reported 774.9 MiB total. Raw partition sizes · Name mapping · Mounted filesystem sizes

| Partition | Name | Size (KiB) |
| ---: | --- | ---: |
| 1 | `modem` | 65,536 |
| 2 | `sbl1` | 512 |
| 3 | `sbl1bak` | 512 |
| 4 | `aboot` | 1,024 |
| 5 | `abootbak` | 1,024 |
| 6 | `rpm` | 512 |
| 7 | `rpmbak` | 512 |
| 8 | `tz` | 512 |
| 9 | `tzbak` | 512 |
| 10 | `hyp` | 512 |
| 11 | `hypbak` | 512 |
| 12 | `pad` | 1,024 |
| 13 | `modemst1` | 1,536 |
| 14 | `modemst2` | 1,536 |
| 15 | `misc` | 1,024 |
| 16 | `fsc` | 1 |
| 17 | `ssd` | 8 |
| 18 | `splash` | 10,240 |
| 19 | `DDR` | 32 |
| 20 | `fsg` | 1,536 |
| 21 | `sec` | 16 |
| 22 | `boot` | 16,384 |
| 23 | `system` | 819,200 |
| 24 | `persist` | 32,768 |
| 25 | `cache` | 131,072 |
| 26 | `recovery` | 16,384 |
| 27 | `oem` | 10,240 |
| 28 | `userdata` | 2,560,447 |

## Earlier connection observations

On 2026-11-30 at 11:09 local time, the initial Wi-Fi listing and a forced rescan on `wlp0s20f3` both missed `4G - MIFI-469`. The host Wi-Fi radio was enabled and disconnected. The route to `192.168.100.1` went through the Ethernet gateway at `192.168.68.1`, so no requests were sent to that address. Wi-Fi scan · Host route and interfaces

USB enumerated as `05c6:f000`. The device reported one configuration and one interface, USB mass storage, bound to `usb-storage`. Both disk LUNs reported zero sectors. The optical LUN reported “no disc” on a read-only drive-status query. The earlier optical eject is recorded in the project notes as having no effect. Both `usb_modeswitch` and `sg_start` were unavailable for further USB tests. USB observations · [Prior eject result](../NOTES.md)

### Follow-up after Wi-Fi power-on

At 11:17 local time, a fresh scan on `wlp0s20f3`, followed by a five-second wait, found no visible SSID containing `mifi` (case-insensitive). Wi-Fi remained disconnected. The password was not tested. Wi-Fi scans

The MiFi had re-enumerated on the same physical USB port as `05c6:f00e`. Both exposed interfaces were bound to `rndis_host`. Its network interface, `enx025754346639`, had a direct route to `192.168.100.1` from `192.168.100.169`. The effective internet route still used Ethernet (`enx<host-eth>`, metric 100). A secondary default via USB was already present at metric 20101. USB observations · Route checks

An HTTP GET bound to the USB interface returned HTTP 200 and a 4,800-byte page titled “4G Modem”. The capture includes the response headers, HTML and all nine JavaScript files linked by that page. Landing page · HTTP headers · JavaScript files

The owner-supplied admin credentials succeeded over USB. The login response identified firmware `MF800-V2.4`, and Device Information reported manufacturer `Qualcomm Technology` and version `V2.4`. Neither response established a chipset model or baseband version. Login result · Device Information result

The captured factory page loads a script that submits its debug request on page load. The script does not show what the server does with that request. No activation request was sent during this inventory, so there is no activation JSON response. The host ADB device list was empty with USB in RNDIS mode.
