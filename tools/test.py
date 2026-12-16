#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Nicolas Vaughan <nicolasvaughan@proton.me>
# This file is part of py-schematron.el.  See the LICENSE file for details.
"""Corre a la vez las pruebas ERT de py-schematron.el: python3 tools/test.py [-j N] [-v] [--emacs EMACS] [NOMBRE ...]

Todas las pruebas están en un solo archivo (test/py-schematron-tests.el), así que aquí cada prueba corre en un
Emacs propio (--batch -Q), tantos a la vez como procesadores tenga el computador (-j lo cambia), primero las
más lentas; la suite entera tarda más o menos lo que su prueba más lenta, y no la suma de todas.  Cada Emacs
tiene su propia carpeta temporal (TMPDIR).

Las variables de las pruebas pasan tal cual: PYSCH_PYTHON, JING, PYSCH_TRANG, FLYCHECK_DIR, PYSCH_SETUP (véase
el comentario al principio del archivo de pruebas); sin ellas, algunas pruebas se saltan.  El Emacs es --emacs,
o $EMACS, o el primer “emacs” del PATH que sepa correr en modo batch (no emacsclient).

Los NOMBRE eligen qué correr: una prueba (pysch-regions) o un patrón (pysch-real-*).  Al final aparecen las
pruebas que fallaron, con su salida, y los totales; -v muestra además cada prueba a medida que termina.  El
código de salida es 1 si falló alguna.  (emacs --batch -Q -L . -l test/py-schematron-tests.el -f
ert-run-tests-batch-and-exit las sigue corriendo una tras otra.)  Así las corre también tools/release.py.
"""

import sys

if sys.version_info < (3, 14):
    sys.exit(f"tools/test.py needs Python 3.14 or later; this is "
             f"Python {sys.version.split()[0]}.")

import argparse  # noqa: E402
import fnmatch  # noqa: E402
import os  # noqa: E402
import re  # noqa: E402
import shutil  # noqa: E402
import subprocess  # noqa: E402
import tempfile  # noqa: E402
import time  # noqa: E402
from concurrent.futures import ThreadPoolExecutor, as_completed  # noqa: E402
from pathlib import Path  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
TESTS = "test/py-schematron-tests.el"
# Las que más tardan, que arrancan primero (las demás siguen en el orden del archivo); medidas el 2026-12-15,
# la primera unos 4 s, que es lo que tarda la suite entera
SLOW = ("pysch-nxml-schema-respects-user-choice", "pysch-real-refresh", "pysch-real-jing-alongside",
        "pysch-nxml-schema-cached", "pysch-real-reload-schema", "pysch-flycheck-unsaved-and-cancel",
        "pysch-nxml-schema-recreate", "pysch-nxml-schema-follows-rng")


def emacs_env(path: str) -> dict:
    """The environment for the Emacs at PATH: its folder first in PATH.
    An Emacs found through another folder of the PATH (where a wrapper
    named emacs may sit) looks for its native code there, and fails."""
    return dict(os.environ, PATH=os.pathsep.join([str(Path(path).parent), os.environ.get("PATH", "")]))


def find_emacs(given: str | None) -> str:
    """An Emacs that runs in batch mode: GIVEN, $EMACS, or one on the PATH."""
    candidates = [given] if given else [os.environ.get("EMACS")] + [
        str(Path(d) / "emacs") for d in os.environ.get("PATH", "").split(os.pathsep) if d]
    for e in filter(None, candidates):
        path = shutil.which(e) or e
        if not os.access(path, os.X_OK):
            continue
        # emacsclient also answers to "emacs" on some systems: it has no batch mode
        try:
            p = subprocess.run([path, "--batch", "-Q", "--eval", "(princ emacs-version)"],
                               env=emacs_env(path), capture_output=True, text=True, timeout=60)
        except (OSError, subprocess.TimeoutExpired):
            continue
        if p.returncode == 0 and re.fullmatch(r"\d+(\.\d+)+", p.stdout.strip()):
            return path
        if given:
            break
    sys.exit("tools/test.py: no Emacs found that runs in batch mode; name one with --emacs or EMACS=...")


def load_args() -> list[str]:
    """The arguments that load the package and its tests."""
    return ["--batch", "-Q", "-L", ".", "-l", TESTS]


