#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Nicolas Vaughan <nicolasvaughan@proton.me>
# This file is part of py-schematron. See the LICENSE file for details.
"""Instala py-schematron en Linux, macOS o Windows (o lo quita).

    python3 install.py [--version X] [--from ZIP-O-CARPETA] [--no-tei-stylesheets]
                       [--bin CARPETA] [--force] [--uninstall]
    python3 install.py --link [--bin CARPETA] [--force] [--uninstall]

Necesita Python 3.15 o posterior, y solo su biblioteca estándar: install.sh
(Linux, macOS) e install.ps1 (Windows) buscan ese Python y lo ejecutan con
él.  No pide derechos de administrador, y deja en paz el Python del sistema.
Los complementos de los editores llevan una copia de installers/ y la
ejecutan cuando se les pide instalar saxonche y lxml.

Instalación normal:

* Una carpeta propia: ~/.local/share/py-schematron (Linux; $XDG_DATA_HOME si
  está definida), ~/Library/Application Support/py-schematron (macOS) o
  %LOCALAPPDATA%\\py-schematron (Windows), con:
  - program/: la versión, tomada del zip de la última publicada en GitHub (o
    en Codeberg, si GitHub no responde), de --version X, o del zip o la
    carpeta (un clon) que dé --from; con las dos hojas de TEI que -o necesita
    (odds/extract-isosch.xsl y common/functions.xsl), de TEIC/Stylesheets,
    salvo con --no-tei-stylesheets;
  - venv/: un entorno de Python con saxonche y lxml, desde pip.
* Las órdenes, que ejecutan el programa con ese entorno:
  - Linux y macOS: py-schematron.py y py-schematron-all.py (y
    py-schematron-all.sh, su nombre anterior), en ~/bin si existe, si no en
    ~/.local/bin (o en --bin CARPETA);
  - Windows: py-schematron y py-schematron-all (archivos .cmd), en el bin\\
    de la carpeta, que se añade al PATH del usuario.

Con --link (Linux y macOS, desde un clon): en lugar de copiar una versión,
enlaza las órdenes a los scripts del clon en que está este instalador, para
desarrollar en él: un `git pull` actualiza las órdenes enseguida.  No hace
entorno ni descarga nada; los scripts corren con el python3 del PATH, que
necesita saxonche y lxml (el instalador lo comprueba y dice cómo
instalarlas).  --link --uninstall quita solo los enlaces a ese clon.

Una orden del mismo nombre que este instalador no hizo se deja intacta,
salvo con --force (que en --link solo reemplaza enlaces, nunca archivos).
Volver a ejecutarlo actualiza a la última versión, y conserva el caché de
esquemas descargados.  --uninstall quita la carpeta y las órdenes, y nada
más.
"""


from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

NAME = "py-schematron"
# The description of --help (the module docstring is the Spanish one)
DESCRIPTION = ("Install py-schematron on Linux, macOS or Windows, or link a clone's "
               "scripts as commands (--link), or remove them (--uninstall).")
MINIMUM = (3, 15)
GITHUB = "https://github.com/nivaca/py-schematron"
CODEBERG = "https://codeberg.org/nivaca/py-schematron"
AGENT = {"User-Agent": "py-schematron-installer"}
# The program's files, in a release zip or a clone
PROGRAM_FILES = ("py-schematron.py", "py-schematron-all.py", "py-schematron-all.sh", "LICENSE",
                 "README.md", "README_es.md")
TEI = "https://raw.githubusercontent.com/TEIC/Stylesheets/dev/"
TEI_FILES = ("odds/extract-isosch.xsl", "common/functions.xsl")
# The first line after the shebang of every command this installer makes
MARK = "made by py-schematron's installer"


def windows() -> bool:
    return sys.platform == "win32"


def say(text: str = "") -> None:
    print(text, flush=True)


# ------------------------------------------------------------------ where

def home_of_app() -> Path:
    """The installer's own folder."""
    if windows():
        return Path(os.environ.get("LOCALAPPDATA") or Path.home() / "AppData" / "Local") / NAME
    if sys.platform == "darwin":
        return Path.home() / "Library" / "Application Support" / NAME
    return Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local" / "share") / NAME


def python_of(venv: Path) -> Path:
    return venv / ("Scripts/python.exe" if windows() else "bin/python")


