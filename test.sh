#!/usr/bin/env bash
# Tests for gwt. Runs offline against a throwaway remote in a temp directory.
# Run under both shells:  zsh test.sh && bash test.sh

here=$(cd "$(dirname "$0")" && pwd) || exit 1
tmp=$(mktemp -d) || exit 1
tmp=$(cd "$tmp" && pwd -P) || exit 1
trap 'rm -rf "$tmp"' EXIT

# Isolate git from the real environment, and give it a global config that
# changes the defaults gwt must not depend on.
unset GIT_DIR GIT_WORK_TREE XDG_CONFIG_HOME
export LC_ALL=C HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
mkdir "$HOME"
git config --global user.name 'gwt test'
git config --global user.email 'gwt@example.invalid'
git config --global init.defaultBranch not-the-default
git config --global branch.autoSetupMerge false
git config --global worktree.guessRemote true

pass=0 fail=0

_result() { # _result <status> <wanted: 0 for success, 1 for failure> <description>
  if { [ "$1" -eq 0 ] && [ "$2" -eq 0 ]; } || { [ "$1" -ne 0 ] && [ "$2" -ne 0 ]; }; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    printf 'FAIL: %s\n' "$3"
    sed 's/^/    /' "$tmp/out"
  fi
}

ok() { # ok <description> <command...>: the command must succeed
  local desc="$1"; shift
  "$@" >"$tmp/out" 2>&1
  _result $? 0 "$desc"
}

no() { # no <description> <command...>: the command must fail
  local desc="$1"; shift
  "$@" >"$tmp/out" 2>&1
  _result $? 1 "$desc"
}

is() { # is <description> <actual> <expected>
  printf 'expected: %s\n  actual: %s\n' "$3" "$2" >"$tmp/out"
  [ "$2" = "$3" ]
  _result $? 0 "$1"
}

said() { # said <text>: the last ok/no command printed <text>
  if grep -qF -- "$1" "$tmp/out"; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    printf 'FAIL: expected output containing: %s\n' "$1"
    sed 's/^/    /' "$tmp/out"
  fi
}

commit() { # commit <worktree> <file>: commit a new file
  echo "$2" >"$1/$2" && git -C "$1" add "$2" && git -C "$1" commit -q -m "add $2"
}

kept() { # kept <branch>: its worktree and local branch both still exist
  ok "$1: worktree kept" [ -e "$ws/$1/.git" ]
  ok "$1: branch kept" git -C "$ws" show-ref --verify --quiet "refs/heads/$1"
}

gone() { # gone <branch>: its worktree is gone, and its local branch is kept
  no "$1: worktree removed" [ -e "$ws/$1" ]
  ok "$1: branch kept" git -C "$ws" show-ref --verify --quiet "refs/heads/$1"
}

# --- two remotes. origin's default branch is `trunk` (so nothing can assume
# `main`); it also has on-remote, spare, untouched, feat/remote, feat/paperplane
# and shared. fork has forked and shared. $seed is a plain repository used to push
# to both.
remote=$tmp/remote.git fork=$tmp/fork.git seed=$tmp/seed ws=$tmp/remote
git init -q --bare -b trunk "$remote"
git init -q --bare -b trunk "$fork"
git init -q -b trunk "$seed"
git -C "$seed" remote add origin "$remote"
commit "$seed" one
git -C "$seed" branch spare
git -C "$seed" branch untouched
git -C "$seed" branch feat/remote
git -C "$seed" branch feat/paperplane
git -C "$seed" branch shared
git -C "$seed" switch -q -c on-remote
commit "$seed" two
git -C "$seed" switch -q trunk
git -C "$seed" push -q origin trunk spare untouched feat/remote feat/paperplane shared on-remote
git -C "$seed" push -q "$fork" trunk shared trunk:forked

# --- sourcing: an existing `gwt` alias is replaced by the function
[ -z "${BASH_VERSION-}" ] || shopt -s expand_aliases
alias gwt='git worktree'
. "$here/gwt.sh"
no "the gwt alias is removed" alias gwt
ok "sourcing twice works" . "$here/gwt.sh"

# --- help
help=$(gwt help)
is "help: first line" "${help%%
*}" "gwt - git worktree wrappers for the .bare workspace layout"
is "help: last line" "${help##*
}" "  gwt list"
is "help: bare gwt" "$(gwt)" "$help"
is "help: -h" "$(gwt -h)" "$help"
is "help: --help" "$(gwt --help)" "$help"

# --- outside a workspace
cd "$tmp" || exit 1
no "open outside a repo fails" gwt open x
said "not in a gwt workspace"
cd "$seed" || exit 1
no "new in a plain repo fails" gwt new x
said "not in a gwt workspace"
no "open in a plain repo fails" gwt open trunk
said "not in a gwt workspace"
no "close in a plain repo fails" gwt close trunk
said "not in a gwt workspace"
is "no worktree candidates outside a workspace" "$(_gwt_worktrees 2>&1)" ""
is "no branch candidates outside a workspace" "$(_gwt_local_branches 2>&1)" ""
is "no remote candidates outside a workspace" "$(_gwt_remotes 2>&1)" ""
is "no remote branch candidates outside a workspace" "$(_gwt_remote_branches origin 2>&1)" ""

