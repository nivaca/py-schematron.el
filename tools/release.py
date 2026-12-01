#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Nicolas Vaughan <nicolasvaughan@proton.me>
# This file is part of py-schematron. See the LICENSE file for details.
"""Publica la versión actual: python3 tools/release.py [--dry-run]
[--yes] [--skip-tests] [--notes FILE]

El mismo script sirve a cuatro repositorios (py-schematron; los complementos
py-schematron.el y py-schematron-vscode, que reciben su copia de
tools/sync-plugins.py; y ODD2RNG, cuya copia se hace a mano) y averigua en cuál
está:

  py-schematron         versión: el __version__ de py-schematron.py
                        notas:   su fila en la historia de versiones de README.md
                        archivo: py-schematron-v.VERSION.zip (tools/bundle-zip.py)
  py-schematron.el      versión: la cabecera Version de py-schematron.el
                        notas:   su sección de CHANGELOG.md
                        archivo: py-schematron.el-v.VERSION.zip (tools/bundle-zip.py)
  py-schematron-vscode  versión: package.json
                        notas:   su sección de CHANGELOG.md
                        archivos: validate-schematron-VERSION.vsix (npm run package) y
                                  py-schematron-vscode-v.VERSION.zip (git archive)
  ODD2RNG               versión: el __version__ de odd2rng.py
                        notas:   su sección de CHANGELOG.md
                        archivo: ODD2RNG-v.VERSION.zip (tools/bundle-zip.py)

Los archivos se hacen en build/release/, no en dist/, y allí van también sus
firmas y SHA256SUMS; la etiqueta es vVERSION.  De una versión publicada solo quedan
en dist/ el zip, el .vsix de la extensión y el código fuente del depósito
para Zenodo (NOMBRE-VERSIÓN-source.tar.gz).  En orden, el script:

  1. comprueba: que está en main, sin nada fuera de un commit, con una etiqueta
     nueva o ya puesta en este commit, que encontró las notas de la versión,
     (en un complemento) que sus copias de py-schematron.py y de los
     instaladores son iguales a las de ../py-schematron, que la clave de firma está en gpg y que existe
     packaging/RPM-GPG-KEY-REPO, su clave pública;
  2. corre las pruebas (las suites de unittest de los programas, cada archivo
     en un proceso propio, todos a la vez, con tools/test.py; las pruebas ERT
     del paquete de Emacs; las pruebas unitarias de la extensión); en
     py-schematron, si $PY_SCHEMATRON_CORPUS nombra un corpus, también
     tools/corpus-check.py, que compara los resultados con los de la última
     versión en cada documento, y se detiene si alguno cambió
     (--accept-corpus-changes, cuando el cambio es querido);
  3. hace los archivos en build/release/ y los firma con la clave del proyecto
     (SIGNING_KEY): una firma separada en ASCII, FILE.asc, y
     build/release/SHA256SUMS con su propio SHA256SUMS.asc; luego comprueba
     cada firma como lo haría un usuario, en un GNUPGHOME temporal que solo
     tiene la clave pública publicada, y la publicación se detiene si alguna
     no se comprueba;
  4. pone en el commit una etiqueta firmada (git tag --sign), la comprueba con
     git tag --verify contra la clave publicada y nada más, y sube main y la
     etiqueta a Codeberg y a GitHub; una etiqueta sin firmar que ya esté allí,
     en el mismo commit, se reemplaza por la firmada;
  5. crea la versión en Codeberg (con tea) y en GitHub (con gh), con las notas,
     los archivos, las firmas, SHA256SUMS y la clave pública (y pone al día las
     notas de una versión que ya existe);
  6. descarga cada archivo de las dos forjas y lo compara con el local;
  7. reúne el depósito para Zenodo en build/zenodo/ (tools/zenodo.py collect:
     el árbol de la etiqueta, firmado, con SHA256SUMS y la clave pública, cada
     firma comprobada solo con esa clave), lo sube a Zenodo y lo publica (un
     DOI nuevo), con el token de $ZENODO_TOKEN o del llavero, salvo con
     --no-zenodo; con --zenodo-draft queda como borrador, para publicarlo a
     mano;
  8. copia a dist/ el zip, el .vsix de la extensión y el código fuente (el
     .tar.gz del depósito), en lugar de los de versiones anteriores: dist/
     guarda solo el más nuevo de cada clase (.zip, .vsix, .tar.gz; un .rpm,
     si lo hubiera), sin firmas ni SHA256SUMS;
  9. borra build/release/ y build/zenodo/ (y build/, si no queda nada más en
     él): las forjas y Zenodo tienen lo que contenían, firmas incluidas.

Cada paso ya hecho se salta (una etiqueta firmada o una versión que existe, una
firma que sigue comprobándose, un archivo ya adjunto), así que después de un
fallo basta con volver a correr el script (build/release/ solo se borra al
final, cuando todo está publicado), y correrlo sobre una versión publicada
antes de que hubiera firmas le añade lo que le falta.  --dry-run hace los pasos
1 a 3 y dice lo que haría después.  Sin --yes, pregunta antes del paso 4.

Necesita git, gpg (con la clave de firma), tea (con la sesión "codeberg"), gh
(con la sesión de GitHub abierta) y, salvo con --no-zenodo, un token de Zenodo
en $ZENODO_TOKEN o en el llavero.
"""

