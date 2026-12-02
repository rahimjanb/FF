#!/usr/bin/env python3
"""
Emulator of a Hikvision MinMoe face recognition terminal (DS-K1T343MFWX) for development and QA of Fitness Formulasi.

Serves the ISAPI calls the API makes (Features/Access/HikvisionTerminal.cs) behind HTTP Digest authentication, keeps
persons, validity periods and face photos like the device, and sends access events to the API's HTTP Listening URL
the way the device does (multipart with an "event_log" JSON part and the captured picture).

A control API without authentication, open to localhost only, lives under /emulator/ on the same port; the CLI
subcommands (pass, stranger, state, config, ...) call it. Python 3.9+, standard library only.

    python3 emulator.py serve --port 8100 --user admin --password Device123
    python3 emulator.py config --port 8100 --event-url http://127.0.0.1:5100/api/access/hikvision/events/<token>
    python3 emulator.py pass 1001 --port 8100
"""

import argparse
import base64
import datetime as dt
import hashlib
import hmac
import http.server
import json
import os
import re
import secrets
import socket
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
import xml.etree.ElementTree as ET

VERSION = "1.0"
XMLNS = "http://www.isapi.org/ver20/XMLSchema"
EVENT_BOUNDARY = "MIME_boundary"
# The terminal accepts face photos of up to 200 KB.
MAX_FACE_BYTES = 200 * 1024
# A photo containing these bytes is refused as "no face" (same marker as the in-memory FakeTerminal in the tests).
NO_FACE_MARKER = b"NOFACE"
# DS-K1T terminals keep dates up to the end of 2037.
MAX_YEAR = 2037
MAX_LOG = 200
MAX_NAME_BYTES = 32

MAJOR_ACCESS = 5
MINOR_FACE_PASS = 75
MINOR_FACE_FAIL = 76
MINOR_NAMES = {
    1: "карта: проход разрешён", 9: "карта вне срока действия", 38: "отпечаток: проход разрешён",
    39: "отпечаток не совпал", 75: "лицо: проход разрешён", 76: "лицо: отказ",
}

STATUS_STRINGS = {1: "OK", 2: "Device Busy", 3: "Device Error", 4: "Invalid Operation", 5: "Invalid XML Format",
                  6: "Invalid XML Content", 7: "Reboot Required"}
# HTTP status the device answers with for each ISAPI statusCode.
STATUS_HTTP = {1: 200, 2: 503, 3: 500, 4: 403, 5: 400, 6: 400, 7: 200}

# Grey 96x72 JPEG sent as the camera frame when there is no stored face to send (strangers, persons without a photo).
FRAME_JPEG = base64.b64decode(
    "/9j/4AAQSkZJRgABAQAASABIAAD/4QCARXhpZgAATU0AKgAAAAgABAEaAAUAAAABAAAAPgEbAAUAAAABAAAARgEoAAMAAAABAAIA"
    "AIdpAAQAAAABAAAATgAAAAAAAABIAAAAAQAAAEgAAAABAAOgAQADAAAAAQABAACgAgAEAAAAAQAAAGCgAwAEAAAAAQAAAEgAAAAA"
    "/+0AOFBob3Rvc2hvcCAzLjAAOEJJTQQEAAAAAAAAOEJJTQQlAAAAAAAQ1B2M2Y8AsgTpgAmY7PhCfv/AABEIAEgAYAMBIgACEQED"
    "EQH/xAAfAAABBQEBAQEBAQAAAAAAAAAAAQIDBAUGBwgJCgv/xAC1EAACAQMDAgQDBQUEBAAAAX0BAgMABBEFEiExQQYTUWEHInEU"
    "MoGRoQgjQrHBFVLR8CQzYnKCCQoWFxgZGiUmJygpKjQ1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoOEhYaH"
    "iImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4eLj5OXm5+jp6vHy8/T19vf4+fr/xAAfAQAD"
    "AQEBAQEBAQEBAAAAAAAAAQIDBAUGBwgJCgv/xAC1EQACAQIEBAMEBwUEBAABAncAAQIDEQQFITEGEkFRB2FxEyIygQgUQpGhscEJ"
    "IzNS8BVictEKFiQ04SXxFxgZGiYnKCkqNTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqCg4SFhoeIiYqSk5SV"
    "lpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2dri4+Tl5ufo6ery8/T19vf4+fr/2wBDAAQEBAQEBAYEBAYJ"
    "BgYGCQwJCQkJDA8MDAwMDA8SDw8PDw8PEhISEhISEhIVFRUVFRUZGRkZGRwcHBwcHBwcHBz/2wBDAQQFBQcHBwwHBwwdFBAUHR0d"
    "HR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR3/3QAEAAb/2gAMAwEAAhEDEQA/APPVFTKKRRUq"
    "iskzvlTHKKlUUiipgKtM55UxVFSgUKKlUVaZzypiqKmUUiipQKtM55UxVFTKKRRUyiqTOeVMAKmUUiiplFWmc8qZ/9DhwKlUUiip"
    "lFcqZ78qYqipVFAFSqKtM55UxVFTAUiipVFUmc8qY4CpVFIoqYCrTOeVMVRUoFCipVFWmc8qYqiplFIoqUCrTOeVM//R5BRUyikU"
    "VMBXAmfXypgoqZRSKKmUVSZzypigVKopFFTKKtM55UxVFSqKAKlUVaZzypiqKmUUiipVFUmc8qY5RUqikUVMoq0znlTP/9LmlFSq"
    "KAKlUV5SZ9/KmKoqYCkUVKoq0znlTFUVMopFFTAVaZzypgoqZRSKKmUVSZzypigVKopFFTKKtM55UxVFSqKAKlUVaZzypn//08NR"
    "UyimLUorxkfpskiQCpVFMFTLVpnPJIeoqVRTFqZapM5pJD1FTAVGKmFWjCSQ9RUyimLUq1aZzySHqKmUUxalFUmc8kj/2Q==")


class IsapiError(Exception):
    """An ISAPI ResponseStatus refusal: statusCode, subStatusCode and a human-readable message."""

    def __init__(self, code, sub, message=None, http_status=None):
        super().__init__(message or sub)
        self.code, self.sub, self.message, self.http_status = code, sub, message or sub, http_status


def utc_now():
    return dt.datetime.now(dt.timezone.utc)


def parse_offset(text):
    """'+05:00', '+5', '-03:30', 'UTC+5' -> timezone."""
    m = re.fullmatch(r"(?:UTC|GMT)?\s*([+-])(\d{1,2})(?::?(\d{2}))?", text.strip(), re.IGNORECASE)
    if not m:
        raise argparse.ArgumentTypeError("time zone must look like +05:00")
    minutes = int(m.group(2)) * 60 + int(m.group(3) or 0)
    if minutes > 14 * 60:
        raise argparse.ArgumentTypeError("time zone offset is out of range")
    return dt.timezone(dt.timedelta(minutes=minutes if m.group(1) == "+" else -minutes))