# --- clone
cd "$tmp" || exit 1
ok "clone" gwt clone "$remote"
is "clone: does not cd" "$PWD" "$tmp"
ok "clone: .bare holds the git data" [ -f "$ws/.bare/HEAD" ]
is "clone: .git file" "$(cat "$ws/.git")" "gitdir: ./.bare"
is "clone: fetch refspec" "$(git -C "$ws" config --get-all remote.origin.fetch)" \
  "+refs/heads/*:refs/remotes/origin/*"
is "clone: origin/HEAD" "$(git -C "$ws" symbolic-ref refs/remotes/origin/HEAD)" \
  "refs/remotes/origin/trunk"
is "clone: .bare's HEAD is the default branch" \
  "$(git -C "$ws" symbolic-ref HEAD)" "refs/heads/trunk"
ok "clone: remote-tracking branches exist" \
  git -C "$ws" show-ref --verify --quiet refs/remotes/origin/on-remote
is "clone: the only local branch is the default" \
  "$(git -C "$ws" for-each-ref --format='%(refname)' refs/heads)" "refs/heads/trunk"
is "clone: default branch upstream" \
  "$(git -C "$ws" rev-parse --abbrev-ref 'trunk@{upstream}')" "origin/trunk"
is "clone: default branch checked out at <dir>/<default>" \
  "$(git -C "$ws/trunk" symbolic-ref HEAD)" "refs/heads/trunk"
ok "clone: worktree has files" [ -f "$ws/trunk/one" ]
no "clone: fails if <dir> exists" gwt clone "$remote"
said "already exists"
ok "clone <url> <dir>" gwt clone "$remote" "$tmp/named"
ok "clone <url> <dir>: worktree" [ -f "$tmp/named/trunk/one" ]
ok "clone: relative path" gwt clone remote.git relative
ok "clone: relative path still fetches" git -C "$tmp/relative/trunk" fetch -q origin
no "clone: bad url fails" gwt clone "$tmp/missing.git" bad
no "clone: bad url leaves nothing behind" [ -e "$tmp/bad" ]
no "clone: no arguments" gwt clone
git init -q --bare "$tmp/empty.git"
ok "clone: empty remote succeeds" gwt clone "$tmp/empty.git" empty
said "cloned an empty repository"
said "gwt new <branch>"
ok "clone: empty remote keeps .bare" [ -f "$tmp/empty/.bare/HEAD" ]
is "clone: empty remote creates no worktree" \
  "$(git -C "$tmp/empty" worktree list --porcelain | grep -c '^worktree ')" "1"
cd "$tmp/empty" || exit 1
ok "clone: empty remote then new" gwt new first
is "clone: empty remote then new: enters the worktree" "$PWD" "$tmp/empty/first"
is "clone: empty remote then new: unborn branch" \
  "$(git -C "$tmp/empty/first" symbolic-ref HEAD)" "refs/heads/first"
cd "$tmp" || exit 1

# --- open, from a subdirectory of a worktree
git -C "$seed" switch -q -c late
commit "$seed" late-file
git -C "$seed" switch -q trunk
git -C "$seed" push -q origin late
mkdir "$ws/trunk/sub"
cd "$ws/trunk/sub" || exit 1
ok "open: branch on one remote" gwt open on-remote
is "open: enters the worktree" "$PWD" "$ws/on-remote"
ok "open: remote branch checked out" [ -f "$ws/on-remote/two" ]
is "open: remote branch is tracked" \
  "$(git -C "$ws" rev-parse --abbrev-ref 'on-remote@{upstream}')" "origin/on-remote"
ok "open: existing worktree is reused" gwt open on-remote
no "open: unfetched branch fails" gwt open late
said "gwt new late"
no "open: does not fetch" git -C "$ws" show-ref --verify --quiet refs/remotes/origin/late
git -C "$ws" fetch -q origin
ok "open: branch fetched by the user" gwt open late
ok "open: fetched branch checked out" [ -f "$ws/late/late-file" ]
is "open: fetched branch is tracked" \
  "$(git -C "$ws" rev-parse --abbrev-ref 'late@{upstream}')" "origin/late"

# A new branch starts at the current HEAD, like `git switch -c`.
cd "$ws/on-remote" || exit 1
no "open: a name that is not a branch fails" gwt open new
said "gwt new new"
no "open: a name that is not a branch creates nothing" [ -e "$ws/new" ]
ok "new: new branch, inside a worktree" gwt new new
is "new: enters the worktree" "$PWD" "$ws/new"
is "new: new branch starts at that worktree's HEAD" \
  "$(git -C "$ws" rev-parse new)" "$(git -C "$ws" rev-parse on-remote)"