import sys

if sys.version_info < (3, 15):
    sys.exit(f"release.py needs Python 3.15 or later; this is "
             f"Python {sys.version.split()[0]}.")

import argparse  # noqa: E402
import hashlib  # noqa: E402
import json  # noqa: E402
import os  # noqa: E402
import re  # noqa: E402
import shutil  # noqa: E402
import subprocess  # noqa: E402
import tempfile  # noqa: E402
import time  # noqa: E402
import urllib.request  # noqa: E402
from pathlib import Path  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
OWNER = "nivaca"
FORGES = {"Codeberg": "codeberg.org", "GitHub": "github.com"}
# La clave con que se firma todo lo publicado: la misma en todos los
# proyectos del autor (la que fija packaging/build-rpm.sh en los que hacen
# un RPM).  $SIGNING_KEY la cambia solo en una prueba o un caso raro.
SIGNING_KEY = "81870643CA221AF90C30554EBE6832CD35994948"
# Lo que se publica se hace y se firma en build/release/, no en dist/; de una versión publicada solo quedan
# en dist/ el zip, el .vsix y el código fuente, el más nuevo de cada uno.  Al final se borra, con build/zenodo/.
OUT = ROOT / "build" / "release"
SUMS = OUT / "SHA256SUMS"
ZENODO_OUT = ROOT / "build" / "zenodo"  # (where tools/zenodo.py collects the deposit)
DIST = ROOT / "dist"
# Only these kinds of file are kept in dist/, the newest of each
DIST_SUFFIXES = (".zip", ".vsix", ".tar.gz")


def keep_in_dist(files: list[Path], dist: Path = DIST) -> list[Path]:
    """Copy FILES (the zip, the .vsix, the source archive) to DIST, deleting their older versions there: the
    files of DIST named as each one but with another version.  A file not of DIST_SUFFIXES (a signature,
    SHA256SUMS) is not copied.
    Return the copies."""
    dist.mkdir(parents=True, exist_ok=True)
    kept = []
    for path in files:
        if not path.name.endswith(DIST_SUFFIXES):
            continue
        if not path.is_file():
            raise Failure(f"There is no {path}, to keep in {dist.name}/")
        for old in dist.glob(older_versions(path.name)):
            if old.name != path.name and old.is_file():
                old.unlink()
                say(f"  {dist.name}/{old.name} deleted (an older version)")
        target = dist / path.name
        shutil.copy2(path, target)
        say(f"  {path.name} kept in {dist.name}/")
        kept.append(target)
    return kept


def older_versions(name: str) -> str:
    """The glob of NAME's other versions: py-schematron-v.2.1.zip gives py-schematron-v.*.zip, and
    ODD2RNG-1.0-source.tar.gz gives ODD2RNG-*-source.tar.gz, validate-schematron-0.6.1.vsix gives
    validate-schematron-*.vsix."""
    # La versión es lo que va de después de "-" o "-v." hasta el sufijo
    m = re.fullmatch(r"(.+?-(?:v\.)?)\d[\w.]*?((?:-source)?\.(?:zip|vsix|tar\.gz))", name)
    if not m:
        raise Failure(f"No version in {name}")
    return f"{glob_escape(m.group(1))}*{m.group(2)}"


