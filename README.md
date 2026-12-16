# truenas-standby-aware-smart-check

Lets sleeping disks stay asleep on TrueNAS.

Every 90 minutes TrueNAS reads each disk's full SMART data for its own alerts, without asking first whether the disk is asleep. That spins every disk up, so none can sleep longer than 90 minutes. This makes that check skip a disk that is asleep.

## Install

In the TrueNAS web interface: Apps, Discover Apps, Install via YAML, and paste [docker-compose.yml](docker-compose.yml).

`docker logs standby-aware-smart-check` says what it did: `applied`, `already applied`, or why not.

## What it does

When it starts it waits five minutes, makes a copy of one TrueNAS file with one line changed, puts the copy over the original until the next restart, and restarts TrueNAS's middleware. The web interface drops for about a minute; shares and apps keep running.

```diff
-        cmd = ["smartctl", "-x", self.devpath]
+        cmd = ["smartctl", "-n", "standby", "-x", self.devpath]
```

Nothing on the boot disk is changed. The copy is made fresh from TrueNAS's own file each start, so it carries on after an update. If the line is no longer there, it does nothing and says so.

## Before using it

- **iX do not support this.** Undo it before asking them for help: stop the app and restart the NAS.
- **The container has full control of the NAS.** It has to, to reach TrueNAS's own files.
- **TrueNAS raises no SMART alert for a disk while it sleeps.** The disk is checked again once it is awake.

## Which TrueNAS

25.10 and 27. Earlier releases have no such check, and there it does nothing.

`make test` runs the image against iX's real file for every release in [tests/versions](tests/versions), inside a stand-in NAS; it needs docker and no TrueNAS. A weekly run does the same against the branches iX are working on, to give warning before a release changes the line.