def test_names(emacs: str) -> list[str]:
    """The names of the ERT tests, in the order of the file."""
    p = subprocess.run([emacs, *load_args(), "--eval",
                        '(dolist (s (ert-select-tests t t)) (princ (format "TEST %s\\n" (ert-test-name s))))'],
                       cwd=ROOT, env=emacs_env(emacs), capture_output=True, text=True, errors="replace")
    names = re.findall(r"^TEST (\S+)$", p.stdout, re.M)
    if p.returncode != 0 or not names:
        sys.exit(f"tools/test.py: the tests could not be listed:\n{p.stdout}{p.stderr}")
    return names


def chosen(names: list[str], patterns: list[str]) -> list[str]:
    """NAMES that match PATTERNS (all without them), the slowest first."""
    if patterns:
        names = [n for n in names if any(fnmatch.fnmatch(n, p) for p in patterns)]
    # sorted() es estable: las que no están en SLOW conservan su orden
    return sorted(names, key=lambda n: SLOW.index(n) if n in SLOW else len(SLOW))


def run(emacs: str, name: str, work: Path, env: dict) -> tuple[str, int, str, float]:
    """The test NAME in an Emacs of its own: (name, exit status, output, seconds)."""
    own = work / name
    own.mkdir(parents=True, exist_ok=True)
    # (una carpeta temporal para cada Emacs: lo que deja uno no lo ve otro)
    env = {**env, "TMPDIR": str(own)}
    start = time.time()
    done = subprocess.run([emacs, *load_args(), "--eval", f"(ert-run-tests-batch-and-exit '(member {name}))"],
                          cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, errors="replace")
    return name, done.returncode, done.stdout, time.time() - start


def verdict(status: int, output: str) -> str:
    """passed, skipped or failed, from ERT's summary line."""
    m = re.search(r"^Ran \d+ tests?, (\d+) results? as expected, (\d+) unexpected(?:, (\d+) skipped)?",
                  output, re.M)
    if status != 0 or not m or int(m.group(2)) > 0:
        return "failed"
    return "skipped" if m.group(3) and int(m.group(3)) > 0 else "passed"


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(prog="tools/test.py",
                                     description="Run the ERT tests of py-schematron.el, each in an Emacs "
                                                 "of its own, at once.")
    parser.add_argument("names", nargs="*", metavar="NAME", help="tests or patterns to run (default: all)")
    parser.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 2,
                        help="how many at a time (default: the processors)")
    parser.add_argument("-v", "--verbose", action="store_true", help="show each test as it ends")
    parser.add_argument("--emacs", help="the Emacs to run (default: $EMACS, or emacs on the PATH)")
    args = parser.parse_args(argv)
    emacs = find_emacs(args.emacs)
    todo = chosen(test_names(emacs), args.names)
    if not todo:
        print("tools/test.py: no tests match " + " ".join(args.names), file=sys.stderr)
        return 2
    work = Path(tempfile.mkdtemp(prefix="py-schematron-el-tests-"))
    start = time.time()
    failed: list[tuple[str, str]] = []
    skipped: list[str] = []
    try:
        with ThreadPoolExecutor(max(1, args.jobs)) as pool:
            jobs = [pool.submit(run, emacs, name, work, emacs_env(emacs)) for name in todo]
            for n, job in enumerate(as_completed(jobs), 1):
                name, status, output, seconds = job.result()
                result = verdict(status, output)
                if result == "failed":
                    failed.append((name, output))
                elif result == "skipped":
                    skipped.append(name)
                if args.verbose or result == "failed":
                    print(f"[{n}/{len(todo)}] {name}: {result}, {seconds:.1f}s", flush=True)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    for name, output in failed:
        print(f"\n{'=' * 70}\n{name}\n{'=' * 70}\n{output.rstrip()}")
    # las saltadas, con su nombre: suelen ser una variable que falta
    if skipped:
        print(f"\nskipped: {' '.join(sorted(skipped))}")
    passed = len(todo) - len(failed) - len(skipped)
    print(f"\n{len(todo)} tests ({passed} passed, {len(skipped)} skipped, {len(failed)} failed) "
          f"in {time.time() - start:.1f}s: " + (f"FAILED ({len(failed)})" if failed else "OK"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
