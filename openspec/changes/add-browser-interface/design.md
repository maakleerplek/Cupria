# Design

## Context

`choose-linux-interface` planned two prototypes. The user chose the browser route without them; the reasons are in that change's decision section. The engine is synchronous and may need minutes for a large board.

## Goals / Non-Goals

**Goals:**
- See the board, every toolpath and the expected result before milling.
- The same job as `cupria-cli plan` for the same settings.
- Nothing to install besides the tool and a browser; works offline.

**Non-Goals:**
- Remote or multi-user use, parity with the macOS app, talking to the CNC.

## Decisions

### D1. Part of `cupria-cli`
`cupria-cli serve [files]` starts the server and opens the browser. The web files are embedded in the executable, so it can be copied anywhere.

### D2. Hummingbird for HTTP
Parsing HTTP by hand is a known source of bugs. Hummingbird 2 is small, maintained and works on both systems. *Alternative:* Vapor; larger, with features not needed here.

### D3. Plain HTML, CSS and JavaScript
No framework, no build step and no downloads at run time. A single maintainer then needs no Node toolchain.

### D4. The preview reads the exported program
The browser parses the G-code of the job and draws those moves. A fault between planner and output then shows in the preview. A motion command the parser does not know is reported as an incomplete preview, never skipped.

Two views: *Toolpaths* (centre lines per tool) and *Result* (every cut drawn at the cutter's real width on copper, so copper that stays between two pads is visible).

### D5. One board, one job, in memory
The server holds the current board and job. Settings live in the page and are remembered in the browser. A changed setting marks the job as out of date and blocks its download until it is planned again.

### D6. Planning in the background
`POST /api/plan` starts a task, the page polls its state, and `DELETE /api/plan` cancels it. The engine already checks for cancellation.

### D7. Loopback only
The server binds 127.0.0.1. It refuses requests whose `Host` is not its own address (DNS rebinding) and changing requests without the page's own header (other websites). It never sends CORS headers. Uploaded names are reduced to their last component and go to a temporary folder that is removed after import.

### D8. Narrow gaps as shapes
`CAM.narrowGaps` closes the copper by the cutter radius and keeps the filled pieces that touch two or more islands. These are the places where isolation cannot pass.

### D9. Desktop application on Linux
The menu entry runs `cupria-cli serve --app` and uses the default browser. A page keeps one request open; when the last one ends and none returns within a few seconds, the program stops. The Swift libraries are linked in, so the installed program does not depend on the toolchain. *Alternative:* a Chrome window without tabs. Rejected by the user: it overrides their browser choice.

### D10. macOS installs the native app
It has more features than the browser interface. The script calls the existing `build-app.sh`.

## Risks / Trade-offs

- [Simulation is geometric, not a check of the machine] → The page says so; the controller preview stays required.
- [Large programs] → Moves are grouped in cached paths; drawing is tested on a real two-sided board.
- [Hummingbird brings in SwiftNIO and lengthens the first build] → Accepted; raise it in the pull request.