def glob_escape(text: str) -> str:
    return re.sub(r"([*?\[])", r"[\1]", text)


def clean_up():
    """Once all is published: build/release/ and build/zenodo/ deleted, and build/ too if nothing else is in it
    (keep_in_dist has copied the zip, the .vsix and the source to dist/; the forges and Zenodo have it all)."""
    for folder in (OUT, ZENODO_OUT):
        if folder.exists():
            shutil.rmtree(folder)
            say(f"  {folder.relative_to(ROOT)}/ deleted")
    try:
        OUT.parent.rmdir()          # (solo si quedó vacía)
    except OSError:
        pass


def zenodo_token() -> bool:
    """Whether tools/zenodo.py finds a Zenodo token, in $ZENODO_TOKEN or
    in the desktop keyring (secret-tool)."""
    tool = os.path.join(os.path.dirname(os.path.dirname(
        os.path.abspath(__file__))), "tools", "zenodo.py")
    done = subprocess.run([sys.executable, tool, "check-token"],
                          capture_output=True, check=False)
    return done.returncode == 0


class Failure(Exception):
    """A check or a step that failed; its text is said and the script stops."""


def say(text=""):
    print(text, flush=True)


def run(*cmd, cwd=ROOT, env=None, capture=True, check=True):
    """Run a command; return its stdout (or None when not captured)."""
    p = subprocess.run(cmd, cwd=cwd, env=env, text=True,
                       capture_output=capture)
    if check and p.returncode != 0:
        detail = (p.stderr or p.stdout or "").strip() if capture else ""
        raise Failure(f"{' '.join(map(str, cmd))} failed ({p.returncode})"
                      + (f":\n{detail}" if detail else ""))
    return p.stdout if capture else None


def git(*args, check=True):
    return run("git", *args, check=check).strip()


# ------------------------------------------------------------------ the signatures

def signing_key() -> str:
    return os.environ.get("SIGNING_KEY") or SIGNING_KEY


def public_key(repo: str) -> Path:
    """The public key published with every release of REPO."""
    return ROOT / "packaging" / f"RPM-GPG-KEY-{repo}"


def key_fingerprints(public: Path) -> list[str]:
    """The fingerprints of the keys (and subkeys) in the file PUBLIC."""
    out = run("gpg", "--batch", "--show-keys", "--with-colons", str(public), cwd=ROOT)
    return [line.split(":")[9] for line in out.splitlines() if line.startswith("fpr:")]


class PublicOnly:
    """A temporary GNUPGHOME that knows only PUBLIC, as a user's would after
    importing the published key; entering gives the environment to run gpg
    (or git tag --verify) in.  Never the system's keys."""

    def __init__(self, public: Path):
        self.public = public

    def __enter__(self):
        self.dir = tempfile.TemporaryDirectory(prefix="release-gpg-")
        home = Path(self.dir.name)
        home.chmod(0o700)          # (gpg quiere su carpeta solo para el usuario)
        self.env = dict(os.environ, GNUPGHOME=str(home))
        run("gpg", "--batch", "--quiet", "--import", str(self.public), env=self.env)
        return self.env

    def __exit__(self, *exc):
        # Un GNUPGHOME nuevo arranca keyboxd o gpg-agent: se detienen antes
        # de borrar la carpeta.
        subprocess.run(["gpgconf", "--kill", "all"], env=self.env, capture_output=True)
        self.dir.cleanup()


def signature_ok(path: Path, env) -> bool:
    asc = path.with_name(path.name + ".asc")
    return asc.is_file() and subprocess.run(
        ["gpg", "--batch", "--verify", str(asc), str(path)], env=env,
        capture_output=True).returncode == 0


