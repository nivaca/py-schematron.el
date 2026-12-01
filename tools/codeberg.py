#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Nicolas Vaughan <nicolasvaughan@proton.me>
"""Las versiones de Codeberg, por su API (https://codeberg.org/api/v1), sin tea: tea se quedaba esperando el
saludo TLS, daba un JSON con las claves rotas («tag-_name») y no podía reemplazar un archivo. Lo usa
tools/release.py, y se puede llamar a mano:

    python3 tools/codeberg.py exists TAG [--repo OWNER/NAME]
    python3 tools/codeberg.py create TAG --title TITLE [--notes-file FILE | --notes TEXT] [FILE...]
    python3 tools/codeberg.py upload TAG FILE...      (los del mismo nombre se borran antes: así se reemplazan)

El repositorio, si no se da, es nivaca/ más el nombre de la carpeta del proyecto (py-schematron,
py-schematron.el, py-schematron-vscode u ODD2RNG): así la misma copia sirve en todos, como tools/release.py.
El token se toma de CODEBERG_TOKEN o, si no, de la configuración de tea (~/.config/tea/config.yml, el login
«codeberg»). Cada petición se reintenta unas veces si la red falla o tarda."""

from __future__ import annotations

import argparse
import json
import mimetypes
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from pathlib import Path

API = "https://codeberg.org/api/v1"
ROOT = Path(__file__).resolve().parent.parent
REPO = f"nivaca/{ROOT.name}"  # (la carpeta lleva el nombre del repositorio)
TRIES = 5
WAIT = 4  # seconds between tries, doubled each time
TIMEOUT = 600  # seconds for one request (a big zip takes a while to go up)


class CodebergError(Exception):
    pass


def token(login: str = "codeberg") -> str:
    """The token of the API: CODEBERG_TOKEN, else that of tea's login LOGIN."""
    if os.environ.get("CODEBERG_TOKEN"):
        return os.environ["CODEBERG_TOKEN"]
    path = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "tea" / "config.yml"
    try:
        text = path.read_text(encoding="utf-8")
    except OSError:
        raise CodebergError(f"no token: set CODEBERG_TOKEN, or log in with tea ({path})") from None
    # un YAML sencillo: se busca el bloque del login y su línea token, sin PyYAML
    found, inside = "", False
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith("- name:"):
            inside = stripped.split(":", 1)[1].strip().strip("'\"") == login
        elif inside and stripped.startswith("token:"):
            found = stripped.split(":", 1)[1].strip().strip("'\"")
            break
    if not found:
        raise CodebergError(f"no token for the login {login} in {path}")
    return found


def call(method: str, path: str, data: bytes | None = None, content_type: str = "application/json",
         key: str | None = None):
    """METHOD on API PATH with DATA; the JSON answered (None if empty). Tried again if the network fails."""
    url = path if path.startswith("http") else API + path
    headers = {"Authorization": f"token {key or token()}", "Accept": "application/json"}
    if data is not None:
        headers["Content-Type"] = content_type
    wait = WAIT
    for attempt in range(TRIES):
        request = urllib.request.Request(url, data=data, method=method, headers=headers)
        try:
            with urllib.request.urlopen(request, timeout=TIMEOUT) as answer:
                body = answer.read()
            return json.loads(body) if body else None
        except urllib.error.HTTPError as e:
            # un error de la API no mejora repitiendo, salvo los del servidor
            if e.code < 500 or attempt == TRIES - 1:
                raise CodebergError(f"{method} {url}: {e.code} {e.read()[:300].decode(errors='replace')}") from None
        except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
            if attempt == TRIES - 1:
                raise CodebergError(f"{method} {url}: {e}") from None
        time.sleep(wait)
        wait *= 2
    return None


def release(repo: str, tag: str) -> dict | None:
    """The release of TAG (None if there is none)."""
    try:
        return call("GET", f"/repos/{repo}/releases/tags/{urllib.parse.quote(tag)}")
    except CodebergError as e:
        if ": 404 " in str(e):
            return None
        raise


def make(repo: str, tag: str, title: str, notes: str) -> dict:
    """A new release of TAG (the tag must be on Codeberg already); the release made."""
    try:
        return call("POST", f"/repos/{repo}/releases",
                    json.dumps({"tag_name": tag, "name": title, "body": notes, "draft": False,
                                "prerelease": False}).encode())
    except CodebergError as e:
        # si el repositorio tiene apagada la unidad de versiones, decirlo
        hint = ("\n(Is the repository's Releases unit on? PATCH has_releases true.)"
                if "release" in str(e).lower() else "")
        raise CodebergError(f"Codeberg did not make the release: {e}{hint}") from None


def set_notes(repo: str, found: dict, notes: str) -> None:
    """NOTES as the text of the release FOUND."""
    call("PATCH", f"/repos/{repo}/releases/{found['id']}", json.dumps({"body": notes}).encode())


def upload(repo: str, tag: str, files: list[Path], found: dict | None = None) -> None:
    """FILES attached to the release of TAG; those of the same name there, deleted first (so they are replaced)."""
    found = found or release(repo, tag)
    if found is None:
        raise CodebergError(f"there is no release {tag} on Codeberg")
    names = {a["name"]: a["id"] for a in found.get("assets") or []}
    for path in files:
        if path.name in names:
            call("DELETE", f"/repos/{repo}/releases/{found['id']}/assets/{names[path.name]}")
        # Multipart by hand: urllib has no helper for it
        boundary = uuid.uuid4().hex
        kind = mimetypes.guess_type(path.name)[0] or "application/octet-stream"
        body = (f"--{boundary}\r\nContent-Disposition: form-data; name=\"attachment\"; filename=\"{path.name}\"\r\n"
                f"Content-Type: {kind}\r\n\r\n").encode() + path.read_bytes() + f"\r\n--{boundary}--\r\n".encode()
        call("POST", f"/repos/{repo}/releases/{found['id']}/assets?name={urllib.parse.quote(path.name)}", body,
             f"multipart/form-data; boundary={boundary}")


def create(repo: str, tag: str, title: str, notes: str, files: list[Path]) -> None:
    """The release of TAG, with TITLE, NOTES and FILES (made only if it isn't there)."""
    found = release(repo, tag) or make(repo, tag, title, notes)
    upload(repo, tag, files, found)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Releases on Codeberg, through its API (not tea).")
    parser.add_argument("--repo", default=REPO)
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("exists")
    p.add_argument("tag")
    p = sub.add_parser("create")
    p.add_argument("tag")
    p.add_argument("--title", required=True)
    p.add_argument("--notes", default="")
    p.add_argument("--notes-file", type=Path)
    p.add_argument("files", nargs="*", type=Path)
    p = sub.add_parser("upload")
    p.add_argument("tag")
    p.add_argument("files", nargs="+", type=Path)
    a = parser.parse_args(argv)
    try:
        if a.command == "exists":
            found = release(a.repo, a.tag)
            print("yes" if found else "no")
            return 0 if found else 1
        if a.command == "create":
            notes = a.notes_file.read_text(encoding="utf-8") if a.notes_file else a.notes
            create(a.repo, a.tag, a.title, notes, a.files)
        else:
            upload(a.repo, a.tag, a.files)
    except (CodebergError, OSError) as e:
        print(f"codeberg.py: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