no "new: new branch has no upstream" \
  git -C "$ws" rev-parse --verify --quiet 'new@{upstream}'
ok "new <branch> <start>" gwt new started trunk
is "new <branch> <start>: new branch starts there" \
  "$(git -C "$ws" rev-parse started)" "$(git -C "$ws" rev-parse trunk)"
cd "$ws/on-remote" || exit 1
ok "new: explicit HEAD" gwt new from-head HEAD
is "new: <start> is resolved in the current worktree" \
  "$(git -C "$ws" rev-parse from-head)" "$(git -C "$ws" rev-parse on-remote)"
git -C "$ws/on-remote" switch -q --detach trunk
git -C "$ws/on-remote" switch -q on-remote
cd "$ws/on-remote" || exit 1
ok "new: - starts from the previous checkout" gwt new from-previous -
is "new: - resolves in the current worktree" \
  "$(git rev-parse HEAD)" "$(git -C "$ws" rev-parse trunk)"
ok "new: close the previous-checkout fixture" gwt close from-previous
git -C "$ws" branch -D from-previous >/dev/null
cd "$ws" || exit 1
ok "new: new branch, at the workspace root" gwt new from-root
is "new: at the root, the branch starts at the default branch" \
  "$(git -C "$ws" rev-parse from-root)" "$(git -C "$ws" rev-parse trunk)"
no "new: existing branch fails" gwt new on-remote
said "already exists"
no "new: no name" gwt new
no "new: too many arguments" gwt new other trunk extra
no "new: unknown flag" gwt new -x other
no "new: unknown start fails" gwt new other absent-ref
no "new: bad arguments create nothing" [ -e "$ws/other" ]
mkdir "$ws/occupied"
touch "$ws/occupied/.hidden"
set -o noglob
no "new: nonempty destination fails" gwt new occupied
set +o noglob
no "new: an occupied destination creates no branch" \
  git -C "$ws" show-ref --verify --quiet refs/heads/occupied
touch "$ws/regular"
ln -s "$ws/missing" "$ws/dangling"
no "new: a regular file blocks a nested destination" gwt new regular/topic
no "new: a regular file ancestor creates no branch" \
  git -C "$ws" show-ref --verify --quiet refs/heads/regular/topic
no "new: a dangling symlink blocks a nested destination" gwt new dangling/topic
no "new: a dangling ancestor creates no branch" \
  git -C "$ws" show-ref --verify --quiet refs/heads/dangling/topic
no "open: a regular file blocks a custom destination" gwt open regular/sub origin/untouched
no "open: a regular file ancestor creates no branch" \
  git -C "$ws" show-ref --verify --quiet refs/heads/untouched
no "open: a regular file ancestor leaves no upstream config" \
  git -C "$ws" config --get branch.untouched.remote
is "new: failures leave the shell in place" "$PWD" "$ws/from-root"

git -C "$ws" branch --no-track local-only origin/on-remote
ok "open: existing local branch" gwt open local-only
is "open: existing local branch is checked out as it was" \
  "$(git -C "$ws/local-only" rev-parse HEAD)" "$(git -C "$ws" rev-parse origin/on-remote)"
is "open: existing local branch is on the branch" \
  "$(git -C "$ws/local-only" symbolic-ref HEAD)" "refs/heads/local-only"
no "open: no arguments" gwt open

# --- open with a second remote
git -C "$ws" remote add fork "$fork"
git -C "$ws" fetch -q fork
ok "open: <remote>/<branch>" gwt open fork/forked
is "open: <remote>/<branch> lives at <root>/<branch>" "$PWD" "$ws/forked"
is "open: <remote>/<branch> tracks that remote" \
  "$(git -C "$ws" rev-parse --abbrev-ref 'forked@{upstream}')" "fork/forked"
ok "open: bare name on exactly one of two remotes" gwt open spare
is "open: bare name tracks the remote that has it" \
  "$(git -C "$ws" rev-parse --abbrev-ref 'spare@{upstream}')" "origin/spare"
no "open: bare name on several remotes fails" gwt open shared
said "several remotes"
said "use <remote>/shared"
no "open: ambiguous name creates nothing" [ -e "$ws/shared" ]
is "open: ambiguity leaves the shell in place" "$PWD" "$ws/spare"
ok "open: qualified name resolves the ambiguity" gwt open fork/shared
is "open: qualified name tracks the named remote" \
  "$(git -C "$ws" rev-parse --abbrev-ref 'shared@{upstream}')" "fork/shared"

ok "open: exact local branch takes precedence over remote ambiguity" gwt open shared
is "open: reuses the worktree tracking one of the remotes" "$PWD" "$ws/shared"
no "open: an explicitly requested remote with a conflicting upstream fails" gwt open origin/shared
said "local branch 'shared' does not track 'origin/shared'"
no "open: symbolic remote HEAD is not a branch" gwt open origin/HEAD