def sign_files(files: list[Path], key: str, public: Path, sums: Path) -> list[Path]:
    """Sign FILES and SUMS, which lists their SHA-256 as sha256sum -c reads it,
    with KEY, and check every signature with only PUBLIC known.  A signature
    that still verifies is kept, so that running again changes nothing.
    Return what is published: the files, SUMS, the signatures and PUBLIC."""
    names = [f.name for f in files]
    if len(set(names)) != len(names):     # (SHA256SUMS va por nombre)
        raise Failure("Two files to publish have the same name")
    text = "".join(f"{sha256(f.read_bytes())}  {f.name}\n" for f in files)
    if not sums.is_file() or sums.read_text(encoding="utf-8") != text:
        sums.write_text(text, encoding="utf-8")
    signed = files + [sums]
    with PublicOnly(public) as env:
        for path in signed:
            if signature_ok(path, env):
                say(f"  {path.name}.asc: kept, it verifies")
                continue
            p = subprocess.run(["gpg", "--batch", "--yes", "--local-user", key, "--armor",
                                "--detach-sign", "--output", f"{path}.asc", str(path)],
                               capture_output=True, text=True)
            if p.returncode != 0:
                raise Failure(f"gpg could not sign {path.name} with {key} (is the key's "
                              f"passphrase cached?):\n{p.stderr.strip()}")
            say(f"  {path.name}.asc: signed")
        bad = [p.name for p in signed if not signature_ok(p, env)]
    if bad:
        raise Failure(f"These do not verify with the published key {public.name}: "
                      + ", ".join(bad))
    say(f"  every signature verifies with only {public.name}")
    return signed + [p.with_name(p.name + ".asc") for p in signed] + [public]


def tag_verifies(tag: str, public: Path) -> bool:
    """Whether TAG is a signed tag that verifies with only PUBLIC known."""
    with PublicOnly(public) as env:
        return subprocess.run(["git", "tag", "--verify", tag], cwd=ROOT, env=env,
                              capture_output=True).returncode == 0


# ------------------------------------------------------------------ the three kinds

def read(path: Path) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def changelog_notes(version: str) -> str | None:
    """The section of CHANGELOG.md headed "## VERSION ...", without its heading."""
    m = re.search(rf"^## {re.escape(version)}\b.*?\n(.*?)(?=^## |\Z)", read("CHANGELOG.md"),
                  re.M | re.S)
    return m.group(1).strip() if m else None


def readme_notes(version: str) -> str | None:
    """The text of the row "| **VERSION** | date | text |" of README.md."""
    m = re.search(rf"^\| \*\*{re.escape(version)}\*\* \| [^|]+ \| (.*) \|$", read("README.md"), re.M)
    return m.group(1).strip() if m else None


class Program:
    repo = "py-schematron"

    def version(self):
        m = re.search(r'^__version__\s*=\s*"([^"]+)"', read("py-schematron.py"), re.M)
        return m.group(1) if m else None

    def notes(self, version):
        return readme_notes(version)

    def asset(self, version):
        return OUT / f"py-schematron-v.{version}.zip"

    def assets(self, version):
        """Every file of the release (the first, the one the notes name)."""
        return [self.asset(version)]

    def footer(self, name):
        return (f"File: `{name}`, the scripts, the tests and the documentation.")

    accept_corpus_changes = False

    def test(self):
        # Las pruebas a la vez, cada archivo en un proceso propio (tools/test.py)
        run(sys.executable, "tools/test.py", capture=False)
        check = ROOT / "tools" / "corpus-check.py"
        if not (check.is_file() and os.environ.get("PY_SCHEMATRON_CORPUS")):
            say("  (no corpus check: set PY_SCHEMATRON_CORPUS to the folders of your documents)")
            return
        say("== the corpus check")
        result = subprocess.run([sys.executable, str(check)], cwd=ROOT)
        if result.returncode == 1 and not self.accept_corpus_changes:
            raise Failure("Results changed on the corpus (above); if that is meant, "
                          "run again with --accept-corpus-changes")
        if result.returncode not in (0, 1):
            raise Failure(f"tools/corpus-check.py failed ({result.returncode})")

    def build(self, version):
        run(sys.executable, "tools/bundle-zip.py", "--output", str(OUT), capture=False)