def bin_folder(chosen: Path | None = None) -> Path:
    """Where the commands go: CHOSEN (--bin) if given; on Windows the
    folder's bin\\ (added to the PATH); elsewhere ~/bin if it exists, or
    else ~/.local/bin."""
    if chosen:
        return Path(chosen).expanduser()
    if windows():
        return home_of_app() / "bin"
    home_bin = Path.home() / "bin"
    return home_bin if home_bin.is_dir() else Path.home() / ".local" / "bin"


# ------------------------------------------------------------------ the release

def latest_version() -> str:
    """The latest release: GitHub's (where /releases/latest leads), or else Codeberg's."""
    errors = []
    try:
        request = urllib.request.Request(f"{GITHUB}/releases/latest", headers=AGENT, method="HEAD")
        with urllib.request.urlopen(request, timeout=30) as answer:
            tag = answer.geturl().rstrip("/").rsplit("/", 1)[-1]
        if tag.startswith("v"):
            return tag[1:]
        errors.append(f"GitHub: no release ({answer.geturl()})")
    except OSError as e:
        errors.append(f"GitHub: {e}")
    try:
        api = CODEBERG.replace("codeberg.org/", "codeberg.org/api/v1/repos/") + "/releases/latest"
        with urllib.request.urlopen(urllib.request.Request(api, headers=AGENT), timeout=30) as answer:
            return json.load(answer)["tag_name"].lstrip("v")
    except (OSError, ValueError, KeyError) as e:
        errors.append(f"Codeberg: {e}")
    raise SystemExit("install.py: the latest release could not be found (" + "; ".join(errors) + ")")


def zip_name(version: str) -> str:
    return f"{NAME}-v.{version}.zip"


def download(url: str, target: Path) -> None:
    with urllib.request.urlopen(urllib.request.Request(url, headers=AGENT), timeout=120) as answer:
        target.write_bytes(answer.read())


def fetch_release(version: str, folder: Path) -> Path:
    """Download the zip of VERSION into FOLDER: from GitHub, or else Codeberg."""
    target = folder / zip_name(version)
    errors = []
    for site in (GITHUB, CODEBERG):
        url = f"{site}/releases/download/v{version}/{zip_name(version)}"
        try:
            download(url, target)
            say(f"py-schematron {version}: {url}")
            return target
        except OSError as e:
            errors.append(f"{site}: {e}")
    raise SystemExit(f"install.py: there is no release {version} ({'; '.join(errors)})")


def unpack(source: Path, program: Path) -> None:
    """Put the program's files from SOURCE (a release zip, or a folder such
    as a clone) into PROGRAM, which is made anew."""
    with tempfile.TemporaryDirectory(prefix="py-schematron-") as tmp:
        if source.is_dir():
            root = source
        elif zipfile.is_zipfile(source):
            with zipfile.ZipFile(source) as z:
                z.extractall(tmp)
            tops = [p for p in Path(tmp).iterdir() if p.is_dir()]
            root = tops[0] if len(tops) == 1 and not (Path(tmp) / PROGRAM_FILES[0]).exists() else Path(tmp)
        else:
            raise SystemExit(f"install.py: {source} is neither a zip nor a folder")
        if not (root / PROGRAM_FILES[0]).is_file():
            raise SystemExit(f"install.py: there is no {PROGRAM_FILES[0]} in {source}")
        if program.exists():
            shutil.rmtree(program)
        program.mkdir(parents=True)
        for name in PROGRAM_FILES:
            if (root / name).is_file():
                shutil.copy2(root / name, program / name)
        for name in ("odds", "common"):               # (a clone may have them)
            if (root / name).is_dir():
                shutil.copytree(root / name, program / name)


def fetch_tei_stylesheets(program: Path) -> str | None:
    """The two TEI stylesheets that -o needs, next to the program; None, or
    what went wrong (a warning: everything else works without them)."""
    try:
        for name in TEI_FILES:
            target = program / name
            if not target.is_file():
                target.parent.mkdir(parents=True, exist_ok=True)
                download(TEI + name, target)
        return None
    except OSError as e:
        return (f"the TEI stylesheets could not be downloaded ({e}); -o (rules from an ODD) "
                f"needs them, or a clone of TEIC/Stylesheets named with --stylesheets")


# ------------------------------------------------------------------ Python

def run(*command) -> None:
    say("+ " + " ".join(str(c) for c in command))
    result = subprocess.run([str(c) for c in command])
    if result.returncode:
        raise SystemExit(f"install.py: this failed (exit code {result.returncode})")


