<h2 align="center">
  <picture>
    <img src="assets/logo.png" width="25%" />
  </picture>

  Nix Nvim
</h2>

A configurable Neovim derivation for Nix and NixOS, built with [flake-parts](https://github.com/hercules-ci/flake-parts) and [import-tree](https://github.com/vic/import-tree). Configuration follows a **dendritic pattern**: modules live under `flake.nixNvimModules` (e.g. `base`, `plugin`, `plugins.navigation.snacks`) and are imported from the directory tree via `import-tree`.

## Features

- **Overlay** for NixOS: add the flake overlay and install `pkgs.neovim` (overlay uses `self.packages.${system}.neovim`)
- **devShell**: run `nix develop` to get a shell with the configured Neovim and runtime deps on PATH
- **Dendritic layout**: `flake.nixNvimModules.base`, `flake.nixNvimModules.plugin`, `flake.nixNvimModules.plugins.<category>.<name>` map to the `modules/nixNvim/` tree
- **Nested plugin modules**: Plugins can be flat or nested (e.g. `plugins.ui.theme`, `plugins.editing.autopairs`). The aggregator flattens the tree and merges into the main config; each plugin can set `enable = false`
- **Declarative keymaps**: Global and per-plugin keymaps (nnoremap, inoremap, etc.) with optional **which-key** group labels; Lua is generated and injected in init order
- **Structured init order**: Base Lua → plugin Lua → keymaps (which-key + vim.keymap.set) → autocmds

## Requirements

- Nix with flakes enabled
- Inputs: `nixpkgs`, `flake-parts`, `import-tree` (declared in the flake). Neovim, `nvim-treesitter`, and Tree-sitter grammars all come from the locked `nixpkgs` (`nixos-unstable`) revision.

## Quick start

### Run Neovim (from this repo)

```bash
nix run .#neovim
# or
nix develop -c nvim
```

### Run Neovim from GitHub (without cloning)

```bash
nix run github:douglastofoli/nix-nvim
# or with explicit app name
nix run github:douglastofoli/nix-nvim#neovim
```

### Use as overlay in NixOS

Add the flake to your inputs and use the overlay:

```nix
# flake.nix
{
  inputs.nix-nvim.url = "path:/path/to/nix-nvim";  # or git ref

  outputs = { nixpkgs, nix-nvim, ... }: {
    nixosConfigurations.host = nixpkgs.lib.nixosSystem {
      modules = [
        {
          nixpkgs.overlays = [ nix-nvim.overlays.default ];
          environment.systemPackages = [ pkgs.neovim ];
        }
      ];
    };
  };
}
```

With the overlay applied, the package is available as `pkgs.neovim`. Add it to `environment.systemPackages` in your NixOS config (e.g. `configuration.nix`) if not already set in the module above.

### devShell

```bash
nix develop
# then: nvim
```

The devShell includes the Neovim derivation plus all runtime dependencies (`extraPackageNames` / `extraPackages`) on PATH.

## Architecture

### Init Lua order

Init Lua is assembled in `package.nix` in this order:

1. **baseLua** – Leader, timeout, number/relativenumber, colors, indent (set by `base.nix`)
2. **extraLuaPlugins** – Lua from all enabled plugin modules, each in its own protected function scope (set by `plugins-aggregate.nix`)
3. **extraLuaKeymaps** – which-key groups and `vim.keymap.set` calls (set by `keymaps.nix` from global and plugin keymaps)
4. **extraLuaAutocmds** – Autocmds (e.g. FileType); set by modules like `plugins.misc.autocmd`

The option `extraLua` exists but is not used when building init; use plugin modules or `baseLua` / `extraLuaAutocmds` instead.

### Keymaps

- **Global keymaps**: `config.flake.nixNvim.keymaps` in `base.nix` (and overridable elsewhere)
- **Per-plugin keymaps**: Each plugin module can set `keymaps` (same shape); `keymaps.nix` collects from the main config and all enabled plugins, then emits Lua.
- **Sections**: `nnoremap`, `inoremap`, `vnoremap`, `snoremap`, `nmap`, `imap`, `vmap`, `smap` (see `lib/keymaps-type.nix`).
- **Entries**: `lhs`, `rhs` (string), optional `rhsLua` (Lua code), and `opts` (e.g. `desc`, `silent`) for `vim.keymap.set`.
- **which-key**: Optional `keymaps.whichKeyGroups` (list of `{ prefix, group }`); when which-key is enabled, groups are registered so keymaps show under the right labels.

### Plugin tree and aggregator

- **Tree**: `flake.nixNvimModules.plugins` can be flat (`plugins.gitsigns`) or nested (`plugins.ui.dracula`, `plugins.editing.autopairs`). Nested attrs are flattened; only attrs that have `pluginNames` are treated as plugin configs.
- **plugins-aggregate.nix**: Merges all enabled plugin configs into `flake.nixNvim` (`pluginNames`, `extraPackageNames`, `extraLuaPlugins`, `extraVim`).
- **Per-plugin options**: Each plugin imports `config.flake.nixNvimModules.plugin` and can set `enable`, `pluginNames`, `extraPackageNames`, `extraLua`, `extraVim`, and `keymaps`.

## Project layout

```
.
├── flake.nix              # Flake entry; uses import-tree ./modules
├── overlay.nix            # Nixpkgs overlay (exposes neovim from self.packages)
├── README.md
├── lib/
│   └── keymaps-type.nix   # keymaps submodule type (sections, whichKeyGroups)
└── modules/
    └── nixNvim/
        ├── base.nix           # flake.nixNvimModules.base (baseLua, base keymaps)
        ├── keymaps.nix        # Collects keymaps → extraLuaKeymaps
        ├── options.nix        # options.flake.nixNvim, flake.nixNvimModules
        ├── package.nix        # Builds derivation and devShell (perSystem); init order
        ├── plugin.nix         # flake.nixNvimModules.plugin (option template)
        ├── plugins-aggregate.nix  # Merges plugins.* into flake.nixNvim
        └── plugins/
            ├── plugin.nix     # Template imported by each plugin
            ├── completion/
            │   └── cmp.nix
            ├── editing/
            │   ├── autopairs.nix
            │   └── format.nix
            ├── git/
            │   ├── gitsigns.nix
            │   └── neogit.nix   (neogit + diffview)
            ├── language/
            │   ├── neotest.nix  (neotest + neotest-elixir)
            │   └── treesitter.nix
            ├── languages/
            │   ├── elixir.nix
            │   └── mix.lua      (asynchronous Mix commands for the Elixir <leader>m keys)
            ├── lsp/
            │   ├── lsp.nix
            │   └── tailwind-root.lua (when the Tailwind CSS server starts)
            ├── misc/
            │   ├── autocmd.nix
            │   ├── notify.nix
            │   └── persistence.nix
            ├── navigation/
            │   ├── flash.nix
            │   ├── neo-tree.nix
            │   ├── oil.nix
            │   ├── project.nix
            │   ├── snacks.nix
            │   ├── telescope.nix
            │   └── which-key.nix
            └── ui/
                ├── dashboard.nix
                ├── fidget.nix
                ├── indent-blankline.nix
                ├── lualine.nix
                ├── theme.nix         (dracula)
                ├── todo-comments.nix
                ├── trouble.nix
                └── web-devicons.nix
```

- **import-tree** imports every `.nix` under `modules/`; the directory structure under `modules/nixNvim/` mirrors the option path `flake.nixNvimModules.*`.
- **options.nix** defines `flake.nixNvim` (main config) and `flake.nixNvimModules` (module set).
- **package.nix** builds the Neovim derivation and devShell in `perSystem`, resolves `pluginNames` and `extraPackageNames` with `pkgs`, and assembles init from `baseLua`, `extraLuaPlugins`, `extraLuaKeymaps`, `extraLuaAutocmds`.

## Configuration options

Under `config.flake.nixNvim` (or the option `flake.nixNvim`):

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | `true` | Whether to build the package and devShell. |
| `packageName` | string | `"neovim"` | Name of the package and app (and store path). |
| `plugins` | listOf package | `[]` | Plugin packages (can also be filled via `pluginNames`). |
| `pluginNames` | listOf string | `[]` | Vim plugin names (e.g. `nvim-lspconfig`) resolved with `pkgs.vimPlugins`. |
| `extraPackages` | listOf package | `[]` | Extra packages on PATH. |
| `extraPackageNames` | listOf string | `[]` | Extra package names (e.g. `lua-language-server`) resolved with `pkgs`. |
| `treesitter.withAllGrammars` | bool | `true` | Use `nvim-treesitter.withAllGrammars` when treesitter is enabled. |
| `treesitter.grammars` | listOf string | `[]` | Parser attr names used when `withAllGrammars = false`. |
| `baseLua` | lines | `""` | Lua run first (leader, options). Set by base.nix. |
| `extraLua` | lines | `""` | Not used in init assembly; use plugin modules or baseLua/extraLuaAutocmds. |
| `extraLuaPlugins` | lines | (internal) | Lua from plugins; set by plugins-aggregate. |
| `extraLuaKeymaps` | lines | (internal) | Lua for keymaps; set by keymaps.nix. |
| `extraLuaAutocmds` | lines | `""` | Lua for autocmds (run last). Set by e.g. misc/autocmd.nix. |
| `keymaps` | keymaps submodule | `{}` | Global keymaps (nnoremap, inoremap, …) and optional whichKeyGroups. |
| `extraVim` | lines | `""` | Vimscript appended to the config. |
| `viAlias` / `vimAlias` | bool | `true` | Create `vi`/`vim` aliases. |
| `withNodeJs` / `withPython3` / `withRuby` | bool | varies | Provider support. |

Plugin modules set `flake.nixNvimModules.plugins.<category>.<name>` with `pluginNames`, `extraPackageNames`, `extraLua`, `extraVim`, `keymaps`, and optional `enable`; the aggregator and keymaps module merge them into the main config.

## Adding a plugin module

1. Create a file under `modules/nixNvim/plugins/`, e.g. `modules/nixNvim/plugins/ui/mytheme.nix` for `flake.nixNvimModules.plugins.ui.mytheme`.
2. Set the option and import the plugin template:

```nix
{ config, ... }:
{
  flake.nixNvimModules.plugins.ui.mytheme = {
    imports = [ config.flake.nixNvimModules.plugin ];

    enable = true;

    pluginNames = [ "my-theme" ];
    extraPackageNames = [ ];  # optional
    extraLua = '' ... '';
    extraVim = '' ... '';     # optional
    keymaps = { nnoremap = [ { lhs = "<leader>ct"; rhs = "<cmd>Colorscheme mytheme<cr>"; opts = { desc = "My theme"; }; } ]; };
  };
}
```

3. No need to register the file; `import-tree` picks it up and the aggregator will include it when `enable` is true.

## Smoke test

A headless check is defined in `package.nix` that builds the full Neovim derivation and runs it non-interactively to verify the init Lua doesn't crash:

```bash
nix build .#checks.x86_64-linux.smoke-test
```

The check runs:

```bash
HOME=$(mktemp -d) nvim --headless -c "lua assert(true, 'init ok')" -c "qa"
```

The same run is repeated for each enabled `vi`/`vim` alias. A fresh `$HOME` is used for each one so no user config interferes. The derivation succeeds if every run exits with code 0, and fails (with Lua errors printed to stderr) if anything in the init chain throws, including a [plugin failure](#plugin-loading-failures) that the editor itself recovers from. You can also run all checks — including the smoke test — with:

```bash
nix flake check
```

For the enabled plugins, it also fails if blink.cmp, conform, which-key or neotest was not set up, or if the command of an enabled LSP server is not on the editor's `PATH`.

This is useful in CI to catch broken plugin setups or Lua errors introduced by new modules, without needing a graphical environment.

## Additional checks

The flake also exposes:

- `checks.<system>.plugin-isolation` (forces a plugin to fail and checks that the rest of init still runs)
- `checks.<system>.project` (opens files in temporary repositories and checks the working directory)
- `checks.<system>.tailwind` (Tailwind server detection, class completion in HEEx and Expert on the same buffer)
- `checks.<system>.health-check` (runs `:checkhealth` headlessly)
- `checks.<system>.deadnix` (dead code detection for Nix files)
- `checks.<system>.statix` (Nix anti-pattern linting)
- `checks.<system>.formatting` (Alejandra formatting check)

Conform formats Nix buffers on save with Alejandra, the same formatter used
by CI. Both the formatting and deadnix checks include every `.nix` file under
`modules/` and `lib/` recursively. Stage new files so the flake can see them.
Statix checks `modules/nixNvim/`.

To format both trees locally, run `alejandra modules lib` in the development shell.

Run all checks with:

```bash
nix flake check
```

For local iteration:

```bash
nix build .#checks.x86_64-linux.deadnix
nix build .#checks.x86_64-linux.statix
nix build .#checks.x86_64-linux.formatting
```

## Flake outputs

- **packages.***system*.**neovim** / **default** – Neovim derivation
- **apps.***system*.**neovim** / **default** – Run Neovim
- **devShells.***system*.**default** – Shell with `neovim` and runtime deps on PATH
- **checks.***system*.**smoke-test** – Headless init smoke test
- **checks.***system*.**plugin-isolation** – A failing plugin does not stop init
- **checks.***system*.**project** – Project root detection
- **checks.***system*.**tailwind** – Tailwind CSS language server
- **checks.***system*.**health-check** – Headless `:checkhealth`
- **checks.***system*.**deadnix** / **statix** / **formatting** – Nix quality gates
- **overlays.default** – Nixpkgs overlay (use in NixOS as above)

## Search, dashboard and sessions

Space is the leader. Edit the `enable` field of each module under
`modules/nixNvim/plugins/` and rebuild. All plugin packages come from the
locked Nix inputs.

| Module | Default | Behavior |
|---|---|---|
| `navigation.snacks` | on | Primary picker with Nix-provided fd and ripgrep. Also initializes Snacks for the dashboard and TODO search. |
| `navigation.telescope` | off | Set `enable = true;` for optional Telescope commands and Neogit integration. Search shortcuts still use Snacks. |
| `misc.persistence` | on | One session per working directory, shared across Git branches. |
| `ui.dashboard` | on | Requires Snacks. Set `enable = false;` to hide it. Shows up to five recent Git projects from file history. |

An interactive launch without file arguments restores the current directory's
session if the initial buffer is empty. Otherwise an empty start shows the
dashboard. Opening a file explicitly skips restoration. Headless runs skip
automatic session handling. On exit, Persistence saves when at least one named
file buffer is present. Sessions record editor state. Save file edits separately.
Terminals are left out, so restoring a session never starts a program again.

| Keys after Space | Action |
|---|---|
| `ff` | Find files in the current repository, falling back to the launch directory |
| `sf` | Find files in the current directory |
| `fr` / `pp` | Recent files / projects |
| `sg` / `sw` / `st` | Live grep / word under cursor / TODO comments |
| `bl` | List buffers |
| `sh` / `sr` | Help tags / resume last picker |
| `gs` | Git status |
| `Ss` / `Sr` / `Sl` / `Sd` | Save / restore current directory / select session / skip automatic save on exit |
| `h` | Open dashboard |
| `xx` / `xd` / `xq` / `xl` | Trouble workspace diagnostics / current buffer / quickfix / location list |

Opening or switching to a file moves the working directory to its repository root, so
search and sessions cover the whole repository. Only version control markers
count (`.git`, `_darcs`, `.hg`, `.bzr`, `.svn`): a nested `mix.exs`,
`package.json` or `Makefile` does not change the directory, not even when a
language server is rooted there. Opening a file from another repository moves
to that one. Projects without version control are not detected; use `:cd` to
choose their directory.

On the dashboard use **f** for files, **r** for recent files, **g** for grep,
**p** for projects, **s** for sessions (when enabled), **n** for a new file
and **q** to quit. Selecting a recent project changes directory and opens
its file picker. Fidget shows LSP progress while Trouble handles diagnostic lists.

## Contributor workflow

- Validate startup quickly: `nix build .#checks.x86_64-linux.smoke-test`
- Validate runtime health: `nix build .#checks.x86_64-linux.health-check`
- Validate Nix quality: `nix flake check`
- Debug startup regressions: `nix run .#neovim -- --headless "+messages" +qa`
- Profile startup locally: `nix run .#neovim -- --startuptime startup.log +qa`

## Why `nixNvimModules` instead of `flake.modules.nixNvim`?

`flake.modules` is reserved by flake-parts for the list of NixOS modules that configure the flake. To avoid a clash, this flake uses **flake.nixNvimModules** for the dendritic module tree (base, plugin, plugins.*). The main config remains **flake.nixNvim**.

## Expert language server

The locked `beamPackages.expert` (0.2.6) runs as `expert --stdio`. The Nix
wrapper starts the release but still needs a transport argument. Neovim clears
`ELIXIR_ERL_OPTIONS`, `ERL_AFLAGS`, `ERL_FLAGS` and `ERL_ZFLAGS` for Expert
only, matching the upstream launcher's isolation from editor VM options.
In a Nix shell, Expert skips the login shell. If the PATH contains a Nix
directory with both Mix and Elixir and a Nix directory with Erlang, Expert
puts the first matching directories ahead of version manager shims. This also
works without `IN_NIX_SHELL` when `mix` resolves directly into the Nix store.
The editor's PATH and formatter stay unchanged. Nix Mix can work even with a
broken `elixir` shim because its script names the interpreter directly.

Start Neovim in the project's development environment with Elixir, Erlang/OTP,
Mix and project dependencies available. The wrapped editor puts its own Expert
first on PATH. Consumers pinned to an older revision such as `768fbbe` need to
refresh their nix-nvim input and rebuild the editor to use the bundled server.

In a Mix project's `.ex` buffer, check `:echo exepath('expert')`,
`:echo exepath('mix')` and `:checkhealth vim.lsp`. Confirm Expert is attached
to the Mix root, then try `gd` on a local function call. The first launch can
take longer while Expert builds its engine. For startup failures, inspect
`:LspLog` (or `:lua print(vim.lsp.log.get_filename())`) and `.expert/expert.log`.

Run `nix build .#checks.x86_64-linux.expert -L` to test attachment and definition
lookup in a dependency-free Mix project. Substitute your system as needed.

## Tailwind CSS language server

The locked `tailwindcss-language-server` provides class completion, hover and
linting, also in HEEx next to Expert. Its filetypes and settings come from
nvim-lspconfig. It starts only when the opened file's directory or one above it
has a `tailwind.config.*` or `postcss.config.*` file (also under
`theme/static_src/`), a `package.json` that mentions `tailwindcss`, a
`mix.lock` with a `tailwind` dependency or a `Gemfile.lock` that mentions
`tailwind`. A Git repository alone is not enough. A Tailwind v4 project with
none of these, for example one built only with the standalone CLI, is not
detected.

The editor runs the server from the flake, not a copy in the project's
`node_modules/.bin`.

## Elixir debugging

The locked Nix `elixir-ls` package provides `elixir-debug-adapter` (ElixirLS
0.30.0). Only its DAP server is started; Expert remains the Elixir LSP.
Launch Neovim inside your project's development shell, with a compatible
Elixir/OTP pair and fetched Mix dependencies (`mix deps.get`). ElixirLS 0.30
supports Elixir 1.19 on OTP 26–28; consult its support matrix for older versions.

Open an `.ex` file within a Mix project, set a breakpoint with `<leader>db`,
and press `<leader>dc`, selecting `mix test`. The nearest `mix.exs` supplies
`projectDir`; tests and test helpers are loaded for interpretation. Use
`<leader>di` / `<leader>do` / `<leader>dO` to step, `<leader>dr` for the REPL,
and `<leader>du` for the UI. The UI opens on launch and closes when the session
ends. `:lua require('dap').terminate()` stops a session.

For a single test, customize `taskArgs` and `requireFiles` together in
`require('dap').configurations.elixir`; for umbrella tests, set `projectDir`
to the umbrella root. BEAM files need debug information. NIF modules cannot
be interpreted. Phoenix requires a dedicated `phx.server` configuration with
`exitAfterTaskReturns = false` and selective module interpretation; the supplied
configuration is for tests. Review `:DapShowLog` if startup fails.

## Plugin loading failures

Each enabled plugin's `extraLua` runs in its own function scope under a
protected call. A `local` declared by one plugin is not visible to another; use
a global or `require` to share values. If a snippet raises, init goes on with
the other plugins, keymaps and autocmds, and an error notification names the
plugin (its path under `plugins`, such as `debug.dap`) and the cause. The
messages are also kept in `NixNvim.failures`:

```vim
:lua =NixNvim.failures
```

What the failing snippet would have set up after the error is missing, so its
features and keys may not work until the cause is fixed. Check `pluginNames`,
then rebuild the package. The smoke, Expert, Mix and project checks fail when
`NixNvim.failures` is not empty.

Only plugin snippets are isolated. Errors in `baseLua`, keymaps or autocmds
still stop init, as does a Lua syntax error anywhere, because init is compiled
as a single file.

Enabled Telescope and DAP components are required during initialization:
`NixNvim.require_plugin` raises an error with the module name and original
cause, which is reported as above. Disabling the owning plugin module still
omits its initialization. Cross-plugin keybindings use `NixNvim.safe_require`
because their target can be disabled independently; failures produce a
scheduled warning rather than silently doing nothing. Optional Telescope
extensions remain best-effort.