class Emacs:
    repo = "py-schematron.el"

    def version(self):
        m = re.search(r"^;; Version: (\S+)", read("py-schematron.el"), re.M)
        return m.group(1) if m else None

    def notes(self, version):
        return changelog_notes(version)

    def asset(self, version):
        return OUT / f"py-schematron.el-v.{version}.zip"

    def assets(self, version):
        return [self.asset(version)]

    def footer(self, name):
        return ("With Straight: `M-x straight-pull-package RET py-schematron`, then restart "
                f"Emacs.\n\nFile: `{name}`, the package, its copy of py-schematron.py, the "
                "README, the changelog, the tests, py-schematron's installers (for "
                "`M-x py-schematron-setup`) and the trang installer.")

    @staticmethod
    def emacs():
        """An Emacs that runs in batch mode (a wrapper named emacs, say one
        that calls emacsclient, is passed over): $EMACS, or the first one."""
        candidates = [os.environ.get("EMACS")] + [
            str(Path(d) / "emacs") for d in os.environ.get("PATH", "").split(os.pathsep) if d]
        for e in filter(None, candidates):
            if not os.access(e, os.X_OK):
                continue
            env = dict(os.environ, PATH=os.pathsep.join([str(Path(e).parent), os.environ.get("PATH", "")]))
            p = subprocess.run([e, "--batch", "-Q", "--eval", "(princ emacs-version)"],
                               env=env, capture_output=True, text=True)
            if p.returncode == 0 and re.fullmatch(r"\d+(\.\d+)+", p.stdout.strip()):
                return e, env
        raise Failure("No Emacs found that runs in batch mode; name one with EMACS=...")

    def test(self):
        e, env = self.emacs()

        def tool(var, name):
            if os.environ.get(var):
                return os.environ[var]
            found = shutil.which(name) or (Path.home() / "bin" / name)
            return str(found) if Path(found).is_file() else None
        env.setdefault("PYSCH_PYTHON", sys.executable)
        for var, name in (("JING", "jing"), ("PYSCH_TRANG", "trang")):
            if (found := tool(var, name)):
                env[var] = found
        flycheck = Path.home() / ".emacs.d" / "straight" / "build" / "flycheck"
        if "FLYCHECK_DIR" not in env and flycheck.is_dir():
            env["FLYCHECK_DIR"] = str(flycheck)
        missing = [v for v in ("JING", "PYSCH_TRANG", "FLYCHECK_DIR") if v not in env]
        if missing:
            say(f"  (not set, so some tests are skipped: {', '.join(missing)})")
        run(e, "--batch", "-Q", "-L", ".", "-l", "test/py-schematron-tests.el",
            "-f", "ert-run-tests-batch-and-exit", env=env, capture=False)

    def build(self, version):
        run(sys.executable, "tools/bundle-zip.py", "--output", str(OUT), capture=False)


class VSCode:
    repo = "py-schematron-vscode"

    def version(self):
        return json.loads(read("package.json")).get("version")

    def notes(self, version):
        return changelog_notes(version)

    def asset(self, version):
        return OUT / f"validate-schematron-{version}.vsix"

    def assets(self, version):
        return [self.asset(version), self.source_zip(version)]

    def source_zip(self, version):
        return OUT / f"py-schematron-vscode-v.{version}.zip"

    def footer(self, name):
        return ("Install it from the Visual Studio Marketplace, or with this `.vsix`: "
                f"`code --install-extension {name}`.\n\nFiles: `{name}`, the extension; "
                f"`{self.source_zip(self.version()).name}`, its source.")

    def test(self):
        env = dict(os.environ)
        env.setdefault("VALIDATE_PYTHON", sys.executable)
        run("npm", "test", env=env, capture=False)

    def build(self, version):
        # (npm run package lo deja en build/release/: vsce package -o build/release/)
        run("npm", "run", "package", capture=False)
        # El código fuente, el árbol de HEAD, en un zip aparte
        zip_path = self.source_zip(version)
        run("git", "archive", "--format=zip", f"--prefix={zip_path.stem}/",
            "--output", str(zip_path), "HEAD", capture=False)


class Odd2rng(Program):
    repo = "ODD2RNG"

    def version(self):
        m = re.search(r'^__version__\s*=\s*"([^"]+)"', read("odd2rng.py"), re.M)
        return m.group(1) if m else None

    def notes(self, version):
        return changelog_notes(version)

    def asset(self, version):
        return OUT / f"ODD2RNG-v.{version}.zip"

    def footer(self, name):
        return (f"File: `{name}`, the script, its installer, the tests and the documentation.")

    def test(self):
        run(sys.executable, "tools/test.py", capture=False)


