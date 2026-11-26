"""Private, framed P0/P1 worker process. Standard output is protocol only."""

from collections import OrderedDict
from dataclasses import dataclass, field
from pathlib import Path
from threading import Event, Lock, Thread
import argparse
import platform
import queue
import sys
import time

from .artifacts import ArtifactAccess
from .contracts import (
    ENGINE, SCHEMA, WorkerError, fields, integer, require, scope, text, uid, version,
)
from .mask_track import track_masks, tracking_available
from .planner import ADAPTER_ID, LABEL, propose
from .preference_job import train_preference
from .protocol import FrameDecoder, FramingError, JSONError, MAX_BODY, pack
from .reference import fit
from .retrieval import describe, retrieve
from .shots import analyze_shots, shot_histograms

WORKER_BUILD = "tg-analysis-p0p1-1"
HANDLERS = {
    "analysis.describe": (describe, 120),
    "analysis.retrieve": (retrieve, 120),
    "analysis.shot_histograms": (shot_histograms, 600),
    "analysis.shots": (analyze_shots, 600),
    "mask.track": (track_masks, 600),
    "reference.fit": (fit, 60),
    "planner.propose": (propose, 60),
    "preference.train": (train_preference, 120),
}
QUEUE_LIMIT = 8
RECENT_LIMIT = 4096


@dataclass
class Computation:
    rpc_id: str
    method: str
    scope: dict
    payload: dict
    deadline: float
    cancellation: Event = field(default_factory=Event)

    def check_cancel(self):
        require(not self.cancellation.is_set(), "The analysis attempt was cancelled.", "E_CANCELLED")
        require(time.monotonic() <= self.deadline, "The analysis attempt exceeded its deadline.",
                "E_RESOURCE_LIMIT", subcode="DEADLINE_EXCEEDED", retryable=True, user_action="retry")