def make_venv(venv: Path) -> Path:
    """The environment (made anew, so that an update starts clean); its Python."""
    if venv.exists():
        shutil.rmtree(venv)
    try:
        import venv as venv_module  # (some Linux systems leave it out: python3-venv)
        venv_module.EnvBuilder(with_pip=True, upgrade_deps=False).create(venv)
    except (ImportError, subprocess.CalledProcessError, OSError) as e:
        raise SystemExit(f"install.py: a Python environment could not be made ({e}). On Debian "
                         f"and Ubuntu, install python3-venv (or python3.15-venv) and try again.") from None
    python = python_of(venv)
    if not python.exists():
        raise SystemExit(f"install.py: the environment has no Python ({python})")
    return python


def install_libraries(python: Path) -> None:
    run(python, "-m", "pip", "install", "--disable-pip-version-check", "saxonche", "lxml")


# ------------------------------------------------------------------ the commands

def commands(program: Path, python: Path) -> dict[str, str]:
    """The commands to write: {file name: text}."""
    if windows():
        def cmd(script):
            return f'@echo off\r\nrem {MARK}\r\n"{python}" "{program / script}" %*\r\n'
        return {"py-schematron.cmd": cmd("py-schematron.py"),
                "py-schematron-all.cmd": cmd("py-schematron-all.py")}

    def sh(script):
        return f'#!/bin/sh\n# {MARK}\nexec "{python}" "{program / script}" "$@"\n'
    return {"py-schematron.py": sh("py-schematron.py"),
            "py-schematron-all.py": sh("py-schematron-all.py"),
            "py-schematron-all.sh": sh("py-schematron-all.py")}      # (its former name)


def ours(path: Path) -> bool:
    """Whether PATH is a command this installer made."""
    if path.is_symlink() or not path.is_file():
        return False
    try:
        return MARK in path.read_text(encoding="utf-8", errors="replace")[:300]
    except OSError:
        return False


def write_commands(folder: Path, texts: dict[str, str], force: bool) -> list[str]:
    """Write the commands into FOLDER; the notes for the user."""
    folder.mkdir(parents=True, exist_ok=True)
    notes = []
    for name, text in texts.items():
        target = folder / name
        if (target.exists() or target.is_symlink()) and not ours(target):
            if not force:
                what = f"a link to {os.readlink(target)}" if target.is_symlink() else "a file"
                notes.append(f"{target} is {what}, not made by this installer: left alone "
                             f"(--force replaces it).")
                continue
            target.unlink()
        target.write_text(text, encoding="utf-8", newline="")
        if not windows():
            target.chmod(0o755)
        say(f"  {target}")
    return notes


def on_path(folder: Path) -> bool:
    def norm(p):
        return os.path.normcase(os.path.realpath(p)).rstrip("\\/")
    return any(norm(p) == norm(folder) for p in os.environ.get("PATH", "").split(os.pathsep) if p)


def add_to_user_path(folder: str) -> bool:
    """Add FOLDER to the user's PATH (Windows); whether it wasn't there."""
    import winreg
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, "Environment", 0,
                        winreg.KEY_READ | winreg.KEY_WRITE) as key:
        try:
            value, kind = winreg.QueryValueEx(key, "Path")
        except FileNotFoundError:
            value, kind = "", winreg.REG_EXPAND_SZ
        parts = [p for p in value.split(";") if p]
        if any(os.path.normcase(p.rstrip("\\")) == os.path.normcase(folder.rstrip("\\")) for p in parts):
            return False
        winreg.SetValueEx(key, "Path", 0, kind, ";".join(parts + [folder]))
    return True


def remove_from_user_path(folder: str) -> None:
    import winreg
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, "Environment", 0,
                        winreg.KEY_READ | winreg.KEY_WRITE) as key:
        try:
            value, kind = winreg.QueryValueEx(key, "Path")
        except FileNotFoundError:
            return
        parts = [p for p in value.split(";")
                 if p and os.path.normcase(p.rstrip("\\")) != os.path.normcase(folder.rstrip("\\"))]
        winreg.SetValueEx(key, "Path", 0, kind, ";".join(parts))


def jing_hint() -> str | None:
    """How to get jing, for py-schematron-all and the plugins, if it is missing."""
    if shutil.which("jing"):
        return None
    if windows():
        return ("jing (optional, for the RelaxNG layer) is not on the PATH: it needs Java and "
                "jing.jar; py-schematron-all uses the jing.jar named by JING_JAR (see the README).")
    if sys.platform == "darwin":
        return "jing (optional, for the RelaxNG layer) is not installed: brew install jing-trang"
    return ("jing (optional, for the RelaxNG layer) is not installed: sudo dnf install jing, "
            "or sudo apt install jing")


