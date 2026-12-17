"""Make the packaged analysis worker small and quick to start.

Packaging first checks every Python and numpy file against its pinned archive. Only then does `slim` run, and
the package manifest keeps its record of what was removed, replaced and compiled.
"""
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

# Parts of the pinned archives that the worker never loads. A pattern that matches nothing is an error, so
# changing a pinned version can't quietly bring something back.
UNUSED_PYTHON = {
    "second copy of the interpreter": ("lib/libpython3.11.dylib",),
    "window toolkit": ("lib/libtcl*.dylib", "lib/tcl9*", "lib/tk9*", "lib/itcl*", "lib/thread*",
                       "lib/python3.11/tkinter", "lib/python3.11/idlelib", "lib/python3.11/turtle.py",
                       "lib/python3.11/turtledemo", "lib/python3.11/lib-dynload/_tkinter.*"),
    "installers": ("lib/python3.11/site-packages/*", "lib/python3.11/ensurepip"),
    "developer files": ("include", "share", "lib/pkgconfig", "lib/python3.11/config-3.11-darwin",
                        "lib/python3.11/lib2to3", "lib/python3.11/pydoc_data"),
}
UNUSED_NUMPY = {
    "tests": ("tests", "*/tests", "conftest.py"),
    "compiler support": ("f2py", "distutils", "core/include", "core/lib", "random/lib", "random/_examples",
                         "**/*.pxd", "**/*.pyi"),
}
ACCELERATE_LIBRARY = "libopenblas64_.0.dylib"


def _size(path):
    if path.is_symlink() or path.is_file():
        return path.lstat().st_size
    return sum(item.lstat().st_size for item in path.rglob("*") if item.is_symlink() or item.is_file())


def _remove(root, groups):
    removed = {}
    for reason, patterns in groups.items():
        total = 0
        for pattern in patterns:
            found = sorted(root.glob(pattern))
            if not found:
                raise ValueError(f"Nothing matches {pattern}. Review the unused files for this version.")
            for path in found:
                if not (path.exists() or path.is_symlink()):
                    continue  # Already went with its folder.
                total += _size(path)
                if path.is_dir() and not path.is_symlink():
                    shutil.rmtree(path)
                else:
                    path.unlink()
        removed[reason] = {"paths": list(patterns), "bytes": total}
    return removed


def _remove_launchers(binaries):
    """Keeps only the interpreter itself."""
    total = 0
    for path in binaries.iterdir():
        if path.name != "python3.11":
            total += _size(path)
            path.unlink()
    return {"launcher scripts": {"paths": ["bin/*"], "bytes": total}}


def accelerate_names(undefined):
    """Pairs each 64-bit BLAS and LAPACK name numpy asks for with Apple's name for the same routine."""
    pairs = {}
    for name in sorted(undefined):
        match = re.fullmatch(r"_(cblas_\w+?)64_|_(\w+?)_64_", name)
        if match is None:
            raise ValueError(f"numpy asks its maths library for something unexpected: {name}")
        pairs[name] = f"_{match[1] or match[2]}$NEWLAPACK$ILP64"
    return pairs


def _use_accelerate(numpy):
    """Replaces numpy's bundled OpenBLAS with a tiny library that forwards to macOS's own Accelerate.

    Both follow the standard interface, so each routine is a plain jump. Linking fails if Accelerate lacks one.
    """
    libraries = numpy / ".dylibs"
    undefined = set()
    for module in numpy.rglob("*.so"):
        linked = subprocess.check_output(["/usr/bin/otool", "-L", str(module)], text=True)
        if ACCELERATE_LIBRARY in linked:
            symbols = subprocess.check_output(["/usr/bin/nm", "-gu", str(module)], text=True)
            undefined.update(name for name in symbols.split() if name.endswith("64_") or "openblas" in name)
        elif "/.dylibs/" in linked:
            raise ValueError(f"numpy loads another bundled library: {module.name}")
    names = accelerate_names(undefined)
    if not names:
        raise ValueError("numpy no longer uses a bundled maths library")
    replaced = {path.name: hashlib.sha256(path.read_bytes()).hexdigest() for path in sorted(libraries.iterdir())}
    size = _size(libraries)
    shutil.rmtree(libraries)
    libraries.mkdir()
    destination = libraries / ACCELERATE_LIBRARY
    with tempfile.TemporaryDirectory() as temporary:
        source = Path(temporary) / "forward.s"
        source.write_text(".text\n.align 2\n" + "".join(
            f".globl {name}\n{name}:\n    b \"{target}\"\n" for name, target in names.items()))
        subprocess.run(["/usr/bin/xcrun", "clang", "-arch", "arm64",
                        f"-mmacosx-version-min={os.environ['MACOSX_DEPLOYMENT_TARGET']}",
                        "-dynamiclib", "-framework", "Accelerate",
                        "-install_name", f"@loader_path/../.dylibs/{ACCELERATE_LIBRARY}",
                        str(source), "-o", str(destination)], check=True)
    destination.chmod(0o644)
    return {"replacedSHA256": replaced, "replacedBytes": size, "with": "Apple Accelerate (system library)",
            "routines": len(names), "forwarderBytes": destination.stat().st_size}


