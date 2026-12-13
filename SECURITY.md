# Security policy

## Reporting a vulnerability

Use GitHub's private vulnerability reporting:

https://github.com/themactep/thingino-firmware/security/advisories/new

Do not open a public issue for a vulnerability. Do not post details in
Discussions, chat, or social media before a fix is available.

## No bounty

There is no bug bounty. Reports are handled by volunteers. There is no
payment, no swag, and no guaranteed CVE. Credit in the advisory is offered
when the reporter wants it.

## Supported versions

The latest release of the train you run and the current head of the branch
that carries the affected code are supported. The release series are
`master-YYYY-MM-DD` for master, `firmware-YYYY-MM-DD` for ciao, and
`<branch>-YYYY-MM-DD` for other branches. Older builds do not receive
backports.

## Threat model

Thingino runs on an IP camera on a trusted local network. The web UI is an
administrative interface served over HTTP. The administrator sets the root
password on first boot. Physical access to the device is out of scope.

Reports are judged against that model. The HTTP admin UI, a self-signed
certificate, and a missing security header are design decisions, not
vulnerabilities. Exposing the camera to the internet is a deployment
decision, and the resulting exposure is the operator's risk.

## In scope

- Remote code execution without authentication
- Authentication or authorization bypass
- Path traversal, command injection, or file inclusion
- Memory corruption in shipped binaries or the streamers
- Privilege escalation from a web or network service
- Secrets exposed to an unauthenticated client

## Out of scope

- Default credentials after the administrator has set a password
- Missing security headers, HSTS, CSP, or HTTPS on the admin UI
- Self-signed certificates
- Upstream components: Buildroot, the kernel, U-Boot, BusyBox, Dropbear,
  lighttpd, and ffmpeg. Report those upstream or send a version bump.
- Denial of service that requires valid credentials or local access
- Physical access, UART, SD card, or firmware extraction with the device in
  hand
- Scanner output, AI-generated report dumps, or a CVE request without a
  reproducible issue
- Findings in unsupported or modified builds

## What a report needs

- The exact firmware version or commit
- The camera model and build
- Reproduction steps, ideally a copy-paste command or script
- The impact: what the attacker gains, from where

Reports without a proof of concept are closed. Scanner output is not
triaged.

## Duplicates

One advisory per root cause. If a report matches an existing private report
or a published advisory, it is closed as a duplicate. Duplicates do not get a
separate advisory or credit.

## CVE and disclosure

We publish a repository security advisory after a fix is available. A CVE is
requested only when it helps users track the issue. Filing a report does not
guarantee a CVE, an advisory, or a fix. A reporter can pursue a CVE through
MITRE; that is outside our control.

## Upstream components

Kernel, U-Boot, Buildroot, BusyBox, Dropbear, lighttpd, and ffmpeg belong
upstream. Send a report there, or send a patch that bumps the component. Do
not open a Thingino advisory for a bug that exists only in an unmodified
upstream release.

## After a report

- We acknowledge the report.
- We reproduce it against a supported build.
- We fix it on the affected branches and add a regression test where possible.
- We publish an advisory with the fixed version and credit after the fix is
  available to users.

No bounty, no payment, no CVE on demand. Good reports still get fixed.