# ------------------------------------------------------------------ install, uninstall

def install(args) -> None:
    home = home_of_app()
    home.mkdir(parents=True, exist_ok=True)
    program, venv = home / "program", home / "venv"
    cache = home / ".schema-cache-kept"
    if (program / ".schema-cache").is_dir():                # (kept across updates)
        shutil.rmtree(cache, ignore_errors=True)
        shutil.move(program / ".schema-cache", cache)
    with tempfile.TemporaryDirectory(prefix="py-schematron-") as tmp:
        if args.source:
            source = Path(args.source).expanduser().resolve()
        else:
            source = fetch_release(args.version or latest_version(), Path(tmp))
        unpack(source, program)
    if cache.is_dir():
        shutil.move(cache, program / ".schema-cache")
    notes = []
    if not args.no_tei_stylesheets:
        warning = fetch_tei_stylesheets(program)
        if warning:
            notes.append(warning)
    python = make_venv(venv)
    install_libraries(python)
    folder = bin_folder(args.bin)
    say(f"The commands, in {folder}:")
    notes += write_commands(folder, commands(program, python), args.force)
    if windows():
        if add_to_user_path(str(folder)):
            notes.append(f"{folder} was added to your PATH: open a new terminal to use py-schematron.")
    elif not on_path(folder):
        notes.append(f'{folder} is not on your PATH: add it, for instance with the line '
                     f'export PATH="{folder}:$PATH" in ~/.profile (bash) or ~/.zshrc (zsh), '
                     f'and open a new terminal.')
    hint = jing_hint()
    if hint:
        notes.append(hint)
    result = subprocess.run([str(python), str(program / "py-schematron.py"), "--version"],
                            capture_output=True, text=True)
    say()
    say(f"{result.stdout.strip() or 'py-schematron'} is installed in {home}.")
    say(f"Try it: {'py-schematron' if windows() else 'py-schematron.py'} --about")
    for note in notes:
        say(f"- {note}")


# ------------------------------------------------------------------ --link

# Los scripts del clon que --link enlaza, y los nombres de antes de la 2.0
LINKED = ("py-schematron.py", "py-schematron-all.py", "py-schematron-all.sh")
OLD_NAMES = ("py-xmlvalidate.py", "py-xmlvalidate-all.sh")


def clone_folder() -> Path:
    """The clone this installer is in (the folder above installers/), for --link."""
    clone = Path(__file__).resolve().parent.parent
    missing = [name for name in LINKED if not (clone / name).is_file()]
    if missing:
        # (p. ej. la copia que llevan los complementos, o una descargada por install.sh)
        raise SystemExit(f"install.py: --link links the scripts of the clone of py-schematron this "
                         f"installer is in, but {clone} has no {', '.join(missing)}. Run it from "
                         f"a clone: sh installers/install.sh --link")
    return clone


def linked_here(link: Path, clone: Path) -> bool:
    """Whether LINK is a symbolic link to one of the clone's scripts."""
    return link.is_symlink() and Path(os.path.realpath(link)).parent == clone


def remove_old_links(folder: Path, clone: Path) -> None:
    """Remove the links of the former names (py-xmlvalidate, until 1.21) that
    pointed to this program: dangling ones, or ones into the clone."""
    for name in OLD_NAMES:
        link = folder / name
        if link.is_symlink() and Path(os.readlink(link)).name == name and \
                (not link.exists() or linked_here(link, clone)):
            link.unlink()
            say(f"  removed {link} (the former name)")


def link_python() -> str | None:
    """What to say about the python3 that the linked scripts run with
    (#!/usr/bin/env python3), or None if it has what they need."""
    python = shutil.which("python3")
    if not python:
        return "there is no python3 on the PATH; the scripts need one (3.15 or later), with saxonche and lxml."
    probe = subprocess.run([python, "-c", "import sys; assert sys.version_info >= (3, 15), "
                            "sys.version.split()[0]; import saxonche, lxml"],
                           capture_output=True, text=True)
    if probe.returncode == 0:
        return None
    # el motivo, en una línea: la versión, o la biblioteca que falta
    why = (probe.stderr.strip().splitlines() or ["it cannot run them"])[-1]
    return (f"the scripts will run with {python}, which can't run them yet ({why}). Install the "
            f"libraries for it ({python} -m pip install --user saxonche lxml), or put first on your "
            f"PATH a Python 3.15 or later that has them, such as a virtual environment's bin/.")