def kind():
    if (ROOT / "odd2rng.py").is_file():
        return Odd2rng()
    if (ROOT / "py-schematron.el").is_file():
        return Emacs()
    if (ROOT / "package.json").is_file():
        return VSCode()
    if (ROOT / "py-schematron.py").is_file():
        return Program()
    raise Failure(f"{ROOT} is none of the four repositories")


# ------------------------------------------------------------------ the forges

def tea_api(*args):
    """tea api against Codeberg; the JSON it answers (tea retries are ours)."""
    for attempt in range(3):
        p = subprocess.run(["tea", "api", "--login", "codeberg", *args],
                           cwd=ROOT, capture_output=True, text=True)
        try:
            return json.loads(p.stdout)
        except json.JSONDecodeError:
            if attempt == 2:
                raise Failure(f"tea api {' '.join(args)}: {(p.stderr or p.stdout).strip()}")
            time.sleep(3)


def codeberg_release(k, tag, body, assets):
    path = f"/repos/{OWNER}/{k.repo}/releases"
    rel = tea_api(f"{path}/tags/{tag}")
    if rel.get("id"):
        say(f"  Codeberg: the release {tag} exists")
        if (rel.get("body") or "").strip() != body.strip():
            with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
                json.dump({"body": body}, f)
            try:
                tea_api("-X", "PATCH", f"{path}/{rel['id']}", "-d", f"@{f.name}")
            finally:
                os.unlink(f.name)
            say("  Codeberg: its notes brought up to date")
    else:
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            json.dump({"tag_name": tag, "name": tag, "body": body}, f)
        try:
            rel = tea_api("-X", "POST", path, "-d", f"@{f.name}")
        finally:
            os.unlink(f.name)
        if not rel.get("id"):
            raise Failure(f"Codeberg did not make the release: {rel.get('message', rel)}"
                          + ("\n(Is the repository's Releases unit on? PATCH has_releases true.)"
                             if "release" in str(rel.get("message", "")).lower() else ""))
        say(f"  Codeberg: release {tag} made")
    attached = {a.get("name") for a in rel.get("assets") or []}
    for asset in assets:
        if asset.name in attached:
            say(f"  Codeberg: {asset.name} is attached")
        else:
            run("tea", "releases", "assets", "create", "--login", "codeberg",
                "--repo", f"{OWNER}/{k.repo}", tag, str(asset))
            say(f"  Codeberg: {asset.name} attached")


def github_release(k, tag, body, assets):
    slug = f"{OWNER}/{k.repo}"
    p = subprocess.run(["gh", "release", "view", tag, "-R", slug, "--json", "assets,body"],
                       cwd=ROOT, capture_output=True, text=True)
    with tempfile.NamedTemporaryFile("w", suffix=".md", delete=False) as f:
        f.write(body)
    try:
        if p.returncode != 0:
            run("gh", "release", "create", tag, *map(str, assets), "-R", slug, "--verify-tag",
                "--title", tag, "--notes-file", f.name)
            say(f"  GitHub: release {tag} made, with {', '.join(a.name for a in assets)}")
            return
        say(f"  GitHub: the release {tag} exists")
        rel = json.loads(p.stdout)
        if (rel.get("body") or "").strip() != body.strip():
            run("gh", "release", "edit", tag, "-R", slug, "--notes-file", f.name)
            say("  GitHub: its notes brought up to date")
    finally:
        os.unlink(f.name)
    attached = {a.get("name") for a in rel.get("assets", [])}
    for asset in assets:
        if asset.name in attached:
            say(f"  GitHub: {asset.name} is attached")
        else:
            run("gh", "release", "upload", tag, str(asset), "-R", slug)
            say(f"  GitHub: {asset.name} attached")


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def verify(k, tag, assets):
    for asset in assets:
        local = sha256(asset.read_bytes())
        for forge, host in FORGES.items():
            url = f"https://{host}/{OWNER}/{k.repo}/releases/download/{tag}/{asset.name}"
            for attempt in range(5):
                try:
                    with urllib.request.urlopen(url, timeout=60) as r:
                        remote = sha256(r.read())
                    break
                except OSError as e:
                    if attempt == 4:
                        raise Failure(f"{forge}: could not download {url}: {e}")
                    time.sleep(5)
            if remote != local:
                raise Failure(f"{forge}: {asset.name} differs from the local file "
                              f"({remote[:16]} against {local[:16]})")
            say(f"  {forge}: {asset.name} is the same file ({local[:16]})")