def offset_text(tz):
    minutes = int(tz.utcoffset(None).total_seconds() // 60)
    sign = "+" if minutes >= 0 else "-"
    return "%s%02d:%02d" % (sign, abs(minutes) // 60, abs(minutes) % 60)


def posix_tz(tz):
    """ISAPI writes the zone POSIX style with the sign inverted: UTC+05:00 is 'CST-5:00:00'."""
    minutes = int(tz.utcoffset(None).total_seconds() // 60)
    sign = "-" if minutes >= 0 else "+"
    return "CST%s%d:%02d:00" % (sign, abs(minutes) // 60, abs(minutes) % 60)


def parse_local(text):
    """Device-local 'YYYY-MM-DDTHH:MM:SS' (validity periods); None when malformed."""
    try:
        return dt.datetime.strptime(text, "%Y-%m-%dT%H:%M:%S")
    except (TypeError, ValueError):
        return None


def jpeg_size(data):
    """(width, height) from the JPEG frame header, or None (same walk as FaceService.JpegSize)."""
    if len(data) < 4 or data[0] != 0xFF or data[1] != 0xD8:
        return None
    i = 2
    while i + 3 < len(data):
        if data[i] != 0xFF:
            return None
        marker = data[i + 1]
        if marker == 0xFF:
            i += 1
            continue
        if marker == 0x01 or 0xD0 <= marker <= 0xD7:
            i += 2
            continue
        if marker in (0xD9, 0xDA):
            return None
        length = (data[i + 2] << 8) | data[i + 3]
        if length < 2:
            return None
        if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            if i + 8 >= len(data):
                return None
            h = (data[i + 5] << 8) | data[i + 6]
            w = (data[i + 7] << 8) | data[i + 8]
            return (w, h) if w > 0 and h > 0 else None
        i += 2 + length
    return None


def mask_url(url):
    """Event URLs carry the device's secret token: show only its first characters in logs."""
    if not url:
        return url
    return re.sub(r"(/events/)([^/?#]{4})[^/?#]*", r"\1\2…", url)


def multipart_body(parts, boundary):
    """parts: [(name, filename or None, content type, bytes)] -> body bytes, as the device writes them."""
    out = bytearray()
    for name, filename, ctype, data in parts:
        out += ("--%s\r\n" % boundary).encode()
        disposition = 'Content-Disposition: form-data; name="%s"' % name
        if filename:
            disposition += '; filename="%s"' % filename
        out += (disposition + "\r\n").encode()
        out += ("Content-Type: %s\r\nContent-Length: %d\r\n\r\n" % (ctype, len(data))).encode()
        out += data + b"\r\n"
    out += ("--%s--\r\n" % boundary).encode()
    return bytes(out)


def parse_multipart(content_type, body, strict):
    """
    Splits a multipart/form-data body into [(headers dict, data)]. strict: like the terminal firmware, refuse a quoted
    boundary and unquoted part names (HikvisionTerminal.FaceContent explains why the API writes them that way).
    """
    m = re.match(r"multipart/form-data;\s*boundary=(\"?)([^\";]+)\1\s*$", content_type or "", re.IGNORECASE)
    if not m:
        raise IsapiError(6, "badParameters", "Content-Type must be multipart/form-data with a boundary")
    if strict and m.group(1):
        raise IsapiError(6, "badParameters", "quoted multipart boundary is not supported by this firmware")
    delimiter = b"--" + m.group(2).encode()
    parts = []
    for chunk in body.split(delimiter)[1:]:
        if chunk.startswith(b"--"):
            break
        chunk = chunk[2:] if chunk.startswith(b"\r\n") else chunk
        head, sep, data = chunk.partition(b"\r\n\r\n")
        if not sep:
            continue
        if data.endswith(b"\r\n"):
            data = data[:-2]
        headers = {}
        for line in head.decode("utf-8", "replace").split("\r\n"):
            key, _, value = line.partition(":")
            headers[key.strip().lower()] = value.strip()
        disposition = headers.get("content-disposition", "")
        name = re.search(r'name="([^"]*)"', disposition)
        if name is None:
            if strict:
                raise IsapiError(6, "badParameters", "multipart part names must be quoted")
            name = re.search(r"name=([^;\s]+)", disposition)
        headers["name"] = name.group(1) if name else ""
        parts.append((headers, data))
    return parts


class Device:
    """The terminal's state: persons, faces, configuration and the logs. Every access goes through `lock`."""

    def __init__(self, args):
        self.args = args
        self.lock = threading.RLock()
        self.persons = {}       # employeeNo -> person dict as written over ISAPI
        self.faces = {}         # employeeNo -> JPEG bytes
        self.face_meta = {}     # employeeNo -> {"uploadedAt", "via"}
        self.events = []        # events sent, newest last
        self.requests = []      # ISAPI requests, newest last
        self.next_serial = 1
        self.retry_queue = []   # events waiting to be sent again
        self.auth_failures = {}  # client ip -> (count, locked until)
        self.nonce_key = secrets.token_bytes(16)
        self.started_at = utc_now()
        self.event_url = args.event_url
        self.event_format = args.event_format
        self.config = {
            "legacyFirmware": args.legacy_firmware,
            "detailDeleteOnly": args.detail_delete_only,
            "offline": False,
            "rejectFaces": False,
            "rejectFacesFor": [],
            "minFaceBytesPerPixel": args.min_face_bpp,
            "clockSkewSeconds": args.clock_skew,
            "password": args.password,
        }
        self.tz = args.tz
        self.state_file = args.state
        if self.state_file and not args.fresh and os.path.exists(self.state_file):
            self._load()
        if args.event_url is not None:
            self.event_url = args.event_url or None
        if args.event_format_given:
            self.event_format = args.event_format

    # ----- persistence -------------------------------------------------------------------------------------------

    def _load(self):
        with open(self.state_file, "r", encoding="utf-8") as f:
            data = json.load(f)
        self.persons = data.get("persons", {})
        self.faces = {k: base64.b64decode(v) for k, v in data.get("faces", {}).items()}
        self.face_meta = data.get("faceMeta", {})
        self.events = data.get("events", [])[-MAX_LOG:]
        self.next_serial = int(data.get("nextSerial", 1))
        self.event_url = data.get("eventUrl")
        self.event_format = data.get("eventFormat", self.event_format)

    def save(self):
        """Writes the state file atomically; persons, faces, the HTTP Listening URL and event numbers survive restarts."""
        if not self.state_file:
            return
        with self.lock:
            data = {
                "version": VERSION, "savedAt": utc_now().isoformat(),
                "persons": self.persons,
                "faces": {k: base64.b64encode(v).decode() for k, v in self.faces.items()},
                "faceMeta": self.face_meta,
                "events": self.events[-MAX_LOG:],
                "nextSerial": self.next_serial,
                "eventUrl": self.event_url,
                "eventFormat": self.event_format,
            }
            folder = os.path.dirname(os.path.abspath(self.state_file))
            fd, tmp = tempfile.mkstemp(prefix=".hik-emu-", dir=folder)
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False)
            os.replace(tmp, self.state_file)

    # ----- clock -------------------------------------------------------------------------------------------------

    def now(self):
        """Device clock: UTC plus the configured skew, in the device's time zone."""
        return (utc_now() + dt.timedelta(seconds=self.config["clockSkewSeconds"])).astimezone(self.tz)

    def local_naive(self):
        return self.now().replace(tzinfo=None, microsecond=0)

    def stamp(self):
        return self.now().replace(microsecond=0).isoformat()

    # ----- logs --------------------------------------------------------------------------------------------------

    def log_request(self, client, method, target, status, note=""):
        entry = {"at": self.stamp(), "from": client, "method": method, "path": target, "status": status}
        if note:
            entry["note"] = note
        with self.lock:
            self.requests.append(entry)
            del self.requests[:-MAX_LOG]
        if not self.args.quiet:
            print("%s  %-6s %-62s %s%s" % (entry["at"][11:19], method, target[:62], status, ("  " + note) if note else ""),
                  flush=True)

    # ----- authentication ----------------------------------------------------------------------------------------

    def new_nonce(self):
        stamp = "%x" % int(time.time())
        sig = hmac.new(self.nonce_key, stamp.encode(), hashlib.sha256).hexdigest()[:24]
        return base64.b16encode(("%s:%s" % (stamp, sig)).encode()).decode().lower()

    def nonce_state(self, nonce):
        """'ok', 'stale' (ours but older than 5 minutes) or 'bad'."""
        try:
            stamp, sig = base64.b16decode(nonce.upper()).decode().split(":")
        except (ValueError, TypeError, base64.binascii.Error, UnicodeDecodeError):
            return "bad"
        expected = hmac.new(self.nonce_key, stamp.encode(), hashlib.sha256).hexdigest()[:24]
        if not hmac.compare_digest(sig, expected):
            return "bad"
        return "ok" if time.time() - int(stamp, 16) <= 300 else "stale"

    def locked(self, client):
        with self.lock:
            count, until = self.auth_failures.get(client, (0, 0))
            return until > time.time()

    def auth_failed(self, client):
        if self.args.lock_after <= 0:
            return
        with self.lock:
            count, until = self.auth_failures.get(client, (0, 0))
            count += 1
            if count >= self.args.lock_after:
                until = time.time() + self.args.lock_minutes * 60
                count = 0
            self.auth_failures[client] = (count, until)

    def auth_ok(self, client):
        with self.lock:
            self.auth_failures.pop(client, None)

    # ----- persons -----------------------------------------------------------------------------------------------

    def validate_user(self, info):
        """Checks a UserInfo object the way the terminal does; returns the person to store."""
        if not isinstance(info, dict):
            raise IsapiError(6, "badParameters", "UserInfo is missing")
        no = info.get("employeeNo")
        if not isinstance(no, str) or not no.strip() or len(no) > 32:
            raise IsapiError(6, "badParameters", "employeeNo must be a string of 1-32 characters")
        name = info.get("name", "")
        if not isinstance(name, str):
            raise IsapiError(6, "badParameters", "name must be a string")
        if len(name.encode("utf-8")) > MAX_NAME_BYTES:
            raise IsapiError(6, "badParameters", "name is longer than %d bytes" % MAX_NAME_BYTES)
        valid = info.get("Valid") or {}
        enable = bool(valid.get("enable", False))
        begin, end = valid.get("beginTime"), valid.get("endTime")
        if enable:
            b, e = parse_local(begin), parse_local(end)
            if b is None or e is None:
                raise IsapiError(6, "badParameters", "Valid.beginTime/endTime must be YYYY-MM-DDTHH:MM:SS")
            if e < b:
                raise IsapiError(6, "badParameters", "Valid.endTime is before beginTime")
            if b.year < 1970 or e.year > MAX_YEAR:
                raise IsapiError(6, "badParameters", "validity period must be within 1970-%d" % MAX_YEAR)
        doors = self.args.doors
        door_right = str(info.get("doorRight", "1"))
        rights = [d.strip() for d in door_right.split(",") if d.strip()]
        if not rights or any(not d.isdigit() or not 1 <= int(d) <= doors for d in rights):
            raise IsapiError(6, "badParameters", "doorRight '%s': this terminal has %d door(s)" % (door_right, doors))
        plans = info.get("RightPlan") or []
        if not isinstance(plans, list):
            raise IsapiError(6, "badParameters", "RightPlan must be a list")
        for p in plans:
            if not isinstance(p, dict) or not 1 <= int(p.get("doorNo", 0) or 0) <= doors:
                raise IsapiError(6, "badParameters", "RightPlan.doorNo is not a door of this terminal")
        return {
            "employeeNo": no, "name": name, "userType": info.get("userType", "normal"),
            "Valid": {"enable": enable, "beginTime": begin, "endTime": end, "timeType": valid.get("timeType", "local")},
            "doorRight": ",".join(rights),
            "RightPlan": [{"doorNo": int(p.get("doorNo")), "planTemplateNo": str(p.get("planTemplateNo", "1"))} for p in plans],
        }

    def store_user(self, person, create):
        with self.lock:
            no = person["employeeNo"]
            existing = self.persons.get(no)
            if create and existing is not None:
                raise IsapiError(6, "employeeNoAlreadyExist", "employeeNo %s already exists" % no)
            if not create and existing is None:
                raise IsapiError(6, "employeeNoNotExist", "employeeNo %s does not exist" % no)
            now = self.stamp()
            person["addedAt"] = existing.get("addedAt", now) if existing else now
            person["updatedAt"] = now
            self.persons[no] = person
        self.save()

    def delete_users(self, numbers):
        with self.lock:
            removed = [n for n in numbers if self.persons.pop(n, None) is not None]
            for n in numbers:
                self.faces.pop(n, None)
                self.face_meta.pop(n, None)
        self.save()
        return removed

    # ----- faces -------------------------------------------------------------------------------------------------

    def face_refusal(self, no, jpeg):
        """Why the terminal would find no usable face in the photo, or None."""
        if self.config["rejectFaces"] or no in self.config["rejectFacesFor"]:
            return "rejected by the emulator setting rejectFaces"
        if NO_FACE_MARKER in jpeg:
            return "the photo carries the NOFACE marker"
        size = jpeg_size(jpeg)
        if size is None:
            return "not a JPEG image"
        w, h = size
        if min(w, h) < 80:
            return "the image is too small (%dx%d)" % (w, h)
        bpp = len(jpeg) / float(w * h)
        if bpp < self.config["minFaceBytesPerPixel"]:
            return "blank or almost uniform image (%.3f bytes per pixel)" % bpp
        return None

    def set_face(self, no, jpeg, replace, via, check=True):
        """check: apply the terminal's photo rules (off for faces put in by hand through the control API)."""
        with self.lock:
            if no not in self.persons:
                raise IsapiError(6, "employeeNoNotExist", "no person with employeeNo %s for this face" % no)
            if not replace and no in self.faces:
                raise IsapiError(6, "deviceUserAlreadyExistFace", "the person already has a face")
            if len(jpeg) > MAX_FACE_BYTES:
                raise IsapiError(6, "faceDataSizeExceed", "face photo is larger than 200 KB")
            reason = self.face_refusal(no, jpeg) if check else None
            if reason:
                raise IsapiError(6, "faceDataModelingFailed", "face modeling failed: " + reason)
            self.faces[no] = jpeg
            self.face_meta[no] = {"uploadedAt": self.stamp(), "via": via}
        self.save()

    def delete_faces(self, numbers):
        with self.lock:
            for n in numbers:
                self.faces.pop(n, None)
                self.face_meta.pop(n, None)
        self.save()

    # ----- passes ------------------------------------------------------------------------------------------------

    def decide(self, no, door):
        """What the terminal does when this person looks at the camera: (granted, recognised, reason)."""
        with self.lock:
            person = self.persons.get(no)
            if person is None:
                return False, False, "на терминале нет человека %s: лицо не распознано (незнакомец)" % no
            if no not in self.faces:
                return False, False, "у человека %s нет фото на терминале: лицо не распознано (незнакомец)" % no
            valid = person["Valid"]
            now = self.local_naive()
            if valid.get("enable"):
                begin, end = parse_local(valid["beginTime"]), parse_local(valid["endTime"])
                if now < begin:
                    return False, True, "срок действия ещё не начался (с %s, на терминале сейчас %s)" % (
                        valid["beginTime"], now.isoformat())
                if now > end:
                    return False, True, "срок действия истёк (до %s, на терминале сейчас %s)" % (
                        valid["endTime"], now.isoformat())
            if str(door) not in person["doorRight"].split(","):
                return False, True, "нет права на дверь %s (doorRight=%s)" % (door, person["doorRight"])
            return True, True, "в срок действия (%s — %s), право на дверь %s" % (
                valid.get("beginTime") or "без срока", valid.get("endTime") or "без срока", door)

    def build_event(self, minor, no, name, door, pictures, serial=None):
        with self.lock:
            if serial is None:
                serial = self.next_serial
                self.next_serial += 1
        access = {
            "deviceName": self.args.device_name,
            "majorEventType": MAJOR_ACCESS,
            "subEventType": minor,
            "cardReaderKind": 1,
            "cardReaderNo": door,
            "verifyNo": serial,
            "serialNo": serial,
            "currentVerifyMode": "cardOrFace",
            "currentEvent": True,
            "frontSerialNo": max(serial - 1, 0),
            "attendanceStatus": "undefined",
            "label": "",
            "statusValue": 0,
            "mask": "no",
            "helmet": "unknown",
            "picturesNumber": pictures,
            "purePwdVerifyEnable": True,
        }
        if no is not None:
            access["name"] = name or ""
            access["employeeNoString"] = no
            access["userType"] = "normal"
        return {
            "ipAddress": self.args.advertised_ip,
            "portNo": self.args.port,
            "protocol": "HTTP",
            "macAddress": self.args.mac,
            "channelID": 1,
            "dateTime": self.stamp(),
            "activePostCount": 1,
            "eventType": "AccessControllerEvent",
            "eventState": "active",
            "eventDescription": "Access Controller Event",
            "AccessControllerEvent": access,
        }

    def heartbeat_event(self):
        return {
            "ipAddress": self.args.advertised_ip, "portNo": self.args.port, "protocol": "HTTP", "macAddress": self.args.mac,
            "channelID": 1, "dateTime": self.stamp(), "activePostCount": 1, "eventType": "heartBeat",
            "eventState": "active", "eventDescription": "heartBeat",
        }

    def send(self, kind, event, picture, url=None, fmt=None, extra=None):
        """Delivers an event like the terminal and records it in the event log. Returns the log entry."""
        override = bool(url)
        url = url or self.event_url
        fmt = fmt or self.event_format
        entry = {
            "id": uuid.uuid4().hex[:12], "kind": kind, "at": event["dateTime"], "serialNo": event.get("AccessControllerEvent", {}).get("serialNo"),
            "minor": event.get("AccessControllerEvent", {}).get("subEventType"),
            "employeeNo": event.get("AccessControllerEvent", {}).get("employeeNoString"),
            "format": fmt, "pictureBytes": len(picture) if picture else 0, "url": url, "urlOverride": override, "event": event,
            "attempts": [],
        }
        if extra:
            entry.update(extra)
        with self.lock:
            self.events.append(entry)
            del self.events[:-MAX_LOG]
        if not url:
            entry["attempts"].append({"at": self.stamp(), "error": "event URL is not set (HTTP Listening is not configured)"})
            entry["delivered"] = False
        else:
            self._attempt(entry, picture)
            if not entry["delivered"] and self.args.retry_interval > 0:
                with self.lock:
                    self.retry_queue.append({"entry": entry, "picture": picture, "due": time.time() + self.args.retry_interval})
        self.save()
        return entry

    def _attempt(self, entry, picture):
        with self.lock:
            event = dict(entry["event"])
            event["activePostCount"] = len(entry["attempts"]) + 1
        payload = json.dumps(event, ensure_ascii=False).encode("utf-8")
        if entry["format"] == "json":
            body, ctype = payload, "application/json; charset=\"UTF-8\""
        else:
            parts = [("event_log", None, "application/json", payload)]
            if picture:
                parts.append(("Picture", "Picture.jpg", "image/jpeg", picture))
            body, ctype = multipart_body(parts, EVENT_BOUNDARY), "multipart/form-data; boundary=" + EVENT_BOUNDARY
        attempt = {"at": self.stamp()}
        started = time.time()
        try:
            request = urllib.request.Request(entry["url"], data=body, method="POST", headers={
                "Content-Type": ctype, "Accept": "*/*", "User-Agent": "Hikvision-emulator/" + VERSION})
            with NO_REDIRECTS.open(request, timeout=self.args.event_timeout) as response:
                attempt["status"] = response.status
                attempt["body"] = response.read(300).decode("utf-8", "replace")
        except urllib.error.HTTPError as e:
            attempt["status"] = e.code
            try:
                attempt["body"] = e.read(300).decode("utf-8", "replace")
            except Exception:  # noqa: BLE001 - the body is only informative
                attempt["body"] = ""
            if 300 <= e.code < 400:
                attempt["body"] = "redirect to %s (the terminal does not follow redirects)" % e.headers.get("Location")
        except (urllib.error.URLError, OSError) as e:
            attempt["error"] = str(getattr(e, "reason", e))
        attempt["ms"] = int((time.time() - started) * 1000)
        with self.lock:
            entry["attempts"].append(attempt)
            entry["status"] = attempt.get("status")
            entry["delivered"] = attempt.get("status") is not None and 200 <= attempt["status"] < 300
        if not self.args.quiet:
            result = attempt.get("status") or attempt.get("error")
            print("%s  EVENT  %-8s serial=%s minor=%s employeeNo=%s -> %s  %s" % (
                entry["at"][11:19], entry["kind"], entry["serialNo"], entry["minor"], entry["employeeNo"],
                mask_url(entry["url"]), result), flush=True)

    def retry_loop(self):
        while True:
            time.sleep(1)
            with self.lock:
                due = [r for r in self.retry_queue if r["due"] <= time.time()]
            for item in due:
                entry = item["entry"]
                with self.lock:
                    # Like the device's offline buffer: resent to the HTTP Listening URL configured now.
                    if not entry.get("urlOverride") and self.event_url:
                        entry["url"] = self.event_url
                self._attempt(entry, item["picture"])
                with self.lock:
                    if entry["delivered"] or len(entry["attempts"]) >= self.args.retry_max:
                        if item in self.retry_queue:
                            self.retry_queue.remove(item)
                    else:
                        item["due"] = time.time() + self.args.retry_interval
                self.save()

    def heartbeat_loop(self):
        while True:
            time.sleep(self.args.heartbeat)
            if self.event_url:
                self.send("heartbeat", self.heartbeat_event(), None)

    # ----- views -------------------------------------------------------------------------------------------------

    def person_view(self, no, person):
        face = self.faces.get(no)
        view = dict(person)
        view["face"] = None if face is None else dict(
            bytes=len(face), sha1=hashlib.sha1(face).hexdigest()[:12],
            size="%dx%d" % jpeg_size(face) if jpeg_size(face) else None, **self.face_meta.get(no, {}))
        return view

    def state(self, events=50):
        with self.lock:
            return {
                "device": {
                    "model": self.args.model, "serialNumber": self.args.serial, "firmwareVersion": self.args.firmware,
                    "deviceName": self.args.device_name, "macAddress": self.args.mac, "doors": self.args.doors,
                    "timeZone": offset_text(self.tz), "localTime": self.stamp(),
                    "listen": "%s:%d" % (self.args.host, self.args.port), "login": self.args.user,
                    "startedAt": self.started_at.astimezone(self.tz).replace(microsecond=0).isoformat(),
                },
                "config": dict(
                    {k: v for k, v in self.config.items() if k != "password"},
                    eventUrl=self.event_url, eventFormat=self.event_format, stateFile=self.state_file,
                    unsupportedHttpStatus=self.args.unsupported_http, lockAfter=self.args.lock_after,
                    retryInterval=self.args.retry_interval, retryMax=self.args.retry_max, heartbeatSeconds=self.args.heartbeat),
                "persons": [self.person_view(no, p) for no, p in sorted(self.persons.items(), key=lambda kv: kv[0])],
                "faceCount": len(self.faces),
                "events": [{k: v for k, v in e.items() if k != "event"} for e in self.events[-events:]] if events > 0 else [],
                "retryQueue": len(self.retry_queue),
                "requests": self.requests[-events:] if events > 0 else [],
            }


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


NO_REDIRECTS = urllib.request.build_opener(NoRedirect)


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "App-webs/"

    def version_string(self):
        return self.server_version

    @property
    def device(self):
        return self.server.device

    def log_message(self, fmt, *args):  # the device keeps its own request log
        pass

    def do_GET(self):
        self.route("GET")

    def do_POST(self):
        self.route("POST")

    def do_PUT(self):
        self.route("PUT")

    def do_DELETE(self):
        self.route("DELETE")

    # ----- plumbing ----------------------------------------------------------------------------------------------

    def read_body(self):
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            data = bytearray()
            while True:
                size = int(self.rfile.readline().split(b";")[0].strip() or b"0", 16)
                if size == 0:
                    while self.rfile.readline() not in (b"\r\n", b"\n", b""):
                        pass
                    return bytes(data)
                data += self.rfile.read(size)
                self.rfile.readline()
        length = int(self.headers.get("Content-Length") or 0)
        return self.rfile.read(length) if length > 0 else b""

    def reply(self, status, body=b"", ctype="application/json; charset=\"UTF-8\"", headers=None):
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(status)
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def reply_json(self, status, obj):
        self.reply(status, json.dumps(obj, ensure_ascii=False, indent=1))

    def reply_xml(self, status, xml):
        self.reply(status, '<?xml version="1.0" encoding="UTF-8"?>\n' + xml, "application/xml; charset=\"UTF-8\"")

    def client_ip(self):
        return self.client_address[0]

    # ----- routing -----------------------------------------------------------------------------------------------

    def route(self, method):
        split = urllib.parse.urlsplit(self.path)
        path, query = split.path, urllib.parse.parse_qs(split.query)
        body = self.read_body()
        if path == "/emulator" or path.startswith("/emulator/"):
            if self.client_ip() not in ("127.0.0.1", "::1", "::ffff:127.0.0.1"):
                self.reply_json(403, {"error": "the control API is open to localhost only"})
                return
            try:
                Control(self, method, path, query, body).handle()
            except ControlError as e:
                self.reply_json(e.status, {"error": str(e)})
            except Exception as e:  # noqa: BLE001 - report emulator bugs to the caller instead of dropping the connection
                self.reply_json(500, {"error": "%s: %s" % (type(e).__name__, e)})
            return
        if not path.startswith("/ISAPI/"):
            if method == "GET" and path in ("/", "/index.html"):
                self.reply(200, "Hikvision ISAPI emulator %s (%s). Control API: GET /emulator/state\n" % (
                    VERSION, self.device.args.model), "text/plain; charset=utf-8")
            else:
                self.reply(404, "Not Found\n", "text/plain")
            return

        target = self.path
        if self.device.config["offline"]:
            # Unreachable device: the connection drops without an answer.
            self.device.log_request(self.client_ip(), method, target, "-", "offline: connection dropped")
            self.close_connection = True
            return
        if not self.authenticate(method, target):
            return
        json_format = query.get("format", [""])[0].lower() == "json"
        try:
            status, note = Isapi(self, method, path, query, body, json_format).handle()
            self.device.log_request(self.client_ip(), method, target, status, note)
        except IsapiError as e:
            http_status = e.http_status or STATUS_HTTP.get(e.code, 400)
            self.status_reply(e.code, e.sub, e.message, http_status, json_format)
            self.device.log_request(self.client_ip(), method, target, http_status, "%s: %s" % (e.sub, e.message))
        except Exception as e:  # noqa: BLE001 - a device answers 500 on internal errors
            self.status_reply(3, "deviceError", "%s: %s" % (type(e).__name__, e), 500, json_format)
            self.device.log_request(self.client_ip(), method, target, 500, "emulator error %s: %s" % (type(e).__name__, e))

    def status_reply(self, code, sub, message, http_status, json_format):
        error_code = 0 if code == 1 else (code << 28) | (abs(hash(sub)) % 0xFFFF)
        if json_format:
            body = {"requestURL": self.path, "statusCode": code, "statusString": STATUS_STRINGS.get(code, "Error"),
                    "subStatusCode": sub, "errorCode": error_code, "errorMsg": message if code != 1 else "ok"}
            self.reply(http_status, json.dumps(body, ensure_ascii=False))
        else:
            self.reply_xml(http_status, (
                '<ResponseStatus version="2.0" xmlns="%s"><requestURL>%s</requestURL><statusCode>%d</statusCode>'
                '<statusString>%s</statusString><subStatusCode>%s</subStatusCode></ResponseStatus>') % (
                XMLNS, xml_escape(self.path), code, STATUS_STRINGS.get(code, "Error"), xml_escape(sub)))

    def authenticate(self, method, target):
        """HTTP Digest (MD5, qop=auth) like the terminal; a wrong login or password gets 401 with a new challenge."""
        device = self.device
        client = self.client_ip()
        realm = device.args.realm

        def challenge(note, stale=False):
            header = 'Digest qop="auth", realm="%s", nonce="%s", stale="%s"' % (
                realm, device.new_nonce(), "TRUE" if stale else "FALSE")
            body = ('<?xml version="1.0" encoding="UTF-8"?>\n<userCheck><statusValue>401</statusValue>'
                    '<statusString>Unauthorized</statusString></userCheck>')
            self.reply(401, body, "application/xml; charset=\"UTF-8\"", {"WWW-Authenticate": header})
            device.log_request(client, method, target, 401, note)
            return False

        if device.locked(client):
            return challenge("account locked after %d wrong passwords" % device.args.lock_after)
        header = self.headers.get("Authorization", "")
        if not header.lower().startswith("digest "):
            return challenge("challenge" if not header else "only Digest authentication is accepted")
        params = {m.group(1).lower(): m.group(3) if m.group(3) is not None else m.group(4)
                  for m in re.finditer(r'(\w+)\s*=\s*("([^"]*)"|([^\s,]*))', header[7:])}
        nonce_state = device.nonce_state(params.get("nonce", ""))
        if nonce_state == "bad":
            return challenge("unknown nonce")
        algorithm = params.get("algorithm", "MD5").upper()
        hash_fn = {"MD5": hashlib.md5, "MD5-SESS": hashlib.md5, "SHA-256": hashlib.sha256,
                   "SHA-256-SESS": hashlib.sha256}.get(algorithm)
        if hash_fn is None:
            return challenge("unsupported digest algorithm %s" % algorithm)

        def h(text):
            return hash_fn(text.encode("utf-8")).hexdigest()

        username, uri = params.get("username", ""), params.get("uri", "")
        ha1 = h("%s:%s:%s" % (username, realm, device.config["password"]))
        if algorithm.endswith("-SESS"):
            ha1 = h("%s:%s:%s" % (ha1, params.get("nonce", ""), params.get("cnonce", "")))
        ha2 = h("%s:%s" % (method, uri))
        if params.get("qop"):
            expected = h(":".join([ha1, params.get("nonce", ""), params.get("nc", ""), params.get("cnonce", ""),
                                   params.get("qop", ""), ha2]))
        else:
            expected = h("%s:%s:%s" % (ha1, params.get("nonce", ""), ha2))
        if (username != device.args.user or params.get("realm") != realm
                or not hmac.compare_digest(expected, params.get("response", ""))):
            device.auth_failed(client)
            return challenge("wrong login or password")
        if uri != target and urllib.parse.unquote(uri) != urllib.parse.unquote(target):
            return challenge("digest uri does not match the request")
        if nonce_state == "stale":
            return challenge("stale nonce", stale=True)
        device.auth_ok(client)
        return True


def xml_escape(text):
    return (str(text).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('"', "&quot;"))


def xml_text(root, name):
    for el in root.iter():
        if el.tag.split("}")[-1] == name:
            return (el.text or "").strip()
    return None


class Isapi:
    """The ISAPI calls of the terminal. handle() returns (HTTP status, note) or raises IsapiError."""

    def __init__(self, handler, method, path, query, body, json_format):
        self.h, self.method, self.path, self.query, self.body, self.json_format = handler, method, path, query, body, json_format
        self.device = handler.device

    def unsupported(self, what):
        raise IsapiError(4, "notSupport", "%s is not supported by this firmware" % what, self.device.args.unsupported_http)

    def json_body(self):
        try:
            data = json.loads(self.body.decode("utf-8") or "null")
        except (UnicodeDecodeError, ValueError):
            raise IsapiError(5, "badJsonFormat", "the request body is not valid JSON")
        if not isinstance(data, dict):
            raise IsapiError(5, "badJsonFormat", "the request body must be a JSON object")
        return data

    def ok(self, note=""):
        self.h.status_reply(1, "ok", "ok", 200, self.json_format)
        return 200, note

    def handle(self):
        routes = {
            ("GET", "/ISAPI/System/deviceInfo"): self.device_info,
            ("GET", "/ISAPI/System/time"): self.time,
            ("GET", "/ISAPI/System/capabilities"): self.capabilities,
            ("POST", "/ISAPI/AccessControl/UserInfo/Search"): self.user_search,
            ("GET", "/ISAPI/AccessControl/UserInfo/Count"): self.user_count,
            ("POST", "/ISAPI/AccessControl/UserInfo/Record"): lambda: self.user_write(create=True),
            ("PUT", "/ISAPI/AccessControl/UserInfo/Modify"): lambda: self.user_write(create=False),
            ("PUT", "/ISAPI/AccessControl/UserInfo/SetUp"): lambda: self.user_write(create=None),
            ("PUT", "/ISAPI/AccessControl/UserInfo/Delete"): self.user_delete,
            ("PUT", "/ISAPI/AccessControl/UserInfoDetail/Delete"): self.user_detail_delete,
            ("GET", "/ISAPI/AccessControl/UserInfoDetail/DeleteProcess"): self.user_detail_delete_process,
            ("PUT", "/ISAPI/Intelligent/FDLib/FDSetUp"): lambda: self.face_upload(replace=True),
            ("POST", "/ISAPI/Intelligent/FDLib/FaceDataRecord"): lambda: self.face_upload(replace=False),
            ("PUT", "/ISAPI/Intelligent/FDLib/FDSearch/Delete"): self.face_delete,
            ("POST", "/ISAPI/Intelligent/FDLib/FDSearch"): self.face_search,
            ("GET", "/ISAPI/Event/notification/httpHosts"): self.http_hosts_get,
            ("PUT", "/ISAPI/Event/notification/httpHosts"): self.http_hosts_put,
            ("GET", "/ISAPI/Event/notification/httpHosts/1"): self.http_hosts_get,
            ("PUT", "/ISAPI/Event/notification/httpHosts/1"): self.http_hosts_put,
        }
        handler = routes.get((self.method, self.path))
        if handler is None:
            if any(p == self.path for _, p in routes):
                raise IsapiError(4, "methodNotAllowed", "%s is not allowed on %s" % (self.method, self.path), 405)
            raise IsapiError(4, "invalidURL", "unknown ISAPI URL %s" % self.path, 404)
        return handler()

    # ----- system ------------------------------------------------------------------------------------------------

    def device_info(self):
        a = self.device.args
        self.h.reply_xml(200, (
            '<DeviceInfo version="2.0" xmlns="%s"><deviceName>%s</deviceName><deviceID>%s</deviceID><model>%s</model>'
            '<serialNumber>%s</serialNumber><macAddress>%s</macAddress><firmwareVersion>%s</firmwareVersion>'
            '<firmwareReleasedDate>build 240101</firmwareReleasedDate><deviceType>ACS</deviceType>'
            '<subDeviceType>accessControlTerminal</subDeviceType></DeviceInfo>') % (
            XMLNS, xml_escape(a.device_name), uuid.uuid5(uuid.NAMESPACE_OID, a.serial), xml_escape(a.model),
            xml_escape(a.serial), a.mac, xml_escape(a.firmware)))
        return 200, ""

    def time(self):
        if self.device.args.no_time_api:
            self.unsupported("System/time")
        self.h.reply_xml(200, (
            '<Time version="2.0" xmlns="%s"><timeMode>NTP</timeMode><localTime>%s</localTime>'
            '<timeZone>%s</timeZone></Time>') % (XMLNS, self.device.stamp(), posix_tz(self.device.tz)))
        return 200, ""

    def capabilities(self):
        self.h.reply_xml(200, (
            '<DeviceCap version="2.0" xmlns="%s"><isSupportAcsUpdate>true</isSupportAcsUpdate>'
            '<isSupportFDLib>true</isSupportFDLib><isSupportUserInfo>true</isSupportUserInfo></DeviceCap>') % XMLNS)
        return 200, ""

    # ----- persons -----------------------------------------------------------------------------------------------

    def user_search(self):
        cond = self.json_body().get("UserInfoSearchCond")
        if not isinstance(cond, dict) or "searchID" not in cond:
            raise IsapiError(6, "badParameters", "UserInfoSearchCond.searchID is required")
        position = int(cond.get("searchResultPosition", 0) or 0)
        limit = max(1, min(int(cond.get("maxResults", 30) or 30), 30))
        wanted = [e.get("employeeNo") for e in (cond.get("EmployeeNoList") or []) if isinstance(e, dict)]
        with self.device.lock:
            numbers = sorted(self.device.persons) if not wanted else [n for n in wanted if n in self.device.persons]
            found = numbers[position:position + limit]
            users = []
            for n in found:
                p = self.device.persons[n]
                users.append({
                    "employeeNo": n, "name": p["name"], "userType": p["userType"], "closeDelayEnabled": False,
                    "Valid": p["Valid"], "belongGroup": "", "password": "", "doorRight": p["doorRight"],
                    "RightPlan": p["RightPlan"], "maxOpenDoorTime": 0, "openDoorTime": 0, "roomNumber": 0, "floorNumber": 0,
                    "localUIRight": False, "gender": "unknown", "numOfCard": 0, "numOfFP": 0,
                    "numOfFace": 1 if n in self.device.faces else 0,
                })
        more = position + len(found) < len(numbers)
        result = {"searchID": cond["searchID"], "responseStatusStrg": "MORE" if more else ("OK" if found else "NO MATCH"),
                  "numOfMatches": len(found), "totalMatches": len(numbers)}
        if users:
            result["UserInfo"] = users
        self.h.reply_json(200, {"UserInfoSearch": result})
        return 200, "%d match(es)" % len(found)

    def user_count(self):
        with self.device.lock:
            count = {"userNumber": len(self.device.persons), "bindFaceUserNumber": len(self.device.faces),
                     "bindCardUserNumber": 0}
        self.h.reply_json(200, {"UserInfoCount": count})
        return 200, ""

    def user_write(self, create):
        person = self.device.validate_user(self.json_body().get("UserInfo"))
        no = person["employeeNo"]
        if create is None:
            create = no not in self.device.persons
        self.device.store_user(person, create)
        valid = person["Valid"]
        return self.ok("%s %s '%s' %s..%s door %s" % ("added" if create else "updated", no, person["name"],
                                                      valid["beginTime"], valid["endTime"], person["doorRight"]))

    def _employee_list(self, cond):
        items = cond.get("EmployeeNoList") if isinstance(cond, dict) else None
        if not isinstance(items, list) or not items:
            raise IsapiError(6, "badParameters", "EmployeeNoList is required")
        numbers = [str(i.get("employeeNo")) for i in items if isinstance(i, dict) and i.get("employeeNo") is not None]
        if not numbers:
            raise IsapiError(6, "badParameters", "EmployeeNoList has no employeeNo")
        return numbers

    def user_delete(self):
        if self.device.config["detailDeleteOnly"]:
            self.unsupported("UserInfo/Delete")
        numbers = self._employee_list(self.json_body().get("UserInfoDelCond"))
        removed = self.device.delete_users(numbers)
        return self.ok("deleted %s" % (", ".join(removed) or "nobody"))

    def user_detail_delete(self):
        detail = self.json_body().get("UserInfoDetail")
        if not isinstance(detail, dict):
            raise IsapiError(6, "badParameters", "UserInfoDetail is required")
        if detail.get("mode") == "all":
            with self.device.lock:
                numbers = list(self.device.persons)
        elif detail.get("mode") == "byEmployeeNo":
            numbers = self._employee_list(detail)
        else:
            raise IsapiError(6, "badParameters", "UserInfoDetail.mode must be byEmployeeNo or all")
        removed = self.device.delete_users(numbers)
        return self.ok("deleted %s (with faces)" % (", ".join(removed) or "nobody"))

    def user_detail_delete_process(self):
        self.h.reply_json(200, {"UserInfoDetailDeleteProcess": {"status": "success"}})
        return 200, ""

    # ----- faces -------------------------------------------------------------------------------------------------

    def face_upload(self, replace):
        if replace and self.device.config["legacyFirmware"]:
            self.unsupported("FDLib/FDSetUp")
        parts = parse_multipart(self.h.headers.get("Content-Type"), self.body, strict=True)
        record, image = None, None
        for headers, data in parts:
            if headers["name"] == "FaceDataRecord":
                try:
                    record = json.loads(data.decode("utf-8"))
                except (UnicodeDecodeError, ValueError):
                    raise IsapiError(5, "badJsonFormat", "FaceDataRecord is not valid JSON")
            elif headers["name"] in ("img", "FaceImage"):
                image = data
        if not isinstance(record, dict) or image is None:
            raise IsapiError(6, "badParameters", "FaceDataRecord and img parts are required")
        if record.get("faceLibType") != "blackFD" or str(record.get("FDID")) != "1":
            raise IsapiError(6, "badParameters", "only face library FDID 1 (blackFD) exists on this terminal")
        no = record.get("FPID")
        if not isinstance(no, str) or not no:
            raise IsapiError(6, "badParameters", "FPID (employeeNo) is required")
        self.device.set_face(no, image, replace, "FDSetUp" if replace else "FaceDataRecord")
        return self.ok("face of %s stored (%d bytes)" % (no, len(image)))

    def face_delete(self):
        if self.query.get("FDID", [""])[0] != "1" or self.query.get("faceLibType", [""])[0] != "blackFD":
            raise IsapiError(6, "badParameters", "FDID=1&faceLibType=blackFD is required")
        items = self.json_body().get("FPID")
        if not isinstance(items, list) or not items:
            raise IsapiError(6, "badParameters", "FPID list is required")
        numbers = [str(i.get("value")) for i in items if isinstance(i, dict) and i.get("value") is not None]
        self.device.delete_faces(numbers)
        return self.ok("faces deleted: %s" % ", ".join(numbers))

    def face_search(self):
        body = self.json_body()
        position = int(body.get("searchResultPosition", 0) or 0)
        limit = max(1, min(int(body.get("maxResults", 30) or 30), 30))
        fpid = body.get("FPID")
        with self.device.lock:
            numbers = sorted(n for n in self.device.faces if fpid in (None, "", n))
        found = numbers[position:position + limit]
        base = "http://%s:%d" % (self.device.args.advertised_ip, self.device.args.port)
        result = {"searchID": body.get("searchID", ""), "responseStatusStrg": "MORE" if position + len(found) < len(numbers)
                  else ("OK" if found else "NO MATCH"), "numOfMatches": len(found), "totalMatches": len(numbers)}
        if found:
            result["MatchList"] = [{"FPID": n, "faceURL": "%s/emulator/faces/%s" % (base, n), "modelData": ""} for n in found]
        self.h.reply_json(200, result)
        return 200, "%d face(s)" % len(found)

    # ----- event host (HTTP Listening) ---------------------------------------------------------------------------

    def http_hosts_get(self):
        url = self.device.event_url
        if url:
            u = urllib.parse.urlsplit(url)
            host_xml = (
                '<HttpHostNotification><id>1</id><url>%s</url><protocolType>%s</protocolType>'
                '<parameterFormatType>%s</parameterFormatType><addressingFormatType>ipaddress</addressingFormatType>'
                '<ipAddress>%s</ipAddress><portNo>%d</portNo><httpAuthenticationMethod>none</httpAuthenticationMethod>'
                '</HttpHostNotification>') % (
                xml_escape(u.path + ("?" + u.query if u.query else "")), u.scheme.upper(), "JSON", xml_escape(u.hostname or ""),
                u.port or (443 if u.scheme == "https" else 80))
        else:
            host_xml = ('<HttpHostNotification><id>1</id><url></url><protocolType>HTTP</protocolType>'
                        '<parameterFormatType>JSON</parameterFormatType><addressingFormatType>ipaddress</addressingFormatType>'
                        '<ipAddress>0.0.0.0</ipAddress><portNo>80</portNo></HttpHostNotification>')
        self.h.reply_xml(200, '<HttpHostNotificationList version="2.0" xmlns="%s">%s</HttpHostNotificationList>' % (
            XMLNS, host_xml))
        return 200, ""

    def http_hosts_put(self):
        try:
            root = ET.fromstring(self.body.decode("utf-8"))
        except (UnicodeDecodeError, ET.ParseError):
            raise IsapiError(5, "badXmlFormat", "HttpHostNotification XML is malformed")
        path = xml_text(root, "url") or "/"
        host = xml_text(root, "ipAddress") or xml_text(root, "hostName")
        port = xml_text(root, "portNo") or "80"
        scheme = (xml_text(root, "protocolType") or "HTTP").lower()
        if not host or host == "0.0.0.0" or scheme not in ("http", "https") or not port.isdigit():
            raise IsapiError(6, "badParameters", "ipAddress/hostName, portNo and protocolType HTTP(S) are required")
        if not path.startswith("/"):
            path = "/" + path
        self.device.event_url = "%s://%s:%s%s" % (scheme, host, port, path)
        self.device.save()
        return self.ok("event URL set to %s" % mask_url(self.device.event_url))


class ControlError(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status


class Control:
    """Emulator control API (localhost only, no authentication): state, passes, settings."""

    def __init__(self, handler, method, path, query, body):
        self.h, self.method, self.path, self.query, self.body = handler, method, path, query, body
        self.device = handler.device

    def data(self):
        if not self.body:
            return {}
        try:
            data = json.loads(self.body.decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            raise ControlError(400, "the body must be JSON")
        if not isinstance(data, dict):
            raise ControlError(400, "the body must be a JSON object")
        return data

    def handle(self):
        p, m = self.path.rstrip("/"), self.method
        if m == "GET" and p in ("/emulator", "/emulator/state"):
            events = int(self.query.get("events", ["50"])[0])
            return self.h.reply_json(200, self.device.state(events))
        if m == "GET" and p == "/emulator/events":
            with self.device.lock:
                return self.h.reply_json(200, self.device.events[-int(self.query.get("limit", ["50"])[0]):])
        if m == "POST" and p == "/emulator/pass":
            return self.h.reply_json(200, self.pass_(self.data()))
        if m == "POST" and p == "/emulator/stranger":
            return self.h.reply_json(200, self.stranger(self.data()))
        if m == "POST" and p == "/emulator/event":
            return self.h.reply_json(200, self.raw_event(self.data()))
        if m == "POST" and p == "/emulator/heartbeat":
            d = self.data()
            return self.h.reply_json(200, self.result(self.device.send("heartbeat", self.device.heartbeat_event(), None,
                                                                         d.get("url"), d.get("format"))))
        if m == "POST" and p == "/emulator/resend":
            return self.h.reply_json(200, self.resend(self.data()))
        if m in ("POST", "PUT") and p == "/emulator/config":
            return self.h.reply_json(200, self.configure(self.data()))
        if m == "POST" and p == "/emulator/persons":
            return self.h.reply_json(200, self.add_person(self.data()))
        if p.startswith("/emulator/persons/"):
            no = urllib.parse.unquote(p.rsplit("/", 1)[1])
            if m == "DELETE":
                removed = self.device.delete_users([no])
                return self.h.reply_json(200 if removed else 404, {"deleted": removed})
            if m == "GET":
                with self.device.lock:
                    person = self.device.persons.get(no)
                    if person is None:
                        raise ControlError(404, "no person %s" % no)
                    return self.h.reply_json(200, self.device.person_view(no, person))
        if p.startswith("/emulator/faces/"):
            no = urllib.parse.unquote(p.rsplit("/", 1)[1])
            if m == "GET":
                face = self.device.faces.get(no)
                if face is None:
                    raise ControlError(404, "no face for %s" % no)
                return self.h.reply(200, face, "image/jpeg")
            if m == "PUT":
                try:
                    self.device.set_face(no, self.body, True, "emulator control API", check=False)
                except IsapiError as e:
                    raise ControlError(400, "%s: %s" % (e.sub, e.message))
                return self.h.reply_json(200, {"stored": no, "bytes": len(self.body)})
            if m == "DELETE":
                self.device.delete_faces([no])
                return self.h.reply_json(200, {"deleted": no})
        if m == "POST" and p == "/emulator/reset":
            with self.device.lock:
                self.device.persons.clear()
                self.device.faces.clear()
                self.device.face_meta.clear()
                self.device.events.clear()
                self.device.requests.clear()
                self.device.retry_queue.clear()
            self.device.save()
            return self.h.reply_json(200, {"reset": True})
        raise ControlError(404, "unknown control call %s %s" % (m, self.path))

    def result(self, entry):
        with self.device.lock:
            return json.loads(json.dumps(entry))

    def _door(self, d):
        door = int(d.get("door", 1) or 1)
        if not 1 <= door <= self.device.args.doors:
            raise ControlError(400, "door must be 1..%d" % self.device.args.doors)
        return door

    def pass_(self, d):
        no = str(d.get("employeeNo") or "").strip()
        if not no:
            raise ControlError(400, "employeeNo is required")
        door = self._door(d)
        granted, recognised, reason = self.device.decide(no, door)
        force = d.get("force")
        if force not in (None, "", "granted", "denied"):
            raise ControlError(400, "force must be granted or denied")
        if force:
            granted, recognised = force == "granted", True
            reason = "решение задано вручную (%s); по данным терминала: %s" % (force, reason)
        with self.device.lock:
            person = self.device.persons.get(no)
            face = self.device.faces.get(no)
        picture = None
        if d.get("picture", True):
            picture = face or FRAME_JPEG
        if recognised:
            event = self.device.build_event(MINOR_FACE_PASS if granted else MINOR_FACE_FAIL, no,
                                            person["name"] if person else "", door, 1 if picture else 0)
        else:
            event = self.device.build_event(MINOR_FACE_FAIL, None, None, door, 1 if picture else 0)
        entry = self.device.send("pass" if recognised else "stranger", event, picture, d.get("url"), d.get("format"),
                                 {"requested": no, "granted": granted, "reason": reason})
        return self.result(entry)

    def stranger(self, d):
        door = self._door(d)
        picture = FRAME_JPEG if d.get("picture", True) else None
        event = self.device.build_event(MINOR_FACE_FAIL, None, None, door, 1 if picture else 0)
        return self.result(self.device.send("stranger", event, picture, d.get("url"), d.get("format"),
                                            {"granted": False, "reason": "незнакомое лицо"}))

    def raw_event(self, d):
        try:
            minor = int(d["minor"])
        except (KeyError, TypeError, ValueError):
            raise ControlError(400, "minor (subEventType) is required")
        no = d.get("employeeNo")
        no = str(no) if no not in (None, "") else None
        door = self._door(d)
        with self.device.lock:
            person = self.device.persons.get(no) if no else None
        picture = FRAME_JPEG if d.get("picture", False) else None
        serial = d.get("serialNo")
        event = self.device.build_event(minor, no, d.get("name") or (person or {}).get("name", ""), door, 1 if picture else 0,
                                        serial=int(serial) if serial not in (None, "") else None)
        if "major" in d:
            event["AccessControllerEvent"]["majorEventType"] = int(d["major"])
        if d.get("dateTime"):
            event["dateTime"] = str(d["dateTime"])
        return self.result(self.device.send("raw", event, picture, d.get("url"), d.get("format"),
                                            {"granted": minor in (1, 38, 75), "reason": MINOR_NAMES.get(minor, "событие %d" % minor)}))

    def resend(self, d):
        with self.device.lock:
            events = [e for e in self.device.events if e["kind"] != "heartbeat"]
            if d.get("serialNo") is not None:
                events = [e for e in events if e.get("serialNo") == int(d["serialNo"])]
            if not events:
                raise ControlError(404, "no such event to resend")
            original = events[-1]
            no = original.get("employeeNo")
            picture = ((self.device.faces.get(no) if no else None) or FRAME_JPEG) if original.get("pictureBytes") else None
        event = json.loads(json.dumps(original["event"]))
        return self.result(self.device.send("resend", event, picture, d.get("url"), d.get("format") or original.get("format"),
                                            {"granted": original.get("granted"), "reason": "повтор события %s (тот же serialNo)" %
                                             original.get("serialNo")}))

    def configure(self, d):
        dev = self.device
        known = {"eventUrl", "eventFormat", "legacyFirmware", "detailDeleteOnly", "offline", "rejectFaces", "rejectFacesFor",
                 "minFaceBytesPerPixel", "clockSkewSeconds", "timeZone", "password"}
        unknown = set(d) - known
        if unknown:
            raise ControlError(400, "unknown settings: %s" % ", ".join(sorted(unknown)))
        with dev.lock:
            if "eventUrl" in d:
                url = d["eventUrl"] or None
                if url and urllib.parse.urlsplit(url).scheme not in ("http", "https"):
                    raise ControlError(400, "eventUrl must be an http(s) URL")
                dev.event_url = url
            if "eventFormat" in d:
                if d["eventFormat"] not in ("multipart", "json"):
                    raise ControlError(400, "eventFormat must be multipart or json")
                dev.event_format = d["eventFormat"]
            for key in ("legacyFirmware", "detailDeleteOnly", "offline", "rejectFaces"):
                if key in d:
                    dev.config[key] = bool(d[key])
            if "rejectFacesFor" in d:
                dev.config["rejectFacesFor"] = [str(x) for x in (d["rejectFacesFor"] or [])]
            if "minFaceBytesPerPixel" in d:
                dev.config["minFaceBytesPerPixel"] = float(d["minFaceBytesPerPixel"])
            if "clockSkewSeconds" in d:
                dev.config["clockSkewSeconds"] = int(d["clockSkewSeconds"])
            if "timeZone" in d:
                try:
                    dev.tz = parse_offset(str(d["timeZone"]))
                except argparse.ArgumentTypeError as e:
                    raise ControlError(400, str(e))
            if "password" in d:
                if not d["password"]:
                    raise ControlError(400, "password must not be empty")
                dev.config["password"] = str(d["password"])
        dev.save()
        return dev.state(0)["config"] | {"timeZone": offset_text(dev.tz)}

    def add_person(self, d):
        """Adds a person directly on the terminal, as on its own screen or web interface (unknown to the API)."""
        today = self.device.local_naive().date()
        info = {
            "employeeNo": str(d.get("employeeNo") or ""), "name": d.get("name", "Manual person"), "userType": "normal",
            "Valid": {"enable": True, "beginTime": d.get("beginTime") or "%sT00:00:00" % today,
                      "endTime": d.get("endTime") or "%sT23:59:59" % today.replace(year=min(today.year + 1, MAX_YEAR))},
            "doorRight": str(d.get("doorRight", "1")), "RightPlan": [{"doorNo": 1, "planTemplateNo": "1"}],
        }
        try:
            person = self.device.validate_user(info)
            self.device.store_user(person, create=info["employeeNo"] not in self.device.persons)
            if d.get("face", True):
                self.device.set_face(person["employeeNo"], FRAME_JPEG if not d.get("faceBase64") else
                                     base64.b64decode(d["faceBase64"]), True, "emulator control API", check=False)
        except IsapiError as e:
            raise ControlError(400, "%s: %s" % (e.sub, e.message))
        with self.device.lock:
            return self.device.person_view(person["employeeNo"], self.device.persons[person["employeeNo"]])


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, address, handler, device):
        if ":" in address[0]:
            self.address_family = socket.AF_INET6
        super().__init__(address, handler)
        self.device = device


# ----- CLI ---------------------------------------------------------------------------------------------------------


def serve(args):
    if args.min_face_bpp < 0:
        sys.exit("--min-face-bpp must not be negative")
    if not args.advertised_ip:
        args.advertised_ip = "127.0.0.1" if args.host in ("0.0.0.0", "::", "localhost") else args.host
    if not args.mac:
        digest = hashlib.md5(args.serial.encode()).hexdigest()
        args.mac = ":".join(["bc", "ba", "c2"] + [digest[i:i + 2] for i in (0, 2, 4)])
    device = Device(args)
    try:
        server = Server((args.host, args.port), Handler, device)
    except OSError as e:
        sys.exit("cannot listen on %s:%d: %s" % (args.host, args.port, e))
    threading.Thread(target=device.retry_loop, daemon=True).start()
    if args.heartbeat > 0:
        threading.Thread(target=device.heartbeat_loop, daemon=True).start()
    print("Hikvision ISAPI emulator %s: %s %s, firmware %s, time zone %s" % (
        VERSION, args.model, args.serial, args.firmware, offset_text(device.tz)), flush=True)
    print("  ISAPI on http://%s:%d (Digest, login %s), control API http://127.0.0.1:%d/emulator/state" % (
        args.host, args.port, args.user, args.port), flush=True)
    print("  persons: %d, faces: %d, state file: %s, events to: %s" % (
        len(device.persons), len(device.faces), args.state or "none (in memory)", mask_url(device.event_url) or "not set"),
        flush=True)
    flags = [n for n, v in (("legacy firmware (no FDSetUp)", args.legacy_firmware),
                            ("UserInfo/Delete not supported", args.detail_delete_only),
                            ("no System/time", args.no_time_api)) if v]
    if flags:
        print("  firmware quirks: " + ", ".join(flags), flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        device.save()


def call(args, method, path, payload=None):
    url = "http://127.0.0.1:%d%s" % (args.port, path)
    data = None if payload is None else json.dumps(payload).encode()
    request = urllib.request.Request(url, data=data, method=method, headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            return json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        try:
            message = json.loads(e.read().decode("utf-8")).get("error")
        except ValueError:
            message = e.reason
        sys.exit("emulator answered %d: %s" % (e.code, message))
    except (urllib.error.URLError, OSError) as e:
        sys.exit("no emulator on port %d (%s). Start it with: python3 emulator.py serve --port %d ..." % (
            args.port, getattr(e, "reason", e), args.port))


def print_event(result, as_json):
    if as_json:
        print(json.dumps(result, ensure_ascii=False, indent=1))
        return
    access = result["event"].get("AccessControllerEvent", {})
    minor = access.get("subEventType")
    verdict = {True: "ПРОХОД РАЗРЕШЁН", False: "ОТКАЗ"}.get(result.get("granted"), "СОБЫТИЕ")
    print("%s  (%s, minor %s%s)" % (verdict, result["kind"], minor, ", " + MINOR_NAMES[minor] if minor in MINOR_NAMES else ""))
    if result.get("reason"):
        print("  причина: %s" % result["reason"])
    print("  serialNo %s, employeeNo %s, время терминала %s, фото %d байт, формат %s" % (
        access.get("serialNo", "-"), access.get("employeeNoString", "нет"), result["at"], result["pictureBytes"],
        result["format"]))
    attempt = result["attempts"][-1] if result["attempts"] else {}
    target = mask_url(result.get("url")) or "адрес не задан"
    if "status" in attempt:
        print("  отправлено на %s -> HTTP %s %s" % (target, attempt["status"], (attempt.get("body") or "").strip()[:120]))
    else:
        print("  НЕ доставлено на %s: %s" % (target, attempt.get("error")))
    if not result.get("delivered"):
        sys.exit(2)


def print_state(state):
    d, c = state["device"], state["config"]
    print("%s %s, прошивка %s, %s, время терминала %s (UTC%s)" % (
        d["model"], d["serialNumber"], d["firmwareVersion"], d["listen"], d["localTime"], d["timeZone"]))
    print("События -> %s (%s)" % (mask_url(c["eventUrl"]) or "адрес не задан", c["eventFormat"]))
    quirks = [k for k in ("legacyFirmware", "detailDeleteOnly", "offline", "rejectFaces") if c.get(k)]
    if quirks or c.get("rejectFacesFor"):
        print("Режимы: %s %s" % (", ".join(quirks), ("rejectFacesFor=" + ",".join(c["rejectFacesFor"])) if c.get("rejectFacesFor") else ""))
    print("\nЛюди на терминале: %d, с фото: %d" % (len(state["persons"]), state["faceCount"]))
    for p in state["persons"]:
        v = p["Valid"]
        face = p["face"]
        print("  %-8s %-32s %s .. %s  дверь %s  фото: %s" % (
            p["employeeNo"], p["name"], v.get("beginTime") if v.get("enable") else "без срока",
            v.get("endTime") if v.get("enable") else "", p["doorRight"],
            "%d байт %s" % (face["bytes"], face.get("size") or "") if face else "нет"))
    if state["events"]:
        print("\nПоследние события:")
        for e in state["events"]:
            last = e["attempts"][-1] if e["attempts"] else {}
            print("  %s  %-9s serial=%-4s minor=%-3s employeeNo=%-8s -> %s" % (
                e["at"], e["kind"], e.get("serialNo") or "-", e.get("minor") or "-", e.get("employeeNo") or "-",
                last.get("status") or last.get("error")))
    if state["requests"]:
        print("\nПоследние запросы ISAPI:")
        for r in state["requests"][-15:]:
            print("  %s  %-6s %-60s %s %s" % (r["at"][11:19], r["method"], r["path"][:60], r["status"], r.get("note", "")))


def main(argv=None):
    parser = argparse.ArgumentParser(prog="emulator.py", description="Hikvision ISAPI face terminal emulator (DS-K1T343MFWX).")
    sub = parser.add_subparsers(dest="command", required=True)

    s = sub.add_parser("serve", help="start the terminal")
    s.add_argument("--port", type=int, required=True, help="port for ISAPI and the /emulator control API")
    s.add_argument("--host", default="127.0.0.1", help="address to listen on (default 127.0.0.1; 0.0.0.0 for the network)")
    s.add_argument("--user", default="admin", help="device login (default admin)")
    s.add_argument("--password", required=True, help="device password")
    s.add_argument("--state", help="JSON file to keep persons, faces and settings across restarts (default: memory only)")
    s.add_argument("--fresh", action="store_true", help="ignore what --state holds and start empty")
    s.add_argument("--event-url", help="HTTP Listening URL the events go to (the 'Адрес для событий' of the terminal)")
    s.add_argument("--event-format", choices=("multipart", "json"), default="multipart",
                   help="multipart: event_log JSON + Picture (default, like the device); json: plain JSON body")
    s.add_argument("--legacy-firmware", action="store_true", help="old firmware: no FDSetUp, faces via FaceDataRecord")
    s.add_argument("--detail-delete-only", action="store_true",
                   help="new firmware: UserInfo/Delete not supported, persons are deleted via UserInfoDetail/Delete")
    s.add_argument("--no-time-api", action="store_true", help="firmware without /ISAPI/System/time")
    s.add_argument("--unsupported-http", type=int, choices=(403, 404), default=403,
                   help="HTTP status of 'notSupport' answers (default 403 with statusCode 4, as ISAPI specifies)")
    s.add_argument("--model", default="DS-K1T343MFWX")
    s.add_argument("--serial", default=None, help="serial number (default derived from the port)")
    s.add_argument("--firmware", default="V3.15.0")
    s.add_argument("--device-name", default="Access Controller")
    s.add_argument("--realm", default=None, help="Digest realm (default 'DS-K1T343MFWX')")
    s.add_argument("--doors", type=int, default=1, help="number of doors (default 1)")
    s.add_argument("--tz", type=parse_offset, default=parse_offset("+05:00"), help="device time zone (default +05:00)")
    s.add_argument("--clock-skew", type=int, default=0, help="seconds the device clock is ahead (negative: behind)")
    s.add_argument("--min-face-bpp", type=float, default=0.03,
                   help="refuse photos with fewer JPEG bytes per pixel as blank (default 0.03; 0 switches it off)")
    s.add_argument("--lock-after", type=int, default=0, help="lock the account after N wrong passwords (default off)")
    s.add_argument("--lock-minutes", type=int, default=30)
    s.add_argument("--retry-interval", type=int, default=15, help="seconds between resends of an undelivered event (0: off)")
    s.add_argument("--retry-max", type=int, default=5, help="delivery attempts per event")
    s.add_argument("--event-timeout", type=int, default=10)
    s.add_argument("--heartbeat", type=int, default=0, help="send a heartBeat event every N seconds (default off)")
    s.add_argument("--advertised-ip", default=None, help="ipAddress written in events (default the listen address)")
    s.add_argument("--mac", default=None)
    s.add_argument("--quiet", action="store_true", help="do not print requests and events")

    def client(name, help_text):
        p = sub.add_parser(name, help=help_text)
        p.add_argument("--port", type=int, required=True, help="port of the running emulator")
        p.add_argument("--json", action="store_true", help="print the raw JSON answer")
        return p

    p = client("pass", "a person looks at the camera: granted or denied like the device, event sent to the API")
    p.add_argument("employee_no", help="employeeNo on the terminal (the client's access number)")
    p.add_argument("--door", type=int, default=1)
    p.add_argument("--force", choices=("granted", "denied"), help="override the decision (terminal not synced yet, etc.)")
    p.add_argument("--no-picture", action="store_true", help="send the event without the captured picture")
    p.add_argument("--to", help="send this event to another URL instead of the configured one")
    p.add_argument("--format", choices=("multipart", "json"))

    p = client("stranger", "an unknown face: denied, event without a person")
    p.add_argument("--door", type=int, default=1)
    p.add_argument("--no-picture", action="store_true")
    p.add_argument("--to")
    p.add_argument("--format", choices=("multipart", "json"))

    p = client("event", "send a raw access event (any minor code)")
    p.add_argument("--minor", type=int, required=True, help="subEventType: 75 face ok, 76 face fail, 1 card ok, 9 card expired")
    p.add_argument("--employee-no")
    p.add_argument("--major", type=int)
    p.add_argument("--serial-no", type=int, help="serialNo to use (default: next number)")
    p.add_argument("--date-time", help="dateTime as sent, e.g. 2026-11-26T09:00:00+05:00")
    p.add_argument("--picture", action="store_true")
    p.add_argument("--door", type=int, default=1)
    p.add_argument("--to")
    p.add_argument("--format", choices=("multipart", "json"))

    p = client("resend", "send an earlier event again with the same serialNo (as the device does after a failure)")
    p.add_argument("--serial-no", type=int, help="default: the last event")
    p.add_argument("--to")

    p = client("heartbeat", "send a heartBeat event")
    p.add_argument("--to")

    p = client("state", "show persons, faces, settings and the last events and requests")
    p.add_argument("--events", type=int, default=15)

    p = client("config", "change settings of the running emulator")
    p.add_argument("--event-url", help="HTTP Listening URL; '' clears it")
    p.add_argument("--event-format", choices=("multipart", "json"))
    for flag in ("legacy-firmware", "detail-delete-only", "offline", "reject-faces"):
        p.add_argument("--" + flag, choices=("on", "off"))
    p.add_argument("--reject-faces-for", help="comma-separated employeeNo whose next photos are refused ('' clears)")
    p.add_argument("--min-face-bpp", type=float)
    p.add_argument("--clock-skew", type=int)
    p.add_argument("--tz")
    p.add_argument("--password", help="change the device password (to test a wrong password in the admin panel)")

    p = client("add-person", "add a person directly on the terminal (unknown to the API), with a placeholder face")
    p.add_argument("employee_no")
    p.add_argument("--name", default="Manual person")
    p.add_argument("--begin", help="YYYY-MM-DDTHH:MM:SS (default today 00:00)")
    p.add_argument("--end", help="YYYY-MM-DDTHH:MM:SS (default a year later)")
    p.add_argument("--no-face", action="store_true")

    p = client("delete-person", "delete a person (and the face) on the terminal")
    p.add_argument("employee_no")

    client("reset", "delete all persons, faces and logs")

    args = parser.parse_args(argv)
    if args.command == "serve":
        args.event_format_given = any(a == "--event-format" or a.startswith("--event-format=") for a in (argv or sys.argv[1:]))
        if args.serial is None:
            args.serial = "DS-K1T343MFWX20240101AAWRF%08d" % args.port
        if args.realm is None:
            args.realm = args.model
        return serve(args)

    if args.command == "pass":
        r = call(args, "POST", "/emulator/pass", {"employeeNo": args.employee_no, "door": args.door, "force": args.force,
                                                  "picture": not args.no_picture, "url": args.to, "format": args.format})
        return print_event(r, args.json)
    if args.command == "stranger":
        r = call(args, "POST", "/emulator/stranger", {"door": args.door, "picture": not args.no_picture, "url": args.to,
                                                      "format": args.format})
        return print_event(r, args.json)
    if args.command == "event":
        payload = {"minor": args.minor, "employeeNo": args.employee_no, "door": args.door, "picture": args.picture,
                   "url": args.to, "format": args.format, "serialNo": args.serial_no, "dateTime": args.date_time}
        if args.major is not None:
            payload["major"] = args.major
        return print_event(call(args, "POST", "/emulator/event", payload), args.json)
    if args.command == "resend":
        return print_event(call(args, "POST", "/emulator/resend", {"serialNo": args.serial_no, "url": args.to}), args.json)
    if args.command == "heartbeat":
        return print_event(call(args, "POST", "/emulator/heartbeat", {"url": args.to}), args.json)
    if args.command == "state":
        state = call(args, "GET", "/emulator/state?events=%d" % args.events)
        return print(json.dumps(state, ensure_ascii=False, indent=1)) if args.json else print_state(state)
    if args.command == "config":
        payload = {}
        if args.event_url is not None:
            payload["eventUrl"] = args.event_url
        if args.event_format:
            payload["eventFormat"] = args.event_format
        for flag, key in (("legacy_firmware", "legacyFirmware"), ("detail_delete_only", "detailDeleteOnly"),
                          ("offline", "offline"), ("reject_faces", "rejectFaces")):
            if getattr(args, flag):
                payload[key] = getattr(args, flag) == "on"
        if args.reject_faces_for is not None:
            payload["rejectFacesFor"] = [x.strip() for x in args.reject_faces_for.split(",") if x.strip()]
        if args.min_face_bpp is not None:
            payload["minFaceBytesPerPixel"] = args.min_face_bpp
        if args.clock_skew is not None:
            payload["clockSkewSeconds"] = args.clock_skew
        if args.tz:
            payload["timeZone"] = args.tz
        if args.password:
            payload["password"] = args.password
        r = call(args, "POST", "/emulator/config", payload)
        if "eventUrl" in r:
            r["eventUrl"] = r["eventUrl"] if args.json else mask_url(r["eventUrl"])
        return print(json.dumps(r, ensure_ascii=False, indent=1))
    if args.command == "add-person":
        r = call(args, "POST", "/emulator/persons", {"employeeNo": args.employee_no, "name": args.name, "beginTime": args.begin,
                                                     "endTime": args.end, "face": not args.no_face})
        return print(json.dumps(r, ensure_ascii=False, indent=1))
    if args.command == "delete-person":
        return print(json.dumps(call(args, "DELETE", "/emulator/persons/" + urllib.parse.quote(args.employee_no)), ensure_ascii=False))
    if args.command == "reset":
        return print(json.dumps(call(args, "POST", "/emulator/reset", {}), ensure_ascii=False))
    return None


if __name__ == "__main__":
    main()