# --- open with a custom directory
ok "open <dir> <branch>" gwt open paperplane origin/feat/paperplane
is "open <dir>: enters the custom directory" "$PWD" "$ws/paperplane"
no "open <dir>: worktree does not use the branch path" [ -e "$ws/feat/paperplane" ]
is "open <dir>: local branch keeps its name" \
  "$(git -C "$ws/paperplane" symbolic-ref HEAD)" "refs/heads/feat/paperplane"
is "open <dir>: local branch tracks the remote branch" \
  "$(git -C "$ws" rev-parse --abbrev-ref 'feat/paperplane@{upstream}')" "origin/feat/paperplane"
is "open <dir>: remote branch checked out" \
  "$(git -C "$ws/paperplane" rev-parse HEAD)" "$(git -C "$ws" rev-parse origin/feat/paperplane)"
is "open <dir>: worktree candidates use the custom directory" \
  "$(_gwt_worktrees | grep -F paperplane)" "paperplane"
is "open <dir>: branch candidates omit a branch with a custom worktree" \
  "$(_gwt_local_branches | grep -F feat/paperplane)" ""
ok "open <dir>: repeating the same request succeeds" gwt open paperplane origin/feat/paperplane
ok "open <dir>: opening by directory works" gwt open paperplane
ok "open <dir>: opening by branch works" gwt open feat/paperplane
ok "open <dir>: opening by qualified branch works" gwt open origin/feat/paperplane
is "open <dir>: every form reuses the custom directory" "$PWD" "$ws/paperplane"
no "open <dir>: another branch in the directory fails" gwt open paperplane on-remote
said "$ws/paperplane"
no "open <dir>: a branch already checked out elsewhere fails" gwt open other feat/paperplane
said "$ws/paperplane"
no "open <dir>: an already checked out branch creates no directory" [ -e "$ws/other" ]
git -C "$ws" branch paperplane
ok "open <dir>: directory is preferred over an exact local branch" gwt open paperplane
is "open <dir>: the preferred directory is still on the same branch" \
  "$(git symbolic-ref HEAD)" "refs/heads/feat/paperplane"
git -C "$ws/paperplane" switch -q --detach
ok "open <dir>: a detached worktree is navigable by directory" gwt open paperplane
no "open <dir>: a detached worktree cannot be repointed" gwt open paperplane feat/paperplane
said "detached HEAD"
ok "open <dir>: close uses the custom directory" gwt close paperplane
no "open <dir>: custom worktree removed" [ -e "$ws/paperplane" ]
git -C "$ws" branch -D paperplane >/dev/null
ok "open <dir>: full branch name kept" \
  git -C "$ws" show-ref --verify --quiet refs/heads/feat/paperplane
is "open <dir>: branch offered again after closing" \
  "$(_gwt_local_branches | grep -F feat/paperplane)" "feat/paperplane"
ok "open <dir>: a branch tracking the requested remote can be reopened" \
  gwt open 'a custom dir' origin/feat/paperplane
ok "open <dir>: equivalent directory spelling can be reopened" \
  gwt open './a custom dir/' feat/paperplane
is "open <dir>: spaces in the directory name are preserved" "$PWD" "$ws/a custom dir"
ok "open: set the custom directory as the previous worktree" gwt open trunk
mv "$ws/a custom dir" "$tmp/moved-custom"
git -C "$seed" worktree add -q --detach "$ws/a custom dir" trunk
no "open: a foreign worktree at a registered path fails by directory" gwt open 'a custom dir'
said "worktree link does not match"
no "open: a foreign worktree at a registered path fails by branch" gwt open feat/paperplane
no "open: a foreign worktree cannot satisfy an explicit directory" \
  gwt open 'a custom dir' feat/paperplane
no "open -: a foreign worktree cannot become the previous worktree" gwt open -
is "open: refuses the foreign checkout without changing directory" "$PWD" "$ws/trunk"
git -C "$seed" worktree remove "$ws/a custom dir"
mkdir "$ws/a custom dir"
cp "$ws/on-remote/.git" "$ws/a custom dir/.git"
no "open: a gitfile pointing to another worktree in the same repo fails" gwt open 'a custom dir'
rm "$ws/a custom dir/.git"
rmdir "$ws/a custom dir"
mv "$tmp/moved-custom" "$ws/a custom dir"
ok "open -: the restored previous worktree can be entered" gwt open -
ok "open <dir>: close a directory with spaces" gwt close 'a custom dir'
newline_dir=$'a custom dir\n'
mkdir "$ws/$newline_dir"
set -o noglob
ok "open <dir>: use an empty directory ending in a newline with globbing disabled" \
  gwt open "$newline_dir" feat/paperplane
