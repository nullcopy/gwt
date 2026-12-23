# gwt

A thin wrapper around `git worktree` for one workspace layout: a bare
repository in `.bare`, and one directory per branch next to it.

```
<root>/
  .bare/       git data
  .git         file pointing at .bare
  main/        one directory per branch
  <branch>/
```

`gwt` is a shell function: `gwt open` and `gwt new` change the directory
of your shell. It works in zsh and bash and depends only on
git (2.31 or newer; `gwt init`, and the first branch of an empty clone,
need 2.42). It does not expect a remote:
a workspace can have none, one, or several, and gwt never fetches outside
of `gwt clone`.

## Usage

```
gwt init [<dir>]              Create an empty workspace
gwt clone <url> [<dir>]       Clone a repo into a new workspace
gwt open [<dir>] <branch>     Enter a worktree, creating it if needed
gwt open -                    Return to the previous worktree
gwt new <branch> [<start>]     Create a branch and enter its worktree
gwt close [-f] <worktree>      Remove a worktree, keeping its branch
gwt repair                    Repair links after moving a workspace
gwt help                      Show this help
gwt <other> [<args>...]       Passed through to `git worktree`
                              (list, move, prune, lock, ...)
```

`gwt help` has the details. In short:

- `open` accepts an existing worktree directory or a branch name. It
  resolves a branch name as a local branch, a qualified
  `<remote>/<branch>`, or a branch found on exactly one remote. It reuses
  the branch's worktree or creates one at `<root>/<branch>` (for example,
  `<root>/feat/foo`). When it creates a local branch for a remote branch,
  the local branch tracks that remote. Fetch first if you want the latest
  remote branches.
- `open <dir> <branch>` uses `<root>/<dir>` and leaves the branch name
  intact. It succeeds again for the same directory and branch. If the
  branch is checked out in a different worktree, open that worktree
  directly.
- `new` starts a new branch and enters its worktree. Give it a start point
  or let it start from the current HEAD. At the workspace root, HEAD is
  the default branch that `.bare`'s HEAD points at.
- `open -` returns to the worktree that the last `open` or `new` in this
  shell left.
- `close` runs `git worktree remove` on `<root>/<worktree>`, so it refuses
  a worktree with uncommitted changes or untracked files unless given
  `-f`. The branch and its commits stay; use `git branch -d` to delete
  the branch.

```sh
gwt new fix-parser
gwt open -
gwt open fix-parser

gwt open paperplane origin/feat/paperplane
gwt open paperplane

# After committing your changes:
gwt close fix-parser
gwt open fix-parser
```

## Moving a workspace

On Git 2.48 or newer, `gwt init` and `gwt clone` default to relative
worktree links and store the choice in the workspace config. If your
effective `worktree.useRelativePaths` is `false`, they use absolute links.
Older Git also uses absolute links. Once relative worktree links have
been written, Git 2.48 or newer is required to use that repository.

Move a workspace with relative links as a unit:

```sh
mv /old/root /new/root
cd /new/root
```

For an absolute-link workspace you've already moved, repair its links
from the new workspace root:

```sh
cd /new/root
gwt repair
```

`gwt repair` uses the registered paths and matching worktree links to
identify moved worktrees. It stops if a registered path still exists and
its ownership cannot be verified. It does not search for external
worktrees that moved separately. If you know the new path of an external
worktree, pass that path to `gwt repair` to use Git's explicit repair.

To convert an existing absolute-link workspace before moving it, run
these commands from the workspace root with Git 2.48 or newer:

```sh
git config worktree.useRelativePaths true
git -C .bare worktree repair --relative-paths
```

Relative links keep worktrees working when they move with the workspace.
External worktrees can break if you move only the workspace and change
their relative path to `.bare`.

## Install

### zsh

Clone the repository, then add this to `~/.zshrc`:

```zsh
fpath+=(~/src/gwt/completions)   # before compinit
source ~/src/gwt/gwt.sh
```

With a plugin manager, load `nullcopy/gwt`; `gwt.plugin.zsh` sources the
function and registers the completion.

For `gwt open`, Tab offers worktree directories, local branches without a
worktree, and configured remotes such as `origin/`. Select a remote prefix
and press Tab again to see that remote's branches. This also works after a
custom directory, as in `gwt open paperplane origin/<TAB>`. Completion uses
local refs and never fetches.

Sourcing `gwt.sh` replaces any existing `gwt` alias, so load it after
anything that defines one.

### bash

Add this to `~/.bashrc`:

```bash
source ~/src/gwt/gwt.sh
```

There is no bash completion yet.

### Nix

The flake provides a package and a home-manager module:

```nix
{
  inputs.gwt.url = "github:nullcopy/gwt";
  inputs.gwt.inputs.nixpkgs.follows = "nixpkgs";
}
```

```nix
{
  imports = [ inputs.gwt.homeModules.default ];
  programs.gwt.enable = true;
}
```

The module sources the function in zsh and bash and installs the zsh
completion. It needs home-manager 25.05 or newer.

Without home-manager, source
`${inputs.gwt.packages.${system}.default}/share/gwt/gwt.sh` from your shell
configuration; the zsh completion is in `share/zsh/site-functions`.

## Tests

```sh
zsh test.sh && bash test.sh
```

or `nix flake check`, which runs the same script under both shells. The
tests are offline and work in a temporary directory.

## License

This project is licensed under the [GNU Affero General Public License v3.0 or later](LICENSE) (`AGPL-3.0-or-later`).
