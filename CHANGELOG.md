# Changelog

All notable changes to py-schematron for Emacs. The releases, with their
zip files, are on
[GitHub](https://github.com/nivaca/py-schematron.el/releases). Until
0.2.0 they were published in
[py-schematron](https://github.com/nivaca/py-schematron/releases), as
`emacs-vVERSION`.

## 1.3.1 — 2027-01-01 (py-schematron.py 2.11)

- The documentation was revised, in English and in Spanish: plainer wording,
  no contractions, and curly quotes in the Spanish.
- Its copy of `py-schematron.py` is that of 2.11, which works as 2.10.

## 1.3.0 — 2026-12-29 (py-schematron.py 2.10)

- Python 3.14 or later is enough (it was 3.15), for `py-schematron.py`, the
  installers that `M-x py-schematron-setup` runs and the tools.
- The Zenodo deposit holds the source of the tag as a `.zip`
  (`py-schematron.el-VERSION-source.zip`, made by `git archive`), with its
  signature, a signed `SHA256SUMS` and the public key; before, it was a
  `.tar.gz`. `dist/` no longer keeps a copy of it: the ZIP of the release,
  kept there, has the same files. `tools/zenodo.py` still takes a deposit
  with a `.tar.gz`, as older drafts have.

## 1.2.1 — 2026-12-15 (py-schematron.py 2.9)

- A RelaxNG schema that jing rejects (for example `duplicate attribute
  "type"`) is reported as an error on the document's first line, with
  jing's message. It used to pass in silence: jing checks nothing then,
  and its errors, about the schema and not the document, were dropped, so
  the document looked valid.
- `tools/test.py` runs the ERT tests at once, each in an Emacs of its own:
  the suite takes about 4 seconds instead of 17. The release script
  (`tools/release.py`, from py-schematron) runs it.

## 1.2.0 — 2026-12-15 (py-schematron.py 2.9)

- `M-x py-schematron-reload-schema` makes Emacs take up a changed schema:
  it makes the RelaxNG file again from its ODD when the ODD is newer
  (with odd2rng.py, `py-schematron-odd2rng`), downloads a remote schema
  again, converts and reloads nxml's copy, and checks the buffer and every
  other open buffer that uses the same schema.
- `M-x py-schematron-make-rng` makes the RelaxNG file from an ODD (with
  its Schematron rules): the visited ODD, or the ODD of the document's
  schema, into `out/NAME.rng`; open documents checked against it take it
  up.
- The help of `py-schematron-refresh-schema` said that a downloaded
  schema is kept for a day; it is kept until it is downloaded again.
- The release script (`tools/release.py`) makes the tag with the address of
  the signing key as the tagger's, so that GitHub shows the tag as verified.

## 1.1.2 — 2026-12-05 (py-schematron.py 2.9)

- Many problems in a long document no longer freeze Emacs after a check:
  they are placed in the buffer in one pass. 2,600 problems in a
  64,000-line document took 10.5 seconds, and now take 0.04.
- jing starts at the same time as py-schematron.py, with the schema of
  the buffer's last check; if py-schematron.py names another, jing runs
  again with that one. From the second check on, a 26,700-line edition
  is checked in 0.38 seconds instead of 0.55.

## 1.1.1 — 2026-12-01 (py-schematron.py 2.9)

- Releases are published on GitHub only; the Codeberg repository is no
  longer kept up to date. The package's URL, its group's link, the About
  text and the setup's error message name GitHub only.
- The copy of py-schematron.py is that of py-schematron 2.9, and the
  copies of its installer, `tools/release.py` and `tools/zenodo.py` come
  from it too: the installer downloads from GitHub alone.
- The tests on Windows and macOS run only when the workflow is started by
  hand.
- Spanish texts say “línea de comandos” for the command line.

## 1.1.0 — 2026-12-01 (py-schematron.py 2.8)

- The copy of the installers comes from py-schematron with its new `--link`
  mode (for clones; the package does not use it).

- **`M-x py-schematron-setup` installs saxonche and lxml.** The package
  now carries a copy of py-schematron's installers (`installers/`), and
  the command runs it, after asking: `install.sh` with `sh`, or
  `install.ps1` with PowerShell on Windows. It needs Python 3.15 or later
  and the internet. What the installer prints appears in the buffer
  `*py-schematron install*` as it comes. If it fails, the buffer and the
  echo area give the installer's own reason (its last lines) and the
  common causes; if it works, the open buffers are checked again, or a
  message says that `py-schematron-python` still names another Python.
  The messages about a missing Python or library now point to the
  command, and `M-x py-schematron-check-setup` also says where the
  installer is and whether its Python is installed.
- The copy of py-schematron.py also finds the TEI stylesheets that the
  installer downloaded, so ODD schemas work after `M-x
  py-schematron-setup`.
- Six tests more (52): the command lines, the reason of a failure, a fake
  installer that works and one that fails, and, with `PYSCH_SETUP=1`, the
  real installer into a temporary home folder.

- The copy of py-schematron.py agrees in number in its text report when
  there is one offender ("1 infracción", not "1 infracciones").

- `tools/zenodo.py`: the description of the deposit is now the whole README
  of the tag, in HTML. The draft also gets the contributor (the project
  leader), the languages, the copyright, the repository on GitHub, the
  programming language and the development status, these last through
  Zenodo's records API (its deposit API does not take them). The token can
  be kept in the desktop keyring
  (`secret-tool store --label="Zenodo token" service zenodo`) instead of
  `$ZENODO_TOKEN`; `tools/zenodo.py check-token` says whether there is one.

- `tools/zenodo.py` prepares the deposit of a release for Zenodo. `collect`
  puts in `build/zenodo/` the tree of the tag as
  `py-schematron.el-VERSION-source.tar.gz`, with its signature, a signed
  `SHA256SUMS` of the deposit and the public key, and checks every signature
  with only that key (`--packages` adds the files of the release). `upload`
  sends it to Zenodo as a draft, a new version of the deposit if there is
  one already, and never publishes it. `tools/release.py` now collects the
  deposit after the tag and uploads it as a draft, unless `--no-zenodo`. The
  metadata are in `.zenodo.json`.
- `tools/zenodo.py`: the description of the deposit leaves out the line
  that points to the README in other languages and the Screenshots section,
  whose images Zenodo does not show.
- `tools/release.py` now publishes each release on Zenodo
  (`tools/zenodo.py upload --publish`), instead of leaving a draft;
  `--zenodo-draft` still leaves one. `tools/zenodo.py publish` publishes a
  draft already there (by default the one waiting with the project's title).
- `tools/release.py` makes the zip, its signature and `SHA256SUMS` in
  `build/release/` (`tools/bundle-zip.py` puts it there too), and
  `tools/zenodo.py` the deposit in `build/zenodo/`; both are published from
  there and deleted at the end of the release. Only the zip and the source
  archive of the deposit (`.tar.gz`) are kept in `dist/`, the newest of
  each, in place of older ones; the signatures and `SHA256SUMS` are not.

## 1.0.2 — 2026-11-23 (py-schematron.py 2.7)

- Where nxml's Unicode categories are old (Emacs bug#82282), the package
  now rebuilds them from Emacs's table of the general-category property,
  which gives each character's category by name, as characters.el does.
  The Emacs maintainer suggested it.  The categories are the same as
  before; only the code is simpler.

## 1.0.1 — 2026-11-21 (py-schematron.py 2.7)

- `docs/THIRD-PARTY.md` (and `docs/THIRD-PARTY_es.md`, in Spanish): the
  open-source software the package uses, and the licence of each: Emacs,
  Flycheck, Python, saxonche, lxml, jing, trang, the TEI Stylesheets, and
  the tools used to test it. None of it is distributed with the package.
- Carries py-schematron.py 2.7.

## 1.0.0 — 2026-11-19 (py-schematron.py 2.6)

- **The former names are gone**, as announced in 0.8.0: the
  `py-xmlvalidate-…` options and commands, obsolete aliases since then,
  and `py-xmlvalidate.el`, which made `(require 'py-xmlvalidate)` work.
  A configuration that still uses them must change to the
  `py-schematron` names (see "Moving from py-xmlvalidate" in the README).
- With this, the package's names and settings are stable.

## 0.11.0 — 2026-11-19 (py-schematron.py 2.6)

- The fixes for nxml's XSD datatypes now go in when the mode is turned on
  in an nxml-mode buffer, before nxml compiles the schema to validate it,
  instead of when nxml loads its XSD code: loading the package alone
  changes nothing in Emacs, as packages should (`package-lint` warned
  about the `with-eval-after-load` forms that did it).
- `package-lint` runs on GitHub with the tests; it finds nothing.
- Carries py-schematron.py 2.6.

## 0.10.1 — 2026-11-19

- **An untrusted file was checked on Windows.** The Flymake backend left
  the `trusted-content` rule to Flymake, which does not call backends for
  an untrusted file on most systems, but does on Windows; there, a
  document outside `trusted-content` was checked, and its schema run. The
  backend now refuses such a file itself, as the Flycheck checker already
  did. (Found by the new tests on Windows.)

## 0.10.0 — 2026-11-19

- **jing on Windows.** `py-schematron-jing` can name a `jing.jar`, which
  the package runs with Java (`java -jar`), or a whole command line, as a
  list; when the program is not found, the `jing.jar` named by the
  variable `JING_JAR` is used. Windows has no `jing` command, so the
  RelaxNG check could not run there before. `M-x py-schematron-check-setup`
  shows the command it will use.
- On Windows, the test of an untrusted file checks that nothing runs, as
  Flymake there calls the backend instead of disabling it.

## 0.9.3 — 2026-11-19 (py-schematron.py 2.2)

- `M-x py-schematron-trust-file` could stop with "Selecting deleted
  buffer": starting the checks of the buffers it trusts can kill other
  buffers on the way, those of a cancelled check. It now skips them; so
  does the reloading of nxml's schema after a conversion.
- On Windows, the program's lines end with CR LF; the package now reads
  its output with the line ends detected, so the About buffer, for one,
  shows no stray `^M`.

## 0.9.2 — 2026-11-19 (py-schematron.py 2.2)

- **Accented letters on Windows.** The package read the program's output
  with the system's code page, which on Windows is not UTF-8, so every
  accented letter in the messages, the rules' own included, came out
  garbled ("no estÃ¡ bien formado"). It now reads it as UTF-8, which is
  what py-schematron.py writes, in the checks, the report and the About
  and setup buffers.
- The tests pass on Windows and macOS too: GNU's own Windows build of
  Emacs is used there, a test's small web server talks through a pipe,
  and the test folders are deleted the way Windows allows.

## 0.9.1 — 2026-11-19 (py-schematron.py 2.2)

- **The former names will go in 1.0.** The `py-xmlvalidate-…` options and
  commands (obsolete aliases since 0.8.0) and `py-xmlvalidate.el` will be
  removed in version 1.0; a configuration that still uses them should
  change to the `py-schematron` names.
- The tests run on GitHub on Windows too at every push, and on macOS for
  each release, besides Linux; two of them no longer assume a Unix system.
- Carries py-schematron.py 2.2.

## 0.9.0 — 2026-11-19 (py-schematron.py 2.1)

- **No Python to set up by hand.** py-schematron 2.1 has an installer for
  Linux, macOS and Windows that makes a Python environment with saxonche
  and lxml. While `py-schematron-python` is nil, now its default, the
  package uses that environment's Python if it is installed, and
  `python3` otherwise. A value already set keeps working as before.
- The setup steps (*Before you start*) start with the installer; a
  virtual environment of your own remains as an alternative. The error
  messages about Python point to the installer too.
- Carries py-schematron.py 2.1.

## 0.8.0 — 2026-11-19 (py-schematron.py 2.0)

- **The package is renamed py-schematron** (it was py-xmlvalidate), with
  the program, now py-schematron. Its repository is nivaca/py-schematron.el
  on Codeberg and GitHub; the old addresses redirect to it. With Straight:

  ```elisp (use-package py-schematron
    :straight (:host codeberg :repo "nivaca/py-schematron.el" :depth 1)
    :hook (nxml-mode . py-schematron-mode))
  ```

  Every option and command is now `py-schematron-…`. The former names
  keep working for now as obsolete aliases, and `(require
  'py-xmlvalidate)` loads the package, so an older configuration still
  works, with warnings. The cache of nxml's schemas moves to
  `~/.emacs.d/py-schematron/`; the old `py-xmlvalidate/` folder there can
  be deleted. The trang installer recognises a wrapper it installed under
  the old name.
- Carries py-schematron.py 2.0.

## 0.7.0 — 2026-11-19 (py-xmlvalidate.py 1.21)

- **Two more nxml bugs mended**, each only where the running Emacs has
  it. nxml's Unicode categories date from Unicode 3.1 and stop at U+FFFF,
  so it rejected the medieval abbreviations `ꝑ` and `ꝯ`, CJK, Gothic and
  other letters in TEI's `teidata.name` and `teidata.word`; the package
  rebuilds them from Emacs's own Unicode data, with caches, so nxml is no
  slower. And `xsd:token` values kept a space at either end, so
  `ed=" #U2"` failed `teidata.word`.
- The fixes now go in as soon as nxml loads its XSD code, not when the
  package first gives nxml a schema, so they also hold for a schema you
  chose yourself. The new option `py-xmlvalidate-fix-nxml` turns them
  off, and `M-x py-xmlvalidate-about` lists what was mended.
- `upstream/` has the four nxml bugs written up for Emacs's bug tracker,
  each with a recipe from `emacs -Q`.

## 0.6.0 — 2026-11-19 (py-xmlvalidate.py 1.21)

- The package no longer reads the program's Spanish messages on stderr:
  the program's fatal errors come from its JSON, word for word, and *the
  schema downloaded again* comes from the report's events. With an older
  `py-xmlvalidate.py` (named in `py-xmlvalidate-script`), stderr is still
  read as before.
- **`M-x py-xmlvalidate-goto-rule`** opens the schema at the rule behind
  the Schematron error on the current line: the assert or report that
  reported it, in the ODD or RelaxNG it came from (the file you edit, not
  the `.sch` made from it). With several, it asks which; `M-,` returns.
  It works with Flymake and with Flycheck. Needs py-xmlvalidate.py 1.21,
  which says where each rule is.
- The fix for nxml's punctuation bug is applied only when the running
  Emacs has the bug: the package first gives `xsdre-range-list-union` two
  fresh lists and sees whether it changes them. Once Emacs fixes it, the
  package leaves nxml alone, with no change needed here.
- The tests run on GitHub every Monday too.

## 0.5.1 — 2026-11-18 (py-xmlvalidate.py 1.20)

- **nxml's punctuation bug is mended at its cause.** nxml rejected `#`,
  `%`, `!`, `@`, `¿` and more in values the schema allows because building
  `\p{P}` (or `\p{S}`, `\p{C}`) damages nxml's cached table of the last
  category in it: `xsdre-range-list-union` merges the lists in place, and
  `append` does not copy the last one. The package now has nxml copy them
  first (an advice, put in the first time it gives nxml a schema, and
  removed on unloading), instead of widening TEI's word pattern in nxml's
  copy of the schema, which fixed that pattern only. nxml's copy is now
  exactly what trang makes.
- Carries py-xmlvalidate.py 1.20, whose `-o` finds the TEI Stylesheets
  through `--stylesheets`, `TEI_STYLESHEETS` or ODD2RNG's configuration.
  `M-x py-xmlvalidate-about` shows which folder it uses.
- The tests run on GitHub at every push (byte-compiling with warnings as
  errors, then the ERT tests with Flycheck, jing and trang), and
  `tools/release.py` makes a release in one command.

## 0.5.0 — 2026-11-18 (py-xmlvalidate.py 1.19)

- `M-x py-xmlvalidate-about` shows what the package is: its version, author,
  licence and links (which can be clicked), the checker in use, and what its
  copy of `py-xmlvalidate.py` says of itself (its new `--about`: the
  program's version, and the Python and libraries it runs with).

## 0.4.0 — 2026-11-18 (py-xmlvalidate.py 1.18)

- `M-x py-xmlvalidate-recreate-nxml-schema` converts the document's
  RelaxNG schema for nxml again, at once, and reloads it in every buffer
  that uses it. It explains why when it cannot run (no trang, a file
  outside `trusted-content`, a schema chosen by hand, a schema that is not
  RelaxNG).
- `py-xmlvalidate-report` ends with "incomplete" when py-xmlvalidate.py
  exits 3: since 1.18 it does so when a rule could not be evaluated, as
  well as for a document that is not well formed.
- Fix: when the RelaxNG file changed, the compact copy was converted
  again, but buffers that already used it kept nxml's old copy until they
  were reopened, because the file name stays the same. Every buffer that
  uses it now reloads it.

## 0.3.0 — 2026-11-18 (py-xmlvalidate.py 1.17)

- The package has a repository of its own, py-xmlvalidate-emacs, and
  carries its own copy of `py-xmlvalidate.py`, next to `py-xmlvalidate.el`.
  The recipes are simpler: Straight needs no `:files`, package-vc no
  `:lisp-dir`. Recipes that point to py-xmlvalidate stop working, because
  its `emacs/` folder is gone; see "Moving from the py-xmlvalidate
  repository" in the README.
- `tools/install-trang.py` moved here with the package.
- The history of the package came along, with its tags renamed from
  `emacs-vVERSION` to `vVERSION`.

## 0.2.0 — 2026-11-17

- Flycheck: a checker as well as the Flymake backend; `py-xmlvalidate-frontend`
  chooses, and `auto` uses Flycheck when it is installed. The package
  applies the `trusted-content` rule itself, since Flycheck has none.
- nxml-mode gets the document's RelaxNG schema, converted to the compact
  syntax with trang and cached, so that `C-RET` completes what the schema
  allows and nxml validates the structure. A schema chosen by hand is never
  replaced, and nothing is written next to the document. nxml's tables for
  `\p{P}` and `\p{S}` leave out ASCII punctuation, so in its copy TEI's
  word pattern also lists those characters.
- `tools/install-trang.py` downloads trang, checks its SHA-1 and installs
  it in `~/bin` (or `~/.local/bin`).

## 0.1.2 — 2026-11-17

- A file outside `trusted-content` is hard to miss: a warning, once per
  file, with the line to add to the init file; `py-xmlvalidate-check` and
  `py-xmlvalidate-refresh-schema` explain why they cannot run; the report
  ends with a note.
- `M-x py-xmlvalidate-trust-file` trusts the file or its folder, after
  asking, for the session, and puts the line that keeps it in the kill ring.

## 0.1.1 — 2026-11-17

- Installs with Straight: the package follows the link to its own file
  back to Straight's clone to find `py-xmlvalidate.py`.

## 0.1.0 — 2026-11-17

- First release: a Flymake backend that checks XML/TEI buffers against
  their Schematron rules as you type, from a private temporary copy, with
  jing for RelaxNG schemas; commands to check, refresh a remote schema, see
  the full report, check the setup and see the log.