set +o noglob
ok "open <dir>: reopen a directory ending in a newline by name" gwt open "$newline_dir"
ok "open <dir>: reopen a directory ending in a newline by branch" gwt open feat/paperplane
is "open <dir>: trailing newline is preserved" "$PWD" "$ws/$newline_dir"
ok "close: remove a directory ending in a newline" gwt close "$newline_dir"
is "close: leaves the removed worktree" "$PWD" "$ws"
no "open <dir>: missing branch fails" gwt open short origin/no-such-branch
no "open <dir>: missing branch creates no directory" [ -e "$ws/short" ]
no "open <dir>: empty directory fails" gwt open '' origin/feat/paperplane
no "open <dir>: absolute directory fails" gwt open "$tmp/outside" origin/feat/paperplane
no "open <dir>: parent directory fails" gwt open ../outside origin/feat/paperplane
no "open <dir>: too many arguments" gwt open short origin/feat/paperplane extra
ln -s "$tmp" "$ws/outside"
no "open <dir>: a symlink cannot place a worktree outside the workspace" \
  gwt open outside/paperplane feat/paperplane
said "outside the workspace"
no "open <dir>: creates nothing outside the workspace" [ -e "$tmp/paperplane" ]

# --- open -: the worktree that the last open or new left
unset _gwt_prev
cd "$ws" || exit 1
no "open -: fails before leaving a worktree" gwt open -
said "no previous worktree"
ok "open: from the workspace root" gwt open trunk
is "open: from the workspace root, directory" "$PWD" "$ws/trunk"
cd "$ws/trunk/sub" || exit 1
ok "open: leaving a subdirectory" gwt open on-remote
ok "open -" gwt open -
is "open -: goes to the root of the previous worktree" "$PWD" "$ws/trunk"
ok "open -: twice" gwt open -
is "open -: twice returns" "$PWD" "$ws/on-remote"
ok "open: to the current worktree" gwt open on-remote
ok "open -: after an open that went nowhere" gwt open -
is "open -: an open that went nowhere is not remembered" "$PWD" "$ws/trunk"
no "open: unknown name fails" gwt open nope
no "new: unknown start fails" gwt new nope unknown
is "open and new: failures leave the shell in place" "$PWD" "$ws/trunk"
ok "open -: after failures" gwt open -
is "open -: failures are not remembered" "$PWD" "$ws/on-remote"
cd "$ws/late" || exit 1
ok "open -: after a plain cd" gwt open -
is "open -: a plain cd is not remembered" "$PWD" "$ws/trunk"
ok "open -: remembers the worktree a plain cd went to" gwt open -
is "open -: back to where the cd went" "$PWD" "$ws/late"
cd "$ws" || exit 1
ok "open -: from the workspace root" gwt open -
is "open -: from the workspace root, directory" "$PWD" "$ws/trunk"
ok "new: create a worktree to test history" gwt new fleeting
ok "open -: back from a new worktree" gwt open -
is "open -: returns to the worktree new left" "$PWD" "$ws/trunk"
ok "open -: to the new worktree" gwt open -
ok "close: close the previous worktree" gwt close trunk
no "open -: the previous worktree is gone" gwt open -
said "is gone"
is "open -: stays put when it is gone" "$PWD" "$ws/fleeting"
no "open -: does not recreate the previous worktree" [ -e "$ws/trunk" ]
ok "open: back to the default branch" gwt open trunk
mkdir "$ws/trunk/sub"
no "new -" gwt new -
no "open - <extra>" gwt open - trunk

# --- close: the worktree goes, the branch stays
ok "close" gwt close from-root
gone from-root
ok "close: several in a row" \
  eval 'gwt close started && gwt close from-head && gwt close fleeting'
gone started
gone from-head
gone fleeting
ok "close: tracking branches" \
  eval 'gwt close late && gwt close forked && gwt close spare && gwt close shared'
gone late
gone forked
gone spare
gone shared

# --- close: unmerged commits stay on the branch
commit "$ws/new" work
work=$(git -C "$ws" rev-parse new)
ok "close: unmerged commits, inside the worktree" \
  eval 'mkdir "$ws/new/deep" && cd "$ws/new/deep" && gwt close new'
gone new
is "close: from a subdirectory of the worktree, ends at the root" "$PWD" "$ws"
is "close: the branch keeps its commits" "$(git -C "$ws" rev-parse new)" "$work"
ok "close: open brings the worktree back" gwt open new
ok "close: the worktree is back with its commits" [ -f "$ws/new/work" ]
ok "close: again" gwt close new
gone new

# --- close: uncommitted changes, run from inside the worktree
ok "new dirty" gwt new dirty
echo change >>one
no "close: refuses uncommitted changes" gwt close dirty
said "--force"
kept dirty
is "close: refusal does not cd" "$PWD" "$ws/dirty"
ok "close -f: uncommitted changes" gwt close -f dirty
gone dirty
is "close: from inside the worktree, ends at the root" "$PWD" "$ws"

# --- close: untracked files
ok "new untracked" gwt new untracked
echo new >"$ws/untracked/new-file"
no "close: refuses untracked files" gwt close untracked
said "--force"
kept untracked
ok "close <worktree> --force: untracked files" gwt close untracked --force
gone untracked

# --- close: a locked worktree needs -f twice, as in git
ok "new locked" gwt new locked
git -C "$ws" worktree lock "$ws/locked"
no "close: refuses a locked worktree" gwt close locked
no "close -f: refuses a locked worktree" gwt close -f locked
kept locked
ok "close -f -f: a locked worktree" gwt close -f -f locked
gone locked

