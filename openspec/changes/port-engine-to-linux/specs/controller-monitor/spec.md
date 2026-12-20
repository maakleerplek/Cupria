# Spec Delta

## MODIFIED Requirements

### Requirement: Network and USB endpoints
The monitor SHALL connect over TCP to a host name or IP address with a port from 1 to 65535, or to a local USB serial device. On macOS, serial devices SHALL be under `/dev/cu.*`; on Linux, under `/dev/ttyUSB*` or `/dev/ttyACM*`. Pseudo-terminals (`/dev/ttys*` on macOS, `/dev/pts/*` on Linux) are accepted for testing. Serial links run at 115200 baud with exclusive access.

#### Scenario: URL entered as host
- **WHEN** a user enters `http://carvera.local` as the host
- **THEN** the connection is refused with a message to enter a host name or IP address without a URL prefix

#### Scenario: Non-macOS device path
- **WHEN** a user on macOS selects `/dev/ttyUSB0`
- **THEN** the connection is refused with a message to choose a device from `/dev/cu.*`

#### Scenario: Linux USB serial device
- **WHEN** a Linux user selects `/dev/ttyUSB0`
- **THEN** the monitor opens the device at 115200 baud with exclusive access

#### Scenario: Missing device permission on Linux
- **WHEN** a Linux user selects a serial device they have no permission to open
- **THEN** the connection fails with a message naming the device and suggesting the `dialout` group
