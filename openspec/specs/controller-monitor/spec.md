# controller-monitor Specification

## Purpose

Shows the live state of a Carvera-family CNC controller (machine state, positions, spindle, feed, tool) over the network or a USB serial link, without ever commanding the machine.

## Requirements

### Requirement: Read-only telemetry
The monitor SHALL only send echo probes and status queries to the controller. It SHALL NOT send motion, spindle, file or configuration commands.

#### Scenario: Connected session
- **WHEN** the monitor is connected to a controller for any length of time
- **THEN** every byte it has sent is an echo probe or a status query

### Requirement: Network and USB endpoints
The monitor SHALL connect over TCP to a host name or IP address with a port from 1 to 65535, or to a local USB serial device. Serial devices SHALL be under `/dev/cu.*` (or `/dev/ttys*` pseudo-terminals for testing); serial links run at 115200 baud with exclusive access.

#### Scenario: URL entered as host
- **WHEN** a user enters `http://carvera.local` as the host
- **THEN** the connection is refused with a message to enter a host name or IP address without a URL prefix

#### Scenario: Non-macOS device path
- **WHEN** a user selects `/dev/ttyUSB0`
- **THEN** the connection is refused with a message to choose a device from `/dev/cu.*`

### Requirement: Wire protocol detection
The monitor SHALL detect whether the controller speaks Smoothie text status or Makera framed status, by probing up to three times and then querying both forms.

#### Scenario: Makera firmware
- **WHEN** the controller answers framed status messages
- **THEN** the monitor reports "Makera framed" as the wire format and shows its status

### Requirement: Units normalization
Positions reported in inches SHALL be converted to millimetres when the status states its units.

#### Scenario: Inch controller
- **WHEN** a status reports inch units and MPos 1,0,0
- **THEN** the machine position shows 25.4, 0, 0 mm

### Requirement: Stale-link detection
When no valid status arrives for 8 seconds, the monitor SHALL report a failure asking the user to check the address or cable and to disconnect other controllers.

#### Scenario: Wrong address
- **WHEN** the TCP connection opens but no valid status arrives for 8 seconds
- **THEN** the monitor shows the failure message and stops waiting
