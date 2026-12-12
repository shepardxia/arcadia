#!/usr/bin/env python3
"""Merge Arc's local contact profiles and contact-field suggestions into a closed Arcadia profile."""
import argparse
import os
import re
import socket
import sqlite3
from contextlib import closing
from pathlib import Path

ADDRESS = "guid, use_count, use_date, date_modified, language_code, label, initial_creator_id, record_type"
TOKEN = "guid, type, value, verification_status, observations"
FIELD = "name, value, value_lower, date_created, date_last_used, count"
CONTACT_NAMES = {
    "email", "emailaddress", "emailconfirmation", "confirmemail", "useremail",
    "name", "fullname", "givenname", "firstname", "middlename", "lastname", "familyname", "surname",
    "phone", "phonenumber", "telephone", "tel", "mobile", "mobilephone",
    "streetaddress", "addressline1", "addressline2", "address1", "address2",
    "city", "postalcode", "zipcode", "zip",
}


def state(path):
    try:
        info = path.stat()
        return info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns
    except FileNotFoundError:
        return None


def read_contacts(db):
    addresses = db.execute(f"SELECT {ADDRESS} FROM addresses WHERE record_type = 0").fetchall()
    tokens = db.execute(f"SELECT {TOKEN} FROM address_type_tokens WHERE guid IN "
                        "(SELECT guid FROM addresses WHERE record_type = 0)").fetchall()
    db.create_function("contact_field", 1, lambda name: re.sub(r"[^a-z]", "", (name or "").lower()) in CONTACT_NAMES)
    fields = db.execute(f"SELECT {FIELD} FROM autofill WHERE contact_field(name)").fetchall()
    return addresses, tokens, fields


def snapshot(path):
    try:
        with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=0.25)) as db:
            db.execute("BEGIN")
            return read_contacts(db)
    except sqlite3.OperationalError as error:
        if "locked" not in str(error).lower() and "busy" not in str(error).lower():
            raise
    # Arc can retain an exclusive SQLite lock while idle. Read only a stationary, checkpointed file.
    files = (path, Path(str(path) + "-journal"), Path(str(path) + "-wal"))
    before = [state(file) for file in files]
    if any(entry and entry[1] for entry in before[1:]):
        raise ValueError("Quit Arc to finish reading its current autofill records.")
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro&immutable=1", uri=True)) as db:
        data = read_contacts(db)
    if before != [state(file) for file in files]:
        raise ValueError("Arc was saving its profile. Retry the import.")
    return data


def require_closed(destination):
    lock = destination.parent.parent / "SingletonLock"
    if lock.is_symlink():
        host, _, pid = os.readlink(lock).rpartition("-")
        if not pid.isdecimal() or host != socket.gethostname():
            raise ValueError("The destination profile is locked. Quit Arcadia first.")
        try:
            os.kill(int(pid), 0)
        except ProcessLookupError:
            return
        raise ValueError("Quit Arcadia before importing.")


def transfer(source, destination):
    if source.samefile(destination):
        raise ValueError("Choose separate source and destination profiles.")
    require_closed(destination)
    addresses, tokens, fields = snapshot(source)
    with closing(sqlite3.connect(destination.as_uri() + "?mode=rw", uri=True)) as db, db:
        db.execute("BEGIN EXCLUSIVE")
        require_closed(destination)
        inserted = set()
        for row in addresses:
            if db.execute("SELECT 1 FROM addresses WHERE guid=?", (row[0],)).fetchone():
                continue
            db.execute(f"INSERT INTO addresses ({ADDRESS}) VALUES (?, ?, ?, ?, ?, ?, ?, ?)", row)
            inserted.add(row[0])
        db.executemany(f"INSERT INTO address_type_tokens ({TOKEN}) VALUES (?, ?, ?, ?, ?)",
                       (row for row in tokens if row[0] in inserted))
        start = db.total_changes
        db.executemany(f"INSERT INTO autofill ({FIELD}) VALUES (?, ?, ?, ?, ?, ?) "
                       "ON CONFLICT(name, value) DO NOTHING", fields)
        return len(inserted), db.total_changes - start


if __name__ == "__main__":
    support = Path.home() / "Library/Application Support"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=support / "Arc/User Data/Default")
    parser.add_argument("--destination", type=Path, default=support / "Cra/Chromium/Default")
    args = parser.parse_args()
    try:
        n, f = transfer(args.source.resolve() / "Web Data", args.destination.resolve() / "Web Data")
    except (sqlite3.Error, OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print(f"Imported {n} contact profiles and {f} contact-field suggestions.")
