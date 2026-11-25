"""Bounded JSON-RPC stream framing from contract 13."""

from __future__ import annotations

import json
import math
import re

MAX_HEADER = 8192
MAX_BODY = 8 * 1024 * 1024
SEPARATOR = b"\r\n\r\n"


class FramingError(ValueError):
    pass


class JSONError(ValueError):
    pass


def _pairs(pairs):
    value = {}
    for key, item in pairs:
        if key in value:
            raise JSONError("Duplicate JSON key.")
        value[key] = item
    return value


def _reject_nonfinite(_):
    raise JSONError("Nonfinite JSON number.")


def _validate_json(value, depth=0):
    if depth > 64:
        raise JSONError("JSON nesting exceeds the worker limit.")
    if isinstance(value, str):
        value.encode("utf-8", "strict")
    elif isinstance(value, list):
        for item in value:
            _validate_json(item, depth + 1)
    elif isinstance(value, dict):
        for key, item in value.items():
            key.encode("utf-8", "strict")
            _validate_json(item, depth + 1)
    elif isinstance(value, float) and not math.isfinite(value):
        raise JSONError("Nonfinite JSON number.")


def unpack(body):
    try:
        value = json.loads(
            body.decode("utf-8", "strict"),
            object_pairs_hook=_pairs,
            parse_constant=_reject_nonfinite,
        )
        _validate_json(value)
        return value
    except (ValueError, RecursionError, UnicodeError) as error:
        raise JSONError("Invalid JSON-RPC body.") from error


def pack(message):
    body = json.dumps(message, ensure_ascii=False, allow_nan=False, separators=(",", ":")).encode("utf-8")
    if len(body) > MAX_BODY:
        raise FramingError("Result exceeds maximum JSON body size.")
    return f"Content-Length: {len(body)}\r\n\r\n".encode("ascii") + body


class FrameDecoder:
    """Feed arbitrary chunks and return complete decoded JSON-RPC messages."""

    def __init__(self):
        self.buffer = bytearray()
        self.body_size = None

    @staticmethod
    def _size(header):
        lengths = []
        has_type = False
        for line in header.split(b"\r\n"):
            key, sep, raw = line.partition(b":")
            value = raw.strip(b" \t")
            if not sep:
                raise FramingError("Invalid JSON-RPC header.")
            if key.lower() == b"content-length" and re.fullmatch(rb"[0-9]{1,8}", value):
                lengths.append(int(value))
            elif key.lower() == b"content-type" and not has_type and re.fullmatch(
                rb"application/json(?:[ \t]*;[ \t]*charset[ \t]*=[ \t]*utf-8)?",
                value, flags=re.IGNORECASE,
            ):
                has_type = True
            else:
                raise FramingError("Unknown, duplicate, or invalid JSON-RPC header.")
        if len(lengths) != 1 or not 1 <= lengths[0] <= MAX_BODY:
            raise FramingError("Invalid content length.")
        return lengths[0]

    def feed(self, chunk):
        self.buffer.extend(chunk)
        complete = []
        while True:
            if self.body_size is None:
                end = self.buffer.find(SEPARATOR)
                if end == -1:
                    if len(self.buffer) > MAX_HEADER + len(SEPARATOR) - 1:
                        raise FramingError("JSON-RPC header exceeds maximum length.")
                    break
                if end > MAX_HEADER:
                    raise FramingError("JSON-RPC header exceeds maximum length.")
                self.body_size = self._size(bytes(self.buffer[:end]))
                del self.buffer[:end + len(SEPARATOR)]
            if len(self.buffer) < self.body_size:
                break
            parsed = bytes(self.buffer[: self.body_size])
            del self.buffer[: self.body_size]
            self.body_size = None
            complete.append(unpack(parsed))
        return complete

    def finish(self):
        if self.buffer or self.body_size is not None:
            raise FramingError("EOF with an incomplete RPC frame.")
