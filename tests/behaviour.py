"""Runs TrueNAS's own smartctl_info, as edited, against a stand-in smartctl: a sleeping disk has to be asked with -n standby and raise nothing."""

import ast
import json
import os
import subprocess
import sys
import tempfile
import typing

FAKE_SMARTCTL = """#!/bin/sh
printf '%s\\n' "$@" > "$FAKE_ARGS"
if [ "$FAKE_STATE" = asleep ]; then
    echo '{"device": {"name": "/dev/sdx", "protocol": "ATA"}, "smartctl": {"exit_status": 2}}'
    exit 2
fi
echo '{"device": {"name": "/dev/sdx", "protocol": "ATA"}, "ata_smart_attributes": {"table": []}}'
"""


def disk_entry(path: str) -> type:
    """TrueNAS's DiskEntry cut down to the two functions that run smartctl, so it loads without the rest of TrueNAS."""
    tree = ast.parse(open(path).read())
    cls = next(n for n in tree.body if isinstance(n, ast.ClassDef) and n.name == "DiskEntry")
    keep = [n for n in cls.body if isinstance(n, ast.FunctionDef) and n.name in ("smartctl_info", "__run_smartctl_cmd_impl") and not n.decorator_list]

    if len(keep) != 2:
        sys.exit(f"expected smartctl_info and __run_smartctl_cmd_impl in DiskEntry, found {[n.name for n in keep]}")

    cls.body, cls.bases, cls.keywords, cls.decorator_list = keep, [], [], []
    names = {"json": json, "os": os, "subprocess": subprocess, "typing": typing}
    exec(compile(ast.Module(body=[cls], type_ignores=[]), path, "exec"), names)

    return names["DiskEntry"]


def ask(entry: type, state: str, translation: str | None) -> tuple[list[str], dict]:
    """What smartctl was called with, and what TrueNAS made of its answer, for a disk in the given state."""
    disk = entry()
    disk.name, disk.devpath, disk.translation = "sdx", "/dev/sdx", translation

    with tempfile.TemporaryDirectory() as tmp:
        fake = os.path.join(tmp, "smartctl")
        with open(fake, "w") as f:
            f.write(FAKE_SMARTCTL)
        os.chmod(fake, 0o755)

        os.environ.update(PATH=tmp + os.pathsep + os.environ["PATH"], FAKE_ARGS=os.path.join(tmp, "args"), FAKE_STATE=state)
        answer = disk.smartctl_info(return_json=True, raise_alert=False)

        return open(os.environ["FAKE_ARGS"]).read().split(), answer


def main() -> None:
    entry = disk_entry(sys.argv[1])
    cases = [("asleep", None, []), ("awake", None, []), ("asleep", "SATL", ["-d", "sat"])]

    for state, translation, extra in cases:
        args, answer = ask(entry, state, translation)
        want = ["-n", "standby", "-x", "/dev/sdx", "-jc", *extra]

        if args != want:
            sys.exit(f"{state} disk: smartctl was called with {args}, want {want}")

        if answer.get("device", {}).get("protocol") != "ATA":
            sys.exit(f"{state} disk: TrueNAS did not read smartctl's answer: {answer}")

    print("behaviour ok")


main()