def _compile(interpreter, folder, label, *, keep_source):
    """Ships compiled Python, so each analysis doesn't recompile the library. The worker keeps its source, which its
    version is computed from. `-s` and `-p` keep this computer's folder names out of the files."""
    arguments = [str(interpreter), "-I", "-B", "-m", "compileall", "-q", "--invalidation-mode", "unchecked-hash",
                 "-s", str(folder), "-p", label]
    subprocess.run([*arguments, *([] if keep_source else ["-b"]), str(folder)], check=True)
    if keep_source:
        return
    for source in folder.rglob("*.py"):
        if not source.with_suffix(".pyc").is_file():
            raise ValueError(f"Python could not compile {source.name}")
        source.unlink()


def _check(resources):
    """Loads the slimmed worker and runs numpy's maths once, before signing confines it to the app's sandbox."""
    script = """
import sys
import numpy as np
import themegrade_worker.__main__
a, b = np.array([[4., 1.], [1., 3.]]), np.array([1., 2.])
assert np.allclose(a @ np.linalg.solve(a, b), b) and np.allclose(np.linalg.eigh(a)[0].sum(), 7)
u, s, v = np.linalg.svd(a.astype(np.complex64))
assert np.allclose((u * s) @ v, a, atol=1e-5)
outside = [m.__name__ for m in list(sys.modules.values()) if getattr(m, "__file__", None)
           and not m.__file__.startswith(sys.argv[1])]
assert not outside, outside
"""
    resources = resources.resolve()
    subprocess.run([str(resources / "Python/bin/python3.11"), "-s", "-B", "-P", "-c", script, str(resources)],
                   check=True, cwd="/",
                   env={"PYTHONPATH": f"{resources / 'Analysis'}:{resources / 'AnalysisDependencies'}",
                        "PYTHONNOUSERSITE": "1", "LC_ALL": "C"})
    home = str(Path.home()).encode()
    for path in resources.rglob("*"):
        if path.is_file() and home in path.read_bytes():
            raise ValueError(f"A packaged file names this computer's home folder: {path.relative_to(resources)}")


def slim(resources, interpreter):
    """`interpreter` is the pinned Python outside the app, used for compiling."""
    python, numpy = resources / "Python", resources / "AnalysisDependencies/numpy"
    before = _size(resources)
    record = {
        "removedFromPython": _remove(python, UNUSED_PYTHON) | _remove_launchers(python / "bin"),
        "removedFromNumpy": _remove(numpy, UNUSED_NUMPY),
        "numpyMaths": _use_accelerate(numpy),
        "compiled": "Python and numpy modules are shipped compiled, from the verified sources",
    }
    packaged = python / "bin/python3.11"
    subprocess.run(["/usr/bin/xcrun", "strip", "-x", str(packaged)], check=True, stderr=subprocess.DEVNULL)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", str(packaged)], check=True, stderr=subprocess.DEVNULL)
    _compile(interpreter, python / "lib/python3.11", "python3.11", keep_source=False)
    _compile(interpreter, numpy, "numpy", keep_source=False)
    _compile(interpreter, resources / "Analysis/themegrade_worker", "themegrade_worker", keep_source=True)
    _check(resources)
    return record | {"bytesBefore": before, "bytesAfter": _size(resources)}
