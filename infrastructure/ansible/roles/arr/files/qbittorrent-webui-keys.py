#!/usr/bin/python3
# Role arr: reads {"conf", "username", "password", "port"} as JSON on stdin and
# prints the [Preferences] Web UI keys of qBittorrent.conf that differ, as JSON (empty: all set).
# The password is compared against the stored PBKDF2 hash with its own salt, so an unchanged
# password keeps its hash.
import base64
import configparser
import hashlib
import json
import os
import sys

ITERATIONS = 100000  # qBittorrent's PBKDF2-HMAC-SHA512 parameters


def pbkdf2(password, salt):
    return hashlib.pbkdf2_hmac("sha512", password.encode(), salt, ITERATIONS, 64)


req = json.load(sys.stdin)
cfg = configparser.RawConfigParser(strict=False, interpolation=None)
cfg.optionxform = str
if os.path.exists(req["conf"]):
    cfg.read(req["conf"], encoding="utf-8")
prefs = cfg["Preferences"] if cfg.has_section("Preferences") else {}

out = {}
if prefs.get("WebUI\\Username", "") != req["username"]:
    out["WebUI\\Username"] = req["username"]
if prefs.get("WebUI\\Port", "") != str(req["port"]):
    out["WebUI\\Port"] = str(req["port"])

stored = prefs.get("WebUI\\Password_PBKDF2", "").strip('"')
ok = False
if stored.startswith("@ByteArray(") and ":" in stored:
    salt_b64, hash_b64 = stored[len("@ByteArray("):-1].split(":", 1)
    try:
        ok = pbkdf2(req["password"], base64.b64decode(salt_b64)) == base64.b64decode(hash_b64)
    except ValueError:
        ok = False
if not ok:
    salt = os.urandom(16)
    value = "@ByteArray(%s:%s)" % (
        base64.b64encode(salt).decode(),
        base64.b64encode(pbkdf2(req["password"], salt)).decode(),
    )
    out["WebUI\\Password_PBKDF2"] = '"%s"' % value
print(json.dumps(out))
