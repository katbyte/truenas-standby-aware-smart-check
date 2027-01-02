# truenas-standby-aware-smart-check

Lets sleeping disks stay asleep on TrueNAS.

Every 90 minutes TrueNAS reads each disk's full SMART data for its own alerts, without asking first whether the disk is asleep. That spins every disk up, so none can sleep longer than 90 minutes. This makes that check skip a disk that is asleep.

## Install

In the TrueNAS web interface: Apps, Discover Apps, Install via YAML, and paste [docker-compose.yml](docker-compose.yml).

`docker logs standby-aware-smart-check` says what it did.

Every image is signed with cosign and carries a record of how it was built. To check it:

```bash
gh attestation verify oci://ghcr.io/katbyte/truenas-standby-aware-smart-check:latest --repo katbyte/truenas-standby-aware-smart-check
```

## What it does

When it starts it waits five minutes, makes a copy of one TrueNAS file with one line changed, puts the copy over the original until the next restart, and restarts TrueNAS's middleware. The web interface drops for about a minute; shares and apps keep running.

```diff
-        cmd = ["smartctl", "-x", self.devpath]
+        cmd = ["smartctl", "-n", "standby", "-x", self.devpath]
```

Nothing on the boot disk is changed. The copy is made fresh from TrueNAS's own file each start, so it carries on after an update. If the line is no longer there, it does nothing and says so.

It looks again every four hours (`CHECK_EVERY`, in seconds) and puts the change back if something has taken it off. Looking touches no data disk, so it wakes nothing.

## Logs

It logs when it starts and its version, then for every look: which TrueNAS it is looking at, what it found, each thing it did, and the outcome. The outcome is the last line of a look: `applied`, `already applied`, `nothing to do`, or `not applied:` and why. Times are UTC.

```text
2026-12-15T20:05:00Z standby-aware-smart-check v0.1.0 (50a04dc) started: log level normal, first look in 300 s, then every 14400 s
2026-12-15T20:05:00Z looking at TrueNAS 27.0.1
2026-12-15T20:05:00Z found TrueNAS's own check, which wakes sleeping disks
2026-12-15T20:05:00Z waiting 300 s for the other apps to start
2026-12-15T20:10:00Z made a copy of TrueNAS's file with the one line changed
2026-12-15T20:10:00Z   was: cmd = ["smartctl", "-x", self.devpath]
2026-12-15T20:10:00Z   now: cmd = ["smartctl", "-n", "standby", "-x", self.devpath]
2026-12-15T20:10:00Z put the copy over TrueNAS's file
2026-12-15T20:10:04Z restarted TrueNAS's middleware
2026-12-15T20:10:04Z applied
2026-12-16T00:10:04Z looking at TrueNAS 27.0.1
2026-12-16T00:10:04Z found the change in place
2026-12-16T00:10:04Z already applied
```

If something has taken the change off, that look says `found the change gone` before putting it back. If an update has changed the line, it prints what TrueNAS has there now and stops at `not applied`. Stopping the app logs that the change stays in place until the NAS restarts.

`LOG_LEVEL` in the compose file sets how much: `normal` is all of that, `quiet` is the startup line only, `silent` is nothing. `quiet` and `silent` also hide a failure to apply.

## Before using it

- **iX do not support this.** Undo it before asking them for help: stop the app and restart the NAS.
- **The container has full control of the NAS.** It has to, to reach TrueNAS's own files.
- **TrueNAS raises no SMART alert for a disk while it sleeps.** The disk is checked again once it is awake.

## Which TrueNAS

| TrueNAS | |
|---|---|
| 25.04 and earlier | Has no such check; this does nothing there |
| 25.10 | Works, from RC.1 on |
| 26 and 27 | Works. iX renamed 26 to 27 before it came out, so 26 exists only as betas |

`make test` runs the image against iX's real file for every release in [tests/releases.txt](tests/releases.txt), inside a stand-in NAS; it needs docker and no TrueNAS. A weekly run does the same against the branches iX are working on, to give warning before a release changes the line.