# ------------------------------------------------------------------ the steps

def checks(k, notes_file):
    version = k.version()
    if not version:
        raise Failure("No version found")
    tag = f"v{version}"
    branch = git("rev-parse", "--abbrev-ref", "HEAD")
    if branch != "main":
        raise Failure(f"On branch {branch}, not main")
    dirty = git("status", "--porcelain", "--untracked-files=no")
    if dirty:
        raise Failure(f"Uncommitted changes:\n{dirty}")
    head = git("rev-parse", "HEAD")
    tagged = git("rev-parse", "-q", "--verify", f"refs/tags/{tag}^{{commit}}", check=False)
    if tagged and tagged != head:
        raise Failure(f"The tag {tag} exists on another commit ({tagged[:7]}); "
                      f"is the version bumped?")
    if notes_file:
        notes = Path(notes_file).read_text(encoding="utf-8").strip()
    else:
        notes = k.notes(version)
        if not notes:
            raise Failure(f"No release notes for {version} (in "
                          f"{'README.md' if type(k) is Program else 'CHANGELOG.md'}); "
                          f"write them, or give --notes FILE")
    if isinstance(k, (Emacs, VSCode)):
        main = ROOT.parent / "py-schematron"
        if (main / "py-schematron.py").is_file():
            # el programa y los instaladores que el complemento lleva consigo
            for rel in ("py-schematron.py", "installers/install.py", "installers/install.sh",
                        "installers/install.ps1"):
                ours = ROOT / rel
                if not ours.is_file() or (main / rel).read_bytes() != ours.read_bytes():
                    raise Failure(f"This copy of {rel} is not the same as {main / rel}; "
                                  f"run tools/sync-plugins.py there and commit")
        else:
            say(f"  (no {main / 'py-schematron.py'} to compare the copies of py-schematron.py "
                f"and the installers with)")
    key, public = signing_key(), public_key(k.repo)
    if subprocess.run(["gpg", "--batch", "--list-secret-keys", key],
                      capture_output=True).returncode != 0:
        raise Failure(f"The signing key {key} is not in this machine's gpg")
    if not public.is_file():
        raise Failure(f"There is no {public.relative_to(ROOT)}, the public key published "
                      f"with the release (gpg --armor --export {key} > it)")
    if key not in key_fingerprints(public):
        raise Failure(f"{public.relative_to(ROOT)} is not the public key of {key}")
    return version, tag, bool(tagged), notes


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="tools/release.py",
        description="Test, build, tag, push and release the current version on Codeberg "
                    "and GitHub, then check the downloads.")
    parser.add_argument("--dry-run", action="store_true",
                        help="check, test and build, and say what would follow; change nothing")
    parser.add_argument("--yes", action="store_true", help="do not ask before tagging and pushing")
    parser.add_argument("--skip-tests", action="store_true", help="do not run the tests")
    parser.add_argument("--accept-corpus-changes", action="store_true",
                        help="py-schematron: go on although tools/corpus-check.py found changed results")
    parser.add_argument("--no-zenodo", action="store_true",
                        help="don't upload the deposit to Zenodo (by default it is uploaded and "
                             "published, with the token in $ZENODO_TOKEN or the keyring)")
    parser.add_argument("--zenodo-draft", action="store_true",
                        help="upload it to Zenodo as a draft, not published")
    parser.add_argument("--notes", metavar="FILE",
                        help="the release notes, instead of those of the changelog or README")
    args = parser.parse_args(argv)
    try:
        # Sin token se para aquí, antes de hacer nada, y no al final
        if not args.no_zenodo and not args.dry_run and not zenodo_token():
            raise Failure("the upload to Zenodo needs a token (see tools/zenodo.py check-token); "
                          "--no-zenodo leaves it out")
        k = kind()
        k.accept_corpus_changes = args.accept_corpus_changes
        say(f"== {k.repo}: checks")
        version, tag, tagged, notes = checks(k, args.notes)
        say(f"  version {version}, tag {tag}" + (" (exists on this commit)" if tagged else ""))
        if args.skip_tests:
            say("== tests skipped")
        else:
            say("== tests")
            k.test()
        say("== the file")
        OUT.mkdir(parents=True, exist_ok=True)
        k.build(version)
        # (el primero es el archivo principal, el que nombran las notas)
        files = k.assets(version)
        asset = files[0]
        for made in files:
            if not made.is_file():
                raise Failure(f"The build did not make {made}")
            say(f"  {made.relative_to(ROOT)} ({made.stat().st_size:,} bytes)")
        say("== signatures")
        key, public = signing_key(), public_key(k.repo)
        assets = sign_files(files, key, public, SUMS)
        fpr = " ".join(key[i:i + 4] for i in range(0, len(key), 4))
        body = (f"{notes}\n\n{k.footer(asset.name)}\n\n"
                f"Every file is signed with the project's key ({fpr}): `FILE.asc` is the "
                f"signature of `FILE`, and `SHA256SUMS`, signed too, lists their SHA-256. "
                f"To check one: `gpg --import {public.name}`, then "
                f"`gpg --verify {asset.name}.asc {asset.name}`.\n")
        if args.dry_run:
            upload = " and upload it as a draft" if args.zenodo_draft else " and publish it"
            zenodo = "collect the deposit for Zenodo" + ("" if args.no_zenodo else upload)
            say(f"== dry run: would tag {tag}, push main and {tag} to Codeberg and GitHub, "
                f"release with these notes, {zenodo}, keep the zip, the .vsix and the source in "
                f"{DIST.relative_to(ROOT)}/, and at the end delete "
                f"{OUT.relative_to(ROOT)}/ and {ZENODO_OUT.relative_to(ROOT)}/:\n")
            say(body)
            return
        if not args.yes:
            answer = input(f"Tag {tag}, push and release {k.repo} {version}? [y/N] ")
            if answer.strip().lower() not in ("y", "yes"):
                say("Stopped; nothing was tagged or pushed.")
                return
        say("== tag and push")
        if tagged and tag_verifies(tag, public):
            say(f"  {tag} is signed")
        else:
            # Una etiqueta sin firma en este mismo commit (de antes de que se
            # firmara todo) se reemplaza por una firmada.
            git("tag", "--force", "--sign", "--local-user", key, "--message", tag, tag)
            say(f"  tagged {tag}, signed" + (" (it was not)" if tagged else ""))
        if not tag_verifies(tag, public):
            raise Failure(f"git tag --verify {tag} fails with only {public.name}")
        say(f"  git tag --verify {tag}: good, with only {public.name}")
        local_tag = git("rev-parse", f"refs/tags/{tag}")
        for forge, host in FORGES.items():
            url = f"git@{host}:{OWNER}/{k.repo}.git"
            remote = git("ls-remote", url, f"refs/tags/{tag}").split("\t")[0]
            # (si la forja tiene la etiqueta vieja, sin firma, se fuerza: es el mismo commit)
            ref = f"+refs/tags/{tag}" if remote and remote != local_tag else tag
            git("push", url, "main", ref)
            say(f"  {forge}: pushed main and {tag}"
                + (" (the signed tag replaces the old one)" if ref.startswith("+") else ""))
        say("== releases")
        codeberg_release(k, tag, body, assets)
        github_release(k, tag, body, assets)
        say("== check the downloads")
        verify(k, tag, assets)
        # The deposit for Zenodo: always made, uploaded and published unless --no-zenodo (a draft with --zenodo-draft)
        say("== Zenodo")
        zenodo = [sys.executable, str(ROOT / "tools" / "zenodo.py")]
        run(*zenodo, "collect", "--tag", tag, capture=False)
        if args.no_zenodo:
            say("  not uploaded (--no-zenodo)")
        else:
            run(*zenodo, "upload", *([] if args.zenodo_draft else ["--publish"]), capture=False)
        say("== keep in dist/")
        keep_in_dist([*files, ZENODO_OUT / f"{k.repo}-{version}-source.tar.gz"])
        say("== clean up")
        clean_up()
        say(f"== {k.repo} {version} released")
    except Failure as e:
        sys.exit(f"release.py: {e}")


if __name__ == "__main__":
    main()