class Worker:
    def __init__(self, staging_root, output):
        self.root = staging_root
        self.output = output
        self.output_lock = Lock()
        self.state_lock = Lock()
        self.negotiated = False
        self.reply_limit = MAX_BODY
        self.recent_requests = OrderedDict()
        self.active = {}
        self.terminal = OrderedDict()
        self.queue = queue.Queue(QUEUE_LIMIT)

    def _send(self, message):
        payload = pack({"jsonrpc": "2.0", **message})
        header, _, body = payload.partition(b"\r\n\r\n")
        if len(body) > self.reply_limit:
            raise WorkerError("E_RESOURCE_LIMIT", "Analysis response exceeds the negotiated message limit.")
        with self.output_lock:
            self.output.write(payload)
            self.output.flush()

    def _reply(self, identifier, result):
        self._send({"id": identifier, "result": result})

    def _failure(self, identifier, error, job_id=None):
        self._send({"id": identifier, "error": error.payload(job_id)})

    def _protocol_failure(self, identifier, code, message):
        self._send({"id": identifier, "error": {"code": code, "message": message}})

    def _hello(self, params):
        require(not self.negotiated, "The worker has already negotiated this connection.",
                "E_CONFLICT")
        fields(params, {"protocol_version", "app_build", "supported_schema_versions", "operation_version",
                        "capability_limit"})
        require(params["protocol_version"] == SCHEMA and params["operation_version"] == ENGINE,
                "Worker protocol or engine version is incompatible.", "E_VERSION")
        text(params["app_build"], 256)
        schemas = params["supported_schema_versions"]
        require(type(schemas) is list and SCHEMA in schemas and len(schemas) <= 16
                and all(type(name) is str for name in schemas),
                "No compatible worker schema version was advertised.", "E_VERSION")
        limit = integer(params["capability_limit"], 1024, MAX_BODY)
        self.reply_limit = limit
        self.negotiated = True
        return {
            "schema_version": SCHEMA, "protocol_version": SCHEMA,
            "worker_build": WORKER_BUILD, "python_runtime": platform.python_version(),
            "supported_schema_versions": [SCHEMA], "operation_version": ENGINE,
            "adapter_capabilities": {
                "methods": sorted(method for method in HANDLERS if method != "mask.track" or tracking_available()),
                "recorded_planner": {"adapter_id": ADAPTER_ID, "is_mock": True, "label": LABEL},
            },
            "maximum_message_bytes": limit,
        }

    def _cancel(self, params):
        fields(params, {"schema_version", "job_id", "attempt_id", "reason"})
        version(params["schema_version"])
        key = (uid(params["job_id"]), uid(params["attempt_id"]))
        text(params["reason"], 128)
        with self.state_lock:
            attempt = self.active.get(key)
            already_terminal = key in self.terminal
            if attempt is not None:
                attempt.cancellation.set()
        return {"schema_version": SCHEMA, "acknowledged": attempt is not None or already_terminal,
                "already_terminal": already_terminal}

    def dispatch(self, message):
        if type(message) is not dict:
            self._protocol_failure(None, -32600, "Expected one JSON-RPC request object.")
            return
        identifier = message.get("id")
        try:
            uid(identifier)
        except WorkerError:
            self._protocol_failure(None, -32600, "A request must have a UUIDv7 id.")
            return
        if identifier in self.recent_requests:
            raise FramingError("Duplicate request ID on the connection.")
        self.recent_requests[identifier] = None
        if len(self.recent_requests) > RECENT_LIMIT:
            self.recent_requests.popitem(last=False)
        if set(message) != {"jsonrpc", "id", "method", "params"} or message["jsonrpc"] != "2.0":
            self._protocol_failure(identifier, -32600, "Invalid JSON-RPC envelope.")
            return
        method, params = message["method"], message["params"]
        if type(method) is not str or type(params) is not dict:
            self._protocol_failure(identifier, -32602, "Expected a method string and parameters object.")
            return
        scope_value = None
        try:
            if method == "worker.hello":
                self._reply(identifier, self._hello(params))
                return
            require(self.negotiated, "Negotiate a compatible worker connection first.", "E_VERSION")
            if method == "worker.cancel":
                self._reply(identifier, self._cancel(params))
                return
            if method not in HANDLERS:
                self._protocol_failure(identifier, -32601, "Worker method is unavailable.")
                return
            fields(params, {"schema_version", "scope", "payload"})
            version(params["schema_version"])
            scope_value = scope(params["scope"], method)
            payload = params["payload"]
            _, timeout = HANDLERS[method]
            if method == "planner.propose" and isinstance(payload, dict):
                context = payload.get("context")
                budget = context.get("budget") if isinstance(context, dict) else None
                if isinstance(budget, dict) and type(budget.get("deadline_ms")) is int:
                    timeout = min(timeout, max(0, budget["deadline_ms"]) / 1000)
            attempt = Computation(identifier, method, scope_value, payload, time.monotonic() + timeout)
            key = (scope_value["job_id"], scope_value["attempt_id"])
            with self.state_lock:
                require(key not in self.active and key not in self.terminal, "An attempt ID can only be submitted once.",
                        "E_CONFLICT")
                try:
                    self.queue.put_nowait(attempt)
                except queue.Full as error:
                    raise WorkerError("E_RESOURCE_LIMIT", "The analysis worker queue is full.",
                                      subcode="WORKER_BUSY", retryable=True, user_action="retry") from error
                self.active[key] = attempt
        except WorkerError as error:
            self._failure(identifier, error, None if scope_value is None else scope_value["job_id"])

    def compute(self):
        while (attempt := self.queue.get()) is not None:
            job_id = attempt.scope["job_id"]
            key = (job_id, attempt.scope["attempt_id"])
            try:
                attempt.check_cancel()
                handler, _ = HANDLERS[attempt.method]
                access = ArtifactAccess(self.root, attempt.scope)
                self._send({
                    "method": "worker.progress",
                    "params": {"job_id": job_id, "attempt_id": key[1], "event_sequence": "1",
                               "stage": "compute", "completed_units": "0", "total_units": None,
                               "label": "Analysis started"},
                })
                result = handler(attempt.payload, attempt.scope, access, attempt.check_cancel)
                error = None
            except WorkerError as failure:
                error = failure
                result = None
            except Exception:
                # An unexpected derivative or library failure must not reveal private paths,
                # pixel data, content, or diagnostic stack traces on either pipe.
                error = WorkerError("E_INTERNAL", "The analysis method could not complete.")
                result = None
            with self.state_lock:
                if attempt.cancellation.is_set():
                    error = WorkerError("E_CANCELLED", "The analysis attempt was cancelled.")
                self.active.pop(key)
                self.terminal[key] = None
                if len(self.terminal) > RECENT_LIMIT:
                    self.terminal.popitem(last=False)
            try:
                if error is None:
                    self._reply(attempt.rpc_id, result)
                else:
                    self._failure(attempt.rpc_id, error, job_id)
            except WorkerError as failure:
                self._failure(attempt.rpc_id, failure, job_id)

    def serve(self, source):
        decoder = FrameDecoder()
        thread = Thread(target=self.compute, name="themegrade-computation", daemon=True)
        thread.start()
        try:
            while chunk := source.read1(65536):
                for message in decoder.feed(chunk):
                    self.dispatch(message)
            decoder.finish()
        except JSONError:
            self._protocol_failure(None, -32700, "Invalid JSON-RPC body.")
            return 2
        except (FramingError, BrokenPipeError):
            print("ThemeGrade worker connection ended because framing was invalid.", file=sys.stderr)
            return 2
        self.queue.put(None)
        thread.join()
        return 0


def main():
    parser = argparse.ArgumentParser(description="ThemeGrade private analysis worker")
    parser.add_argument("--staging-root", required=True, type=Path)
    args = parser.parse_args()
    if not args.staging_root.is_absolute() or not args.staging_root.is_dir():
        parser.error("staging root must be an absolute existing directory")
    return Worker(args.staging_root, sys.stdout.buffer).serve(sys.stdin.buffer)


if __name__ == "__main__":
    sys.exit(main())
