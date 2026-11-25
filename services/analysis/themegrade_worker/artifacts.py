"""Allowlisted staging I/O under native-owned attempt directories."""

from contextlib import ExitStack, contextmanager
from hashlib import sha256
import os
import re
import stat

from .contracts import SCHEMA, WorkerError, decimal, digest, fields, require, uid, version
from .protocol import JSONError, unpack

MAX_DERIVATIVE = 512 * 1024 * 1024
MAX_STAGING = 4 * 1024 * 1024 * 1024
MAX_MANIFEST = 256 * 1024
ROLES = {"source", "preview", "reference", "mask", "descriptor", "manifest", "proposal", "metrics", "model"}
DIRECTORY_FLAGS = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
FILE_FLAGS = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC


def _parts(relative_path):
    require(isinstance(relative_path, str) and 1 <= len(relative_path.encode("utf-8")) <= 1024,
            "Artifact path is invalid.", "E_OUT_OF_SCOPE")
    require("\0" not in relative_path and "\\" not in relative_path and ":" not in relative_path,
            "Artifact path is invalid.", "E_OUT_OF_SCOPE")
    segments = relative_path.split("/")
    require(all(part not in ("", ".", "..") for part in segments),
            "Artifact path is outside the authorized subtree.", "E_OUT_OF_SCOPE")
    return segments


@contextmanager
def _opened(path, flags, *, dir_fd=None):
    handle = os.open(path, flags, dir_fd=dir_fd)
    try:
        yield handle
    finally:
        os.close(handle)


def artifact_ref(value):
    fields(value, {"sha256", "relative_path", "byte_length", "media_type", "role"})
    digest(value["sha256"])
    _parts(value["relative_path"])
    decimal(value["byte_length"], 1)
    require(type(value["role"]) is str and value["role"] in ROLES, "Artifact role is unsupported.")
    require(
        isinstance(value["media_type"], str)
        and re.fullmatch(r"[a-z0-9][a-z0-9.+-]{0,63}/[a-z0-9][a-z0-9.+-]{0,95}", value["media_type"]),
        "Artifact media type is invalid.",
    )
    return value


class ArtifactAccess:
    """Open a file using no-follow relative descriptors at every path component."""

    def __init__(self, root, scope):
        self.root = root
        self.job_id = uid(scope["job_id"])
        self.attempt_id = uid(scope["attempt_id"])
        self._authorized = None
        self._limit = MAX_DERIVATIVE

    @contextmanager
    def _open_file(self, relative_path):
        segments = _parts(relative_path)
        try:
            with ExitStack() as stack:
                descriptor = stack.enter_context(_opened(self.root, DIRECTORY_FLAGS))
                for name in (self.job_id, self.attempt_id, *segments[:-1]):
                    descriptor = stack.enter_context(_opened(name, DIRECTORY_FLAGS, dir_fd=descriptor))
                file = stack.enter_context(_opened(segments[-1], FILE_FLAGS, dir_fd=descriptor))
                metadata = os.fstat(file)
                require(stat.S_ISREG(metadata.st_mode), "Artifact does not refer to a regular file.", "E_OUT_OF_SCOPE")
                yield file, metadata.st_size
        except OSError as error:
            raise WorkerError("E_IO", "An authorized staged artifact could not be opened.") from error

    def _load_manifest(self):
        try:
            with self._open_file("capability.json") as (handle, size):
                require(0 < size <= MAX_MANIFEST, "Capability manifest is too large.", "E_RESOURCE_LIMIT")
                with os.fdopen(os.dup(handle), "rb") as stream:
                    manifest = unpack(stream.read(MAX_MANIFEST + 1))
        except JSONError as error:
            raise WorkerError("E_SCHEMA", "Capability manifest could not be decoded.") from error
        fields(manifest, {"schema_version", "readable_artifacts", "writable_subtree"},
               {"total_byte_limit", "derivative_byte_limit"})
        version(manifest["schema_version"])
        _parts(manifest["writable_subtree"])
        derivative_limit = manifest.get("derivative_byte_limit", str(MAX_DERIVATIVE))
        self._limit = decimal(derivative_limit, 1, MAX_STAGING)
        total_limit = decimal(manifest.get("total_byte_limit", str(MAX_STAGING)), 1, MAX_STAGING)
        refs = manifest["readable_artifacts"]
        require(type(refs) is list and len(refs) <= 2048, "Capability manifest exceeds artifact limit.", "E_RESOURCE_LIMIT")
        refs_by_path = {}
        total = 0
        for ref in refs:
            artifact_ref(ref)
            require(ref["relative_path"] not in refs_by_path, "Duplicate staged path in capability manifest.")
            size = decimal(ref["byte_length"], 1)
            require(size <= self._limit, "Staged derivative exceeds its limit.", "E_RESOURCE_LIMIT")
            total += size
            refs_by_path[ref["relative_path"]] = ref
        require(total <= total_limit, "Staging budget exceeded.", "E_RESOURCE_LIMIT")
        self._authorized = refs_by_path

    def read(self, reference, *, expected_size, media_type, roles, limit=MAX_DERIVATIVE):
        artifact_ref(reference)
        require(reference["media_type"] == media_type and reference["role"] in roles,
                "Artifact role or type is outside this method's scope.", "E_OUT_OF_SCOPE")
        if self._authorized is None:
            self._load_manifest()
        require(self._authorized.get(reference["relative_path"]) == reference,
                "Artifact is absent from the attempt's capability manifest.", "E_OUT_OF_SCOPE")
        size = decimal(reference["byte_length"], 1)
        require(size == expected_size, "Artifact length does not match the declared format.")
        require(size <= limit, "Derivative exceeds the method's working-memory limit.", "E_RESOURCE_LIMIT")
        with self._open_file(reference["relative_path"]) as (handle, size_on_disk):
            require(size == size_on_disk, "Staged artifact length changed.", "E_IO")
            with os.fdopen(os.dup(handle), "rb") as stream:
                contents = stream.read(size + 1)
        require(len(contents) == size and sha256(contents).hexdigest() == reference["sha256"],
                "Staged artifact bytes do not match the authorized digest.", "E_IO")
        return contents