def link(args) -> int:
    """--link: the commands are links to the clone's scripts."""
    if windows():
        raise SystemExit("install.py: --link is for Linux and macOS; on Windows, install from the "
                         "clone with: installers\\install.ps1 --from .")
    clone, folder = clone_folder(), bin_folder(args.bin)
    folder.mkdir(parents=True, exist_ok=True)
    say(f"Linking the commands in {folder} to the clone {clone}:")
    remove_old_links(folder, clone)
    left = 0
    for name in LINKED:
        target, command = clone / name, folder / name
        target.chmod(target.stat().st_mode | 0o111)
        if linked_here(command, clone) and os.path.realpath(command) == str(target):
            say(f"  {command} already points there")
            continue
        if ours(command) or (command.is_symlink() and (args.force or not command.exists())):
            # una orden de la instalación normal, otro enlace (con --force) o uno roto
            command.unlink()
        elif command.exists() or command.is_symlink():
            what = f"a link to {os.readlink(command)}" if command.is_symlink() else "a file"
            say(f"  {command} is {what}, not made by this installer: left alone "
                f"(--force replaces a link, never a file)")
            left += 1
            continue
        command.symlink_to(target)
        say(f"  {command} -> {target}")
    notes = []
    if not on_path(folder):
        notes.append(f'{folder} is not on your PATH, so the commands need their full path: add it, '
                     f'for instance with export PATH="{folder}:$PATH" in ~/.profile (bash), or '
                     f'fish_add_path {folder} (fish).')
    python = link_python()
    if python:
        notes.append(python)
    say()
    say("The commands run the clone's scripts: a git pull there updates them." if not left else
        f"{left} command(s) were left alone, see above.")
    for note in notes:
        say(f"- {note}")
    return 1 if left else 0


def unlink(args) -> int:
    """--link --uninstall: remove the links to the clone, and nothing else."""
    clone, folder = clone_folder(), bin_folder(args.bin)
    say(f"Removing the links in {folder} to the clone {clone}:")
    remove_old_links(folder, clone)
    for name in LINKED:
        command = folder / name
        if linked_here(command, clone):
            command.unlink()
            say(f"  removed {command}")
        elif command.exists() or command.is_symlink():
            say(f"  {command} does not point to the clone: left alone")
    return 0


def uninstall(args) -> None:
    home = home_of_app()
    folder = bin_folder(args.bin)
    for name in commands(home / "program", python_of(home / "venv")):
        target = folder / name
        if ours(target):
            target.unlink()
            say(f"  removed {target}")
        elif target.exists() or target.is_symlink():
            say(f"  {target} was not made by this installer: left alone"
                + (" (a link to a clone: --link --uninstall removes it)" if target.is_symlink() else ""))
    if windows():
        remove_from_user_path(str(folder))
    if home.exists():
        shutil.rmtree(home)
        say(f"  removed {home}")
    say("py-schematron is removed.")


def main(argv: list[str] | None = None) -> int:
    if sys.version_info < MINIMUM:
        raise SystemExit("install.py: py-schematron needs Python %d.%d or later; this is %s (%s)"
                         % (MINIMUM + (sys.version.split()[0], sys.executable)))
    parser = argparse.ArgumentParser(prog="install.py", description=DESCRIPTION)
    parser.add_argument("--version", help="this release instead of the latest (e.g. 2.0)")
    parser.add_argument("--from", dest="source", metavar="ZIP-OR-FOLDER",
                        help="install this release zip, or this folder (a clone), instead of downloading")
    parser.add_argument("--no-tei-stylesheets", action="store_true",
                        help="don't download the two TEI stylesheets that -o needs")
    parser.add_argument("--link", action="store_true",
                        help="Linux, macOS: make the commands links to the scripts of the clone "
                             "this installer is in (no download, no environment), for development")
    parser.add_argument("--bin", type=Path, metavar="FOLDER",
                        help="put the commands here (default: ~/bin if it exists, else ~/.local/bin)")
    parser.add_argument("--force", action="store_true",
                        help="replace commands of the same name that this installer did not make "
                             "(with --link, links only, never files)")
    parser.add_argument("--uninstall", action="store_true",
                        help="remove what this installed (with --link, the links to the clone)")
    args = parser.parse_args(argv)
    if args.link and (args.version or args.source or args.no_tei_stylesheets):
        parser.error("--link takes no --version, --from or --no-tei-stylesheets: it links this clone")
    if args.link:
        return unlink(args) if args.uninstall else link(args)
    if args.uninstall:
        uninstall(args)
    else:
        install(args)
    return 0


if __name__ == "__main__":
    sys.exit(main())