# --- close: a detached worktree
ok "new moved" gwt new moved
git -C "$ws/moved" switch -q --detach
ok "close: a worktree that is not on its branch" gwt close moved
gone moved

# --- close: the default branch is a worktree like any other
ok "close: the default branch" gwt close trunk
gone trunk
ok "close: open the default branch again" gwt open trunk
kept trunk
mkdir "$ws/trunk/sub"

# --- close: bad arguments
no "close: unknown directory fails" gwt close nope
said "no worktree for 'nope'"
no "close: no arguments" gwt close
no "close: unknown flag" gwt close -x on-remote
kept on-remote

# --- branch names with slashes
cd "$ws/trunk" || exit 1
ok "slash: open remote branch" gwt open feat/remote
is "slash: remote branch is tracked" \
  "$(git -C "$ws" rev-parse --abbrev-ref 'feat/remote@{upstream}')" "origin/feat/remote"
ok "slash: create new branch" gwt new feat/new
ok "slash: worktree path is the branch name" [ -e "$ws/feat/new/.git" ]
ok "slash: open" gwt open feat/new
is "slash: open directory" "$PWD" "$ws/feat/new"
ok "slash: open - away and back" eval 'gwt open - && gwt open -'
is "slash: open - directory" "$PWD" "$ws/feat/new"
ok "slash: close from inside" gwt close feat/new
gone feat/new
ok "slash: close keeps a parent that is still in use" [ -e "$ws/feat/remote/.git" ]
is "slash: worktree candidates" "$(_gwt_worktrees | sort)" \
  "$(printf '%s\n' feat/remote local-only on-remote trunk)"
ok "slash: close the last one" gwt close feat/remote
gone feat/remote
no "slash: close removes the empty parent" [ -e "$ws/feat" ]
ok "slash: new nested" gwt new a/b/c
ok "slash: close nested" gwt close a/b/c
no "slash: close removes all empty parents" [ -e "$ws/a" ]

# --- pass-through
cd "$ws" || exit 1
is "pass-through: list" "$(gwt list)" "$(git worktree list)"
ok "pass-through: arguments" gwt lock --reason testing on-remote
is "pass-through: took effect" \
  "$(git worktree list --porcelain | grep -c '^locked testing$')" "1"
ok "pass-through: unlock" gwt unlock on-remote
ok "pass-through: move" gwt move on-remote moved-by-git
ok "open: branch finds a worktree moved by Git" gwt open on-remote
is "open: entered the moved directory" "$PWD" "$ws/moved-by-git"
cd "$ws" || exit 1
ok "pass-through: move back" gwt move moved-by-git on-remote
ok "pass-through: prune" gwt prune
no "pass-through: git's own failure" gwt no-such-subcommand
no "migration: add" gwt add legacy trunk
said "gwt open [<dir>] <branch>"
no "migration: add creates nothing" [ -e "$ws/legacy" ]
no "migration: add -c" gwt add -c legacy
said "gwt new <branch> [<start>]"
no "migration: add --create" gwt add --create legacy
said "gwt new <branch> [<start>]"
no "migration: switch" gwt switch trunk
said "gwt open <worktree>"
no "migration: remove" gwt remove -f trunk
said "gwt close [-f] <worktree>"
kept trunk

# --- completion candidates
cd "$ws/trunk/sub" || exit 1
is "candidates: worktrees" "$(_gwt_worktrees | sort)" \
  "$(printf '%s\n' local-only on-remote trunk)"
is "candidates: local branches without a worktree" \
  "$(_gwt_local_branches)" \
  "$(printf '%s\n' a/b/c dirty feat/new feat/paperplane feat/remote fleeting forked from-head \
    from-root late locked moved new shared spare started untracked)"
is "candidates: configured remote names" "$(_gwt_remotes)" "$(printf '%s\n' fork origin)"
is "candidates: plain slash prefix is not a configured remote" \
  "$(_gwt_remote_prefix feat/ <<< "$(_gwt_remotes)")" ""
is "candidates: nested remote branch stays qualified" \
  "$(_gwt_remote_prefix origin/feat/ <<< "$(_gwt_remotes)")" "origin"
git -C "$seed" push -q origin trunk:unfetched
git -C "$ws" remote set-head fork --auto >/dev/null
is "candidates: origin branches omit symbolic HEAD and unfetched refs" \
  "$(_gwt_remote_branches origin)" \
  "$(printf '%s\n' origin/feat/paperplane origin/feat/remote origin/late origin/on-remote \
    origin/shared origin/spare origin/trunk origin/untouched)"
is "candidates: fork branches are scoped to fork" "$(_gwt_remote_branches fork)" \
  "$(printf '%s\n' fork/forked fork/shared fork/trunk)"

