#!/usr/bin/env python3
"""OpenShell 0.0.116 emergency phase repair (Error → Stopped).

NemoClaw pins OpenShell 0.0.116, which treats host-reboot / container-exit
Error as terminal (start/stop/launch refused). Upstream recovery exists in
0.1.x (allow stop from Error). Until NemoClaw bumps the pin, rewrite only
protobuf status field 6 from Error(3) → Stopped(7) so `openshell sandbox start`
can return the sandbox to Ready.

Precedent:
  https://github.com/NVIDIA/OpenShell/issues/3440#issuecomment-5744288601
  https://github.com/NVIDIA/NemoClaw/issues/15339

Safe constraints:
  - OpenShell CLI must report 0.0.116
  - Gateway must be stopped (caller responsibility)
  - Only the two canonical gateway DB paths (or explicit --db)
  - Only object_type='sandbox' rows; no all-objects fallback
  - Only mutates canonical single-byte Error phase varints
  - Leaves UUID, name, policy, mounts, exit codes untouched
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import time
from pathlib import Path

# Exact 0.0.116 token only (reject 0.0.1161 / 10.0.116 substring traps).
OPENSHELL_116_RE = re.compile(r"(?:^|[^0-9.])0\.0\.116(?:[^0-9.]|$)")


ERROR_PHASE = 3
STOPPED_PHASE = 7


def require(ok: bool, message: str) -> None:
    if not ok:
        raise SystemExit(f"ERROR: {message}")


def varint(data: bytes, pos: int) -> tuple[int, int]:
    value = 0
    for shift in range(0, 70, 7):
        require(pos < len(data), "truncated protobuf")
        byte = data[pos]
        pos += 1
        value |= (byte & 127) << shift
        if byte < 128:
            return value, pos
    raise SystemExit("ERROR: invalid protobuf varint")


def fields(data: bytes):
    pos = 0
    while pos < len(data):
        tag, pos = varint(data, pos)
        number, wire = tag >> 3, tag & 7
        require(number > 0, "invalid protobuf field number")
        if wire == 0:
            start = pos
            value, pos = varint(data, pos)
        elif wire == 2:
            size, pos = varint(data, pos)
            start = pos
            pos += size
            value = data[start:pos]
        elif wire == 1:
            start = pos
            pos += 8
            value = data[start:pos]
        elif wire == 5:
            start = pos
            pos += 4
            value = data[start:pos]
        else:
            raise SystemExit(f"ERROR: unsupported protobuf wire type {wire}")
        require(pos <= len(data), "truncated protobuf field")
        yield number, wire, start, pos, value


def one(data: bytes, number: int, wire: int):
    matches = [f for f in fields(data) if f[0] == number]
    require(len(matches) == 1 and matches[0][1] == wire, f"unexpected field {number}")
    return matches[0]


def openshell_version() -> str:
    try:
        out = subprocess.check_output(["openshell", "--version"], text=True).strip()
    except (OSError, subprocess.CalledProcessError) as exc:
        raise SystemExit(f"ERROR: openshell --version failed: {exc}") from exc
    return out


def candidate_dbs() -> list[Path]:
    """Only the two canonical gateway DB paths (no recursive discovery)."""
    home = Path(os.environ.get("HOME") or "/root")
    paths = [
        home / ".local/state/openshell/gateway/openshell.db",
        home / ".local/state/nemoclaw/openshell-docker-gateway/openshell.db",
    ]
    return [p for p in paths if p.is_file()]


def repair_payload(payload: bytes) -> bytes | None:
    """Return repaired payload, or None if this row is not a canonical Error."""
    try:
        status = one(payload, 3, 2)
        phase = one(status[4], 6, 0)
    except SystemExit:
        return None
    # Canonical Error is a single-byte varint (3). Multi-byte encodings are skipped.
    if phase[4] != ERROR_PHASE or (phase[3] - phase[2]) != 1:
        return None
    offset = status[2] + phase[2]
    return payload[:offset] + bytes([STOPPED_PHASE]) + payload[offset + 1 :]


def repair_db(db: Path, apply: bool) -> int:
    backup = None
    uri = db.resolve().as_uri() + ("?mode=rw" if apply else "?mode=ro")
    changed = 0
    with sqlite3.connect(uri, uri=True) as conn:
        # Sandbox-typed rows only — never fall back to mutating all objects.
        try:
            rows = conn.execute(
                "SELECT rowid, payload FROM objects WHERE object_type='sandbox'"
            ).fetchall()
        except sqlite3.Error as exc:
            print(f"WARN: skip {db}: sandbox-typed objects query failed ({exc})")
            return 0

        updates: list[tuple[bytes, int]] = []
        for rowid, payload in rows:
            if not isinstance(payload, (bytes, memoryview)):
                continue
            raw = bytes(payload)
            new = repair_payload(raw)
            if new is None or new == raw:
                continue
            updates.append((new, rowid))

        if not updates:
            return 0

        if apply:
            backup = db.with_suffix(db.suffix + f".bak.{int(time.time())}")
            shutil.copy2(db, backup)
            conn.execute("BEGIN IMMEDIATE")
            for new, rowid in updates:
                conn.execute(
                    "UPDATE objects SET payload=? WHERE rowid=?",
                    (new, rowid),
                )
                changed += 1
            conn.commit()
            print(f"OK: repaired {changed} sandbox row(s) in {db} (backup {backup})")
        else:
            changed = len(updates)
            print(f"DRY-RUN: {changed} sandbox row(s) eligible in {db}")
    return changed


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--apply",
        action="store_true",
        help="Write Error→Stopped repairs (default is dry-run)",
    )
    parser.add_argument(
        "--db",
        action="append",
        type=Path,
        help="Explicit openshell.db path (repeatable). Default: canonical gateway paths only",
    )
    args = parser.parse_args()

    ver = openshell_version()
    require(
        OPENSHELL_116_RE.search(ver) is not None,
        f"only OpenShell 0.0.116 is supported (got {ver!r})",
    )

    dbs = args.db or candidate_dbs()
    if not dbs:
        print("OK: no openshell.db found (nothing to repair)")
        return 0

    total = 0
    for db in dbs:
        total += repair_db(db, apply=args.apply)

    if total == 0:
        print("OK: no Error-phase sandbox rows to repair")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        raise SystemExit(130) from None
