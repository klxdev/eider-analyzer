# eider-analyzer

A language server for [Eider](../eider-lang) (pronounced EYE-der), written in Eider. It
speaks LSP 3.17 over stdio and gets its knowledge of a program from the Eider compiler
itself (`compiler/ide.ei`'s `ide.analyze`), so diagnostics, positions and types are exactly
the compiler's.

## Features

| LSP | What you get |
|---|---|
| `publishDiagnostics` | the compiler's diagnostic (code, message, `help:` line), for the open file and for an imported module the error is in; E0112 "no `main`" only for the package's main file (eider.toml `main`) |
| `codeAction` (quickfix) | the compiler's machine-applicable fix as an edit (also for lints) |
| `eider/expand` (custom) | the specializations of reflective bodies for the symbol at a position: `[{name, text}]`, the text as Eider source under a comment naming the call that asked for it (`eiderc expand`) |
| `documentSymbol` | hierarchical: types with their fields/variants and methods, variants with their fields, functions (with their loop labels, `outer: for`), constants, traits, tests |
| `definition`, `references` | every name the checker resolved: locals, parameters, items, fields, methods, variants, module aliases, across modules; an import's last path segment and its alias (`sys` of `import core.sys`, `fs` and `files` of `import std.{fs as files}`) and the module segment of a namespace use (`bytes` of `std.bytes.eq`) go to the module's file |
| `hover` | the symbol's signature or type, what it is and where, and the checker's type at the cursor; a type alias shows its target (`type Handler = fn(Request) -> Response`); a module its dotted name (`module std.bytes`), a package namespace (`std` of `import std`) what it is; prelude items the checker records no reference for (`From` in `impl From[E] for T`) and built-in types (`Ref`, `List`, `Map`, ...) get their declaration or a short description |
| `formatting` | `eiderc fmt`'s canonical layout (the compiler's `fmt.ei`) as one edit over the whole buffer; `[]` when it is already formatted, `null` when the buffer does not lex; needs no analysis |
| `rename`, `prepareRename` | a function, method, type, variant, field, constant, trait, parameter, local or label, from its declaration or any use, in every file the compiler resolved a use in; refused (with the reason, as a `RequestFailed` error) for a module (rename its file: see `workspace/willRenameFiles`), a test, `self`, a name that is not an identifier or is a keyword, a symbol or a use outside the workspace (the toolchain's `core`/`std`), and when analysing the program again with the edits applied reports more errors of a kind than before (a name already taken in the scope). Nothing is applied by the server: the answer is a `WorkspaceEdit` (`changes`) |
| `signatureHelp` | (triggers `(` and `,`) the signature of the function, method, variant or record constructor being called, the parameters (a method's `self` left out) and the one the cursor is in: by position, or the parameter a named argument names; `null` outside a call |
| `inlayHint` | the type of a `let`/`let mut` binding written without one (`: Point`, the checker's type of the binding) and the parameter name in front of each positional argument (`by:`; not for an argument that is the parameter's own name, nor a named argument) of a call to a function, method, variant or record constructor; and the capabilities a call needs from its caller (` uses io, net` after the call's closing parenthesis; the compiler's `caps`, so capability parameters and `uses R` are resolved; a call that needs none has no hint). `initializationOptions.capabilityHints: false` turns the capability hints off |
| `workspace/symbol` | the types, variants, functions, methods, constants and traits whose name contains the query as a subsequence, ignoring case; whole-name, prefix and substring matches first, at most 200. Searched: the open documents' analyses (the modules they import included, the toolchain's not) and the workspace index, which has every `.ei` file under the workspace folders, open or not (see [The workspace index](#the-workspace-index)) |
| `codeLens` | on each `test` block, `Run test` (the command `eider.runTest` with the document's URI and the test's name; the client runs `eiderc test <file> --filter <name>`) and `Debug test`; on `fn main`, `Debug`. The debug lenses are the command `eider.debug` with one argument that says what to build and what to run (see [Debugging](#debugging)) |
| `workspace/executeCommand` | `eider.debugConfig`: the launch configuration for `lldb-dap` (DAP) of the program or test a debug lens names |
| `workspace/willRenameFiles` | for a renamed or moved `.ei` file, the `WorkspaceEdit` that keeps its importers compiling: the module path in each dotted import of it (`import app.util`, `import app.util as u`, a member of a group), the qualifier of each use when the last segment changes and the import has no `as` (`util.double(2)`), and `entry`/`main` in eider.toml when they name the file (see [Renaming a file](#renaming-a-file)) |
| `codeAction` (quickfix) | besides the compiler's fixes, for a non-exhaustive `match` (E0101): "Add the missing arm `Tri(_, _)`", the arm for the value the message names, before the match's closing brace; and, when the help lists more unhandled values, "Add all N missing arms", one arm per value (the message's first, then the help's in order). The compiler lists at most 13 values; when there are more the title is "Add the 13 listed missing arms" and applying the fix again adds the next ones |
| `foldingRange` | multi-line items (from their full spans) and runs of import statements (a group across lines, `import std.{` ... `}`, included) |
| `semanticTokens/full` | namespace (import aliases, path segments naming a module), type, enumMember (variants), property (fields), function, method, parameter, variable (locals, constants with `readonly`), interface (traits); `declaration` on definitions |
| `completion` | names in scope at the cursor (locals before it, items, aliases and package namespaces, the prelude's types, variants and traits: Option, Ordering, Less, Copy, From, Default, ...; keywords); after `.`: a module's `pub` items, or the fields and methods of the receiver's type, or the built-in methods of List/String/str/Map/Option/Result/Ref/Box/Mutex/Chan/Task, then the operation-trait methods (`copy`, `compare`, `to_string`, ...) and `take`/`replace`; after a type name also `default` and `from`; module paths: after `import ` the packages (`std`, `core`, the package's own name, its eider.toml dependencies; in no package, the modules beside the file), after `import a.` and in a group's `{ }` the modules and directories of modules of `a` (std and core in the toolchain, a dependency through eider.lock); in code, after a namespace `std.` its modules and after `std.time.` the module's `pub` items |

### The workspace index

`workspace/symbol` and file renames need to know every Eider file of the workspace, not
only the open ones. The index (`lsp_index.ei`) holds the symbols of every `.ei` file under
the workspace folders of `initialize`; for an open document outside every folder, also
under its package root (the nearest directory with `eider.toml`). Directories named
`target` or `node_modules` and entries whose name starts with `.` (`.git`, `.vendor`) are
skipped, and files over 2 MiB are listed without symbols.

A file's symbols come from a lexical scan of its text (`lsp_standin.ei`), with no analysis,
so indexing costs one read and one pass per file. The index is built by the first request
that needs it. It is refreshed when the client reports a change (`didSave`,
`workspace/didChangeWatchedFiles`, `workspace/didCreateFiles`, `didRenameFiles`,
`didDeleteFiles`): the directories are listed again and only files whose size or
modification time changed are scanned. The server asks the client to watch `**/*.ei`
(`client/registerCapability`) when the client supports dynamic registration of
`didChangeWatchedFiles`. With a client that sends no file events, a request walks the
directories again when the last walk is two seconds old (or twenty times its own duration,
on a slow disk). An open document is never read from the index: its symbols come from the
analysis of the buffer.

### Renaming a file

A module is named by its file, so a rename changes what importers must write. The server
advertises `workspace.fileOperations.willRename` for `**/*.ei`; a client that supports it
(VS Code; Neovim with a file-operations plugin such as nvim-lsp-file-operations) sends
`workspace/willRenameFiles` before the rename and applies the edit it gets back.

The edit is all or nothing. Whether an import names the file is decided the way the
compiler resolves it, with the text of open documents in place of the disk's. When the
last segment changes and the import has no `as`, the uses `old.name` become `new.name`;
if the importer also uses the old or the new name for something else (a local named
`util`), the uses stay and the import becomes `import app.tools as util`, which is the same
program. The answer is `null` (and the server's log says why) when an importer cannot be
rewritten with certainty: a quoted import of the file (`import "util.ei"`), a new name that
is not an identifier, a package's default entry module (`<package>.ei` with no `entry`
line in eider.toml), a move out of the package, and a move of a file whose own imports are
relative to its directory (a file in no package, or one with a quoted import). Renaming a
directory is not handled: the request is sent for files only.

### Debugging

A program built with `-g` has DWARF debug information that names the `.ei` files, lines,
variables and types, so lldb and gdb debug it directly (eider-lang's
`docs/site/guide/debugging.md`). There is no Eider debug adapter and none is needed: the
client builds a debug binary and starts `lldb-dap` on it. The server supplies both steps.

A debug lens is the client command `eider.debug` with one argument:

```json
{
  "kind": "test",
  "uri": "file:///work/shop/app.ei",
  "file": "/work/shop/app.ei",
  "test": "total doubles",
  "cwd": "/work/shop",
  "dir": "/work/shop/target/debug",
  "build": ["eiderc", "build", "--test", "-g", "--no-opt", "/work/shop/app.ei", "-o", "/work/shop/target/debug/app-test"],
  "program": "/work/shop/target/debug/app-test",
  "args": [],
  "env": { "EIDER_TEST_FILTER": "total doubles" }
}
```

`kind` is `test` or `program` (the lens on `fn main`: no `test`, an empty `env`, no
`--test`, and the program is `target/debug/<file stem>`). `cwd` is the package root. The
client creates `dir` (eiderc does not create the output's directory), runs `build` (replace
`eiderc` with `eider eiderc` or the toolchain's path if it is not on the PATH), then asks
for the launch configuration with `workspace/executeCommand`, command `eider.debugConfig`
and the same object as its one argument (only `uri` and `test` are read):

```json
{
  "name": "Debug test \"total doubles\"",
  "type": "lldb-dap",
  "request": "launch",
  "program": "/work/shop/target/debug/app-test",
  "args": [],
  "cwd": "/work/shop",
  "env": ["EIDER_TEST_FILTER=total doubles"],
  "preRunCommands": ["command script import /path/to/toolchain/debug/eider_lldb.py"]
}
```

`preRunCommands` loads the toolchain's lldb printers (String, List, Map and enums print as
written); it is left out when the toolchain has no `debug/eider_lldb.py`. The test binary
runs the tests whose name contains `EIDER_TEST_FILTER`, so a test whose name is part of
another's runs with it.

VS Code (in the extension that starts the server; the `lldb-dap` extension provides the
debugger type):

```ts
vscode.commands.registerCommand("eider.debug", async (target) => {
  await fs.promises.mkdir(target.dir, { recursive: true });
  await run(target.build, { cwd: target.cwd });   // your process helper; stop if it fails
  const config = await client.sendRequest("workspace/executeCommand", {
    command: "eider.debugConfig",
    arguments: [target],
  });
  await vscode.debug.startDebugging(vscode.workspace.workspaceFolders?.[0], config);
});
```

Neovim with nvim-dap (an adapter named `lldb-dap`: `dap.adapters["lldb-dap"] = { type =
"executable", command = "lldb-dap" }`):

```lua
vim.lsp.commands["eider.debug"] = function(command, ctx)
  local target = command.arguments[1]
  vim.fn.mkdir(target.dir, "p")
  vim.system(target.build, { cwd = target.cwd }, vim.schedule_wrap(function(out)
    if out.code ~= 0 then return vim.notify(out.stderr, vim.log.levels.ERROR) end
    local client = vim.lsp.get_client_by_id(ctx.client_id)
    client:request("workspace/executeCommand",
      { command = "eider.debugConfig", arguments = { target } },
      function(_, config) require("dap").run(config) end)
  end))
end
```

Code lenses are shown with `vim.lsp.codelens.refresh()` and run with
`vim.lsp.codelens.run()`. With another adapter (gdb's DAP mode, CodeLLDB), take `program`,
`args`, `cwd` and `env` from the target and write the configuration that adapter expects;
gdb's printers are `debug/eider_gdb.py`.

### Not provided

- **Renaming an import alias**, renaming a directory of modules, and renaming a symbol
  across packages that are not analysed together: the references the compiler gives are
  per analysis.
- **What a function's `uses` is inferred to be** as a hint on the declaration: the hints
  are on calls.
- **A debug adapter of its own**: lldb-dap and gdb read the debug information as it is.

Documents are kept in memory (full sync; ranged changes are applied too) and passed to the
compiler as overlays. Analysis is debounced: a burst of edits is analysed once, when the
input queue is empty, or when a request needs it. While a buffer doesn't lex or parse, the
compiler has no symbols to give, so a lexical scan of its tokens (lsp_standin.ei) keeps
outline, completion and navigation going. Positions are converted between Eider's columns
(Unicode scalars) and LSP's UTF-16 code units using the document text. Malformed input
(bad headers, bad JSON, wrong types) gets a JSON-RPC error or a log line on stderr, never a
crash; stdout carries only the protocol.

The package root of a file is the nearest directory with an `eider.toml`.

The analyzer follows eider-lang's docs/compiler.md through C8.31 (bitwise operators, `()`,
package imports, operation traits, `let mut` and `mut` patterns, Ref[T], string escapes,
type aliases, `for (k, v)`, From, `while let`, labeled loops, Default, method chains across
lines, dotted imports: `import core.sys`, `import std.{bytes, fs as files}`,
`import std.encoding as enc`, the namespace `import std` with `std.bytes.eq(x)`, a package's
own modules by its name, interpolation in every string literal, raw and multi-line strings, `defer` and `errdefer`). The compiler is a path dependency, so its parser and checker are always the
checkout's; what the analyzer adds on top (the stand-in, completion lists, hover texts) is
updated in the same wave as a syntax or IDE-visible change: eider-lang's `scripts/verify.sh`
rebuilds and tests this repository (the "tools" leg, `scripts/check-tools.sh`).

## Build

Needs an Eider toolchain with the compiler's sources, and clang 17+ (or a C11 compiler, as
the toolchain builds programs); nothing else.

```sh
sh scripts/build.sh                                  # the toolchain `eider` picks
EIDER_TOOLCHAIN=../eider-lang sh scripts/build.sh    # an eider-lang checkout
sh tests/run.sh                                      # build, then the tests
```

The toolchain is the one [`eider`](https://github.com/klxdev/eider-lang/blob/main/docs/site/tooling/eider.md)
picks (`scripts/env.sh`): `$EIDER_TOOLCHAIN` (an installed toolchain's directory, or an
eider-lang checkout for unreleased work), else the installed release for `eider.toml`'s
`eider = "0.10"` (what `eider toolchain show` prints here). Install `eider` and the latest
toolchain with eider-lang's `install.sh --toolchain`; without either, the scripts stop with
exit 2 and say so. The analyzer imports the compiler's modules (`import eiderc.ide`), so the
toolchain must have `compiler/`: an eider-lang checkout does, and release toolchains do from
the release after Eider 0.1.0 (eider-lang's `scripts/release.sh`). **The 0.1.0 toolchain has
no `compiler/`**: with it, `scripts/build.sh` stops (exit 2) and says to set
`EIDER_TOOLCHAIN` to an eider-lang checkout (of `v0.1.0`, or main).

The sources import their dependencies by package name (`import eiderc.ide`, `import json`,
`import std.fs`, and their own modules as `import eider_analyzer.lsp_model as m`), which the
compiler resolves through `eider.lock` (eider-lang docs/compiler.md, "C8.3: packages and
modules" and "C8.26: dotted imports"); there is no `deps/` link farm.
`scripts/build.sh` links the toolchain as `target/toolchain`, runs `eider eider-pkg -C .
fetch` and builds `target/bin/eider-analyzer` with the toolchain's compiler (through `eider`,
or directly when `eider` is not on the PATH).

### Dependencies

`eider.toml` points at the toolchain's `compiler` (package `eiderc`) as a path dependency,
`target/toolchain/compiler`; core and std (including `io.read`, which the server reads stdin
with) come from the same toolchain, so the compiler and std are always from one toolchain.

json is [eider-json](https://github.com/klxdev/eider-json) 0.8.0, a git dependency.
`scripts/build.sh` fetches it offline through eider-pkg's `EIDER_PKG_OVERRIDE` (a local
directory standing in for the repository; eider-lang's docs/site/tooling/eider-pkg.md):
`$EIDER_JSON`, else the checkout `../eider-json`, else, when the toolchain is an eider-lang
checkout, its pinned release `.vendor/json` (which its `scripts/vendor.sh fetch json`
fetches and hash-checks); else GitHub. With the override at the locked release,
`eider.lock` is what a fetch from GitHub writes (the same commit and content hash).

### Version

`VERSION` holds eider-analyzer's version, MAJOR.MINOR.PATCH (`CHANGELOG.md`);
`eider-analyzer --version` prints it with the toolchain it was built with
(`eider-analyzer 0.8.1 (eider 0.8.1)`), and the LSP `initialize` reply's `serverInfo` has it.
eider-analyzer ships with the Eider toolchain: its MAJOR.MINOR is always the toolchain's,
its PATCH its own, for fixes between toolchain releases. `scripts/build.sh` stops (exit 2)
when the toolchain's `VERSION` has another MAJOR.MINOR, or none; `eider.toml`'s
`eider = "0.10"` makes the compiler say the same (E0811). `lsp_version.ei`, `eider.toml` and
`.claude-plugin/marketplace.json` carry the version too: `scripts/version.sh check` says
whether they agree with `VERSION` (eider-lang's `scripts/check-tools.sh` runs it),
`scripts/version.sh sync` writes `VERSION` into them. Releases are cut from eider-lang
(`scripts/version.sh bump`, `scripts/release.sh`; its `docs/site/tooling/releases.md`).

## Install

The binary is `target/bin/eider-analyzer`. It needs the Eider toolchain at run time (the
prelude, `core/prelude.ei`, and the C core for `comptime` constants): set `EIDER_ROOT` to
the toolchain it was built with, or leave the binary where it is (`target/core` and `target/std` link
the toolchain's `core/` and `std/`, which the server finds above its own directory, as
eiderc does).

```
eider-analyzer [--sync] [--verbose]   serve on stdin/stdout (logs on stderr)
eider-analyzer --dump <file.ei>       print the analysis of a file
```

`--verbose` logs analysis and request times; `--sync` analyses after every change (no
debounce), which the tests use for a deterministic message order.

## Editor setup

Neovim 0.11+ (built-in client):

```lua
vim.filetype.add({ extension = { ei = "eider" } })
vim.lsp.config("eider_analyzer", {
  cmd = { vim.fn.expand("~/workplace/eider-analyzer/target/bin/eider-analyzer") },
  cmd_env = { EIDER_ROOT = vim.fn.expand("~/workplace/eider-lang") },
  filetypes = { "eider" },
  root_markers = { "eider.toml", ".git" },
})
vim.lsp.enable("eider_analyzer")
```

With LazyVim this can sit in any plugin spec file next to its nvim-lspconfig setup: LazyVim
configures only the servers in its `opts.servers`, and its LSP keymaps and completion
capabilities apply to every client.

Other editors: run the binary as a stdio language server for `*.ei` files (VS Code needs a
small extension that does that; Helix: a `[language-server.eider-analyzer]` with
`command` set to the binary and `environment = { EIDER_ROOT = "..." }`).

## Layout

| File | |
|---|---|
| `lsp_main.ei` | entry: arguments, the reader thread, the main loop |
| `lsp_rpc.ei` | Content-Length framing, JSON-RPC output, logging |
| `lsp_server.ei` | state, documents, dispatch, debounce, publishing diagnostics |
| `lsp_features.ei` | the LSP results, computed from one analysis |
| `lsp_text.ei` | Eider <-> UTF-16 positions, file URIs |
| `lsp_model.ei` | the analysis data the server uses (mirrors ide.ei's contract) |
| `lsp_analysis.ei` | the adapter: the only module that imports the compiler |
| `lsp_standin.ei` | lexical symbols for buffers that don't parse |
| `lsp_edit.ei` | rename, signature help, inlay hints, lenses, workspace symbols, the missing-arm fixes |
| `lsp_index.ei` | the workspace index: every `.ei` file under the roots and its symbols |
| `lsp_modules.ei` | the edits of a file rename (`workspace/willRenameFiles`) |

Module names are file stems in Eider and must be unique in a program, and the compiler's
modules (lex, parse, check, diag, ide, fs, io, ...) are part of this one, hence `lsp_`.

## Tests

```sh
sh tests/run.sh          # BLESS=1 rewrites the goldens; NOBUILD=1 skips the build
```

`tests/sessions/*.jsonl` are scripted JSON-RPC sessions (`tests/lsp_wire.ei` frames them and
deframes the replies) compared with golden `.out` (and `.err`) files: lifecycle, diagnostics
and quick fixes, navigation, symbols/folding/semantic tokens, completion, UTF-16 with
non-ASCII text, packages, malformed input, the syntax since C8.2 (`fixtures/syntax.ei`:
no diagnostics, aliases in the outline and hover, prelude and Ref hover and completion,
navigation through `let mut` and `mut` patterns) and the new codes with their fixes
(`fixtures/codes.ei`: E0002, E0307, E0306, E0308), loop labels (`fixtures/labels.ei`:
the outline, definition, references, hover), and dotted imports (`fixtures/dotted/`, a
package of its own: every form with no diagnostics, hover and definition on path segments
and namespace uses, folding, completion of module paths), capability hints
(`fixtures/caps.ei`, sessions `capabilities` and `capabilities_off`), the missing-arm fixes
(`fixtures/arms.ei`, session `match_arms`), and, on the package `fixtures/modules/`, file
renames (`module_rename`, with the log of the refused ones in `module_rename.err`), the
workspace index (`workspace_index`) and the debug lenses and configuration (`debug`). Paths into the toolchain are
written `${EIDER_LANG}` in the goldens, and other paths of this repository `${REPO}`. `tests/debounce.sh` sends 40 changes in a burst
and checks they cost one analysis; `tests/clean.sh` opens every `.ei` file of the toolchain's
`std/` (and `examples/`, in an eider-lang checkout) and fails on any diagnostic (they build, so one would be the
analyzer lagging the language); `tests/lexical.sh` compares the lexical stand-in's analysis
(`eider-analyzer --dump-lexical`) of `tests/lexical/*.ei` (`fixtures/syntax.ei` and
`fixtures/dotted/lexical.ei`) with golden files; `tests/index.sh` changes, adds and deletes files of a copy of
`fixtures/modules/` while the server runs and checks that the index follows, scanning only
the files that changed; `tests/perf.sh` prints the time of every request on
the toolchain's `compiler/check.ei` and `compiler/main.ei` (the whole compiler), and of building the workspace
index of the compiler's directory.

## Licence

Copyright 2026 klxdev. Licensed under the [Apache License, Version 2.0](LICENSE).