# --- init: a workspace with no remote at all
cd "$tmp" || exit 1
ws=$tmp/local
ok "init <dir>" gwt init "$ws"
is "init: does not cd" "$PWD" "$tmp"
ok "init: .bare holds the git data" [ -f "$ws/.bare/HEAD" ]
is "init: .git file" "$(cat "$ws/.git")" "gitdir: ./.bare"
is "init: no remote" "$(git -C "$ws" remote)" ""
ok "init: worktree for git's initial branch" [ -e "$ws/not-the-default/.git" ]
no "init: refuses an existing workspace" gwt init "$ws"
no "init: too many arguments" gwt init a b
mkdir "$tmp/here"
cd "$tmp/here" || exit 1
ok "init: current directory" gwt init
ok "init: current directory, worktree" [ -e "$tmp/here/not-the-default/.git" ]
ok "init: open the unborn branch with an explicit directory" \
  gwt open not-the-default not-the-default
cd "$tmp/here" || exit 1
ok "init: rename the worktree of an unborn branch" gwt move not-the-default renamed
ok "init: find the renamed worktree by its unborn branch" gwt open not-the-default
is "init: enters the renamed worktree" "$PWD" "$tmp/here/renamed"
no "init: cannot create a second worktree for the same unborn branch" gwt new not-the-default
said "already exists"
no "init: rejecting an existing unborn branch creates no directory" [ -e "$tmp/here/not-the-default" ]
ok "init: new before the first commit" gwt new second
ok "init: new before the first commit, worktree" [ -e "$tmp/here/second/.git" ]

cd "$ws/not-the-default" || exit 1
commit "$ws/not-the-default" first
no "no remote: open - does not go to another workspace" gwt open -
said "no previous worktree"
ok "no remote: new" gwt new topic
is "no remote: new branch starts at the current HEAD" \
  "$(git -C "$ws" rev-parse topic)" "$(git -C "$ws" rev-parse not-the-default)"
ok "no remote: open" gwt open topic
is "no remote: open directory" "$PWD" "$ws/topic"
commit "$ws/topic" work
ok "no remote: close" gwt close topic
gone topic
is "no remote: close from inside ends at the root" "$PWD" "$ws"
is "no remote: worktree candidates" "$(_gwt_worktrees)" "not-the-default"
is "no remote: branch candidates" "$(_gwt_local_branches)" "topic"
is "no remote: remote candidates" "$(_gwt_remotes)" ""
ok "no remote: open brings the worktree back" gwt open topic
is "no remote: open a local branch, directory" "$PWD" "$ws/topic"
ok "no remote: the worktree is back with its commits" [ -f "$ws/topic/work" ]

# --- workspace portability
cd "$tmp" || exit 1
case $(LC_ALL=C git -C "$seed" worktree add -h 2>&1) in
  *'--[no-]relative-paths'*)
    is "relative links: clone stores its default locally" \
      "$(git -C "$tmp/remote" config --local --bool --get worktree.useRelativePaths)" true
    is "relative links: empty clone stores its default locally" \
      "$(git -C "$tmp/empty" config --local --bool --get worktree.useRelativePaths)" true
    is "relative links: init stores its default locally" \
      "$(git -C "$ws" config --local --bool --get worktree.useRelativePaths)" true
    ok "relative links: rename the whole workspace" mv "$ws" "$tmp/moved-relative"
    cd "$tmp/moved-relative" || exit 1
    ok "relative links: repair is a no-op" gwt repair
    is "relative links: repair prints nothing" "$(cat "$tmp/out")" ""
    ok "relative links: open after rename" gwt open topic
    is "relative links: enters the moved worktree" "$PWD" "$tmp/moved-relative/topic"
    ok "relative links: Git can read tracked files after rename" git ls-files --error-unmatch work
    relative_supported=1
    ;;
  *)
    no "older Git: clone leaves relative paths unset" \
      git -C "$tmp/remote" config --local --get worktree.useRelativePaths
    is "older Git: clone creates absolute links" "$(cat "$tmp/remote/trunk/.git")" \
      "gitdir: $tmp/remote/.bare/worktrees/trunk"
    no "older Git: init leaves relative paths unset" \
      git -C "$ws" config --local --get worktree.useRelativePaths
    relative_supported=0
    ;;
esac

cd "$tmp" || exit 1
git config --global worktree.useRelativePaths false
absolute=$tmp/absolute moved=$tmp/moved-absolute
ok "absolute links: clone with an explicit false setting" gwt clone "$remote" "$absolute"
is "absolute links: clone gitfile" "$(cat "$absolute/trunk/.git")" \
  "gitdir: $absolute/.bare/worktrees/trunk"
ok "absolute links: init with an explicit false setting" gwt init absolute-init
is "absolute links: init gitfile" "$(cat "$tmp/absolute-init/not-the-default/.git")" \
  "gitdir: $tmp/absolute-init/.bare/worktrees/not-the-default"
git config --global --unset worktree.useRelativePaths
cd "$absolute" || exit 1
ok "absolute links: new retains the workspace's choice" gwt new nested/one/topic
is "absolute links: new gitfile" "$(cat .git)" "gitdir: $absolute/.bare/worktrees/topic"
echo staged >patch
git add patch
echo dirty >>one
changes=$(git status --short)
git branch custom
custom_dir=$'custom/paper plane\n'
ok "absolute links: open a nested custom directory" gwt open "$custom_dir" custom
git switch -q --detach
git worktree lock --reason fixture "$absolute/$custom_dir"
git -C "$absolute" worktree add -q --detach "$tmp/external-registered" trunk
git -C "$absolute" worktree add -q --detach "$tmp/external/same-name" trunk
mv "$tmp/external/same-name" "$tmp/external/elsewhere"
mkdir "$absolute/external"
cp -R "$tmp/external/elsewhere" "$absolute/external/same-name"
git -C "$absolute" worktree add -q --detach "$absolute/aliased/symlink" trunk
mv "$absolute/aliased" "$tmp/aliased-replacement"
ln -s "$tmp/aliased-replacement" "$absolute/aliased"

cd "$tmp" || exit 1
cp -R "$absolute" "$tmp/copied-absolute"
cd "$tmp/copied-absolute" || exit 1
no "repair: refuses to adopt a copy while the original exists" gwt repair
said "unverified worktree"
is "repair: copied gitfile remains unchanged" "$(cat trunk/.git)" \
  "gitdir: $absolute/.bare/worktrees/trunk"
cd "$tmp" || exit 1
mv "$absolute" "$moved"
git -C "$seed" worktree add -q --detach "$absolute/trunk" trunk
reused_link=$(cat "$absolute/trunk/.git")
cd "$moved" || exit 1
no "repair: Git fails inside a moved absolute-link worktree" \
  git -C nested/one/topic status --short
no "repair: refuses when a foreign worktree occupies an old registered path" gwt repair
said "$absolute/trunk"
is "repair: refused repair leaves the foreign gitfile alone" "$(cat "$absolute/trunk/.git")" "$reused_link"
is "repair: refused repair leaves the moved gitfile alone" "$(cat trunk/.git)" \
  "gitdir: $absolute/.bare/worktrees/trunk"
git -C "$seed" worktree move "$absolute/trunk" "$tmp/foreign-trunk"

set -o noglob
ok "repair: find moved worktrees from the root even with globbing disabled" gwt repair
set +o noglob
is "repair: nested worktree and staged and dirty changes survive" \
  "$(git -C nested/one/topic status --short)" "$changes"
is "repair: nested worktree branch remains checked out" \
  "$(git -C nested/one/topic symbolic-ref HEAD)" "refs/heads/nested/one/topic"
ok "repair: custom worktree works" git -C "$custom_dir" diff --quiet
no "repair: custom worktree stays detached" git -C "$custom_dir" symbolic-ref -q HEAD
is "repair: worktree lock retained" "$(gwt list --porcelain | grep '^locked ')" "locked fixture"
ok "repair: external worktree still at its verified registered location works" \
  git -C "$tmp/external-registered" status --short
is "repair: relocated foreign gitfile is left alone" "$(cat "$tmp/foreign-trunk/.git")" "$reused_link"
is "repair: copied worktree ID at a different path is left alone" "$(cat external/same-name/.git)" \
  "$(cat "$tmp/external/elsewhere/.git")"
no "repair: does not guess where an external worktree went" \
  git -C "$tmp/external/elsewhere" status --short
no "repair: does not follow a symlink to a candidate" git -C aliased/symlink status --short
ok "repair: repeating repair succeeds with missing registrations" gwt repair
is "repair: repeating repair prints nothing" "$(cat "$tmp/out")" ""
ok "repair: explicit paths are relative to the workspace root" gwt repair external/../../external/elsewhere
ok "repair: explicit external worktree is repaired" git -C "$tmp/external/elsewhere" status --short
if [ "$relative_supported" -eq 1 ]; then
  ok "repair: flags without paths run from the bare repo" gwt repair --relative-paths
  is "repair: flags-only repair rewrites registered gitfiles" "$(cat trunk/.git)" \
    "gitdir: ../.bare/worktrees/trunk"
  no "repair: flags-only repair does not create .bare/gitdir" [ -e .bare/gitdir ]
fi
cd "$seed" || exit 1
ok "repair: passes through outside gwt workspaces" gwt repair

# --- zsh only: the completion file and the plugin entry point
if [ -n "${ZSH_VERSION-}" ]; then
  ok "zsh: completion file parses" zsh -n "$here/completions/_gwt"
  ok "zsh: plugin defines gwt and adds the completion to fpath" zsh -f -c \
    'source "$1/gwt.plugin.zsh" && (( $+functions[gwt] )) && (( ${fpath[(Ie)$1/completions]} ))' \
    zsh "$here"
fi

printf '%s: %d passed, %d failed\n' "${ZSH_VERSION:+zsh}${BASH_VERSION:+bash}" "$pass" "$fail"
[ "$fail" -eq 0 ]
