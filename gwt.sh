# gwt - git worktree wrappers for the .bare workspace layout.
# Source this file from zsh or bash. See README.md, or run `gwt help`.

# oh-my-zsh's git plugin aliases gwt to `git worktree`. An alias would shadow
# the function; the pass-through in gwt() keeps the alias's behavior working.
unalias gwt 2>/dev/null

# Print an error and return 1, so callers can write: check || _gwt_err ... || return 1
_gwt_err() { printf 'gwt: %s\n' "$*" >&2; return 1; }

_gwt_help() {
  printf '%s\n' 'gwt - git worktree wrappers for the .bare workspace layout

Usage:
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

Commands:
  init    Creates <dir>/.bare, a .git file pointing at it, and a worktree
          for the initial branch, with no remote. <dir> defaults to the
          current directory.

  clone   Creates <dir>/.bare, a .git file pointing at it, and a worktree
          for the default branch. <dir> defaults to the repo name. An
          empty repo gets no worktree; start one with `gwt new`.

  open    Enters an existing worktree by its directory or branch name.
          If needed, creates a worktree for a local branch or a branch
          on one remote. Use <remote>/<branch> to choose a remote.
          A new local branch for a remote branch tracks that remote.
          Open never fetches.

          With <dir>, use that directory relative to the workspace root.
          A branch already checked out elsewhere stays where it is.

          `gwt open -` goes back to the worktree left by the last
          `gwt open` or `gwt new` in this shell. A plain cd is not tracked.

  new     Creates <branch> and enters its worktree. It starts at <start>
          or at the current HEAD (the default branch at the workspace
          root). Fails if the branch already exists.

  close   Removes <root>/<worktree> with `git worktree remove`, which
          refuses if the worktree has uncommitted changes or untracked
          files. With -f, removes it anyway and those changes are lost.
          The branch is kept: delete it with `git branch -d`, or get the
          worktree back with `gwt open`.

  repair  From the workspace root, repair verified worktree links after
          moving an absolute-link workspace. Arguments are passed to
          `git worktree repair`.

Layout:
  <root>/
    .bare/       git data; its HEAD names the default branch
    .git         file pointing at .bare
    main/        one directory per branch
    <branch>/

  New workspaces use relative worktree links on Git 2.48+, unless
  worktree.useRelativePaths is false. Git 2.48+ is required to use
  repositories with relative worktree links.

Completion:
  open    worktrees, local branches without a worktree, and remote names
          ending in /. After a remote prefix, only branches on that remote
  close   worktree directories

Examples:
  gwt clone git@github.com:user/repo.git
  gwt new fix-parser
  gwt open -
  gwt open fix-parser
  gwt open paperplane origin/feat/paperplane
  gwt open paperplane
  gwt close fix-parser
  gwt open fix-parser
  gwt list'
}

# Print the workspace root: the parent of the shared .bare directory.
_gwt_root() {
  local common
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
  case $common in
    */.bare) printf '%s\n' "${common%/.bare}" ;;
    *) _gwt_err "not in a gwt workspace" ;;
  esac
}

# Print the default branch of the workspace rooted at $1: .bare's HEAD.
_gwt_default() {
  local ref
  ref=$(git -C "$1" symbolic-ref --quiet HEAD) && printf '%s\n' "${ref#refs/heads/}"
}

# Create the workspace skeleton in $1: .bare, and the .git file pointing at it.
_gwt_bare() {
  local relative
  git init --quiet --bare "$1/.bare" && printf 'gitdir: ./.bare\n' >"$1/.git" || return 1
  case $(LC_ALL=C git -C "$1" worktree add -h 2>&1) in
    *'--[no-]relative-paths'*)
      relative=$(git -C "$1" config --bool --get worktree.useRelativePaths) ||
        [ "$?" -eq 1 ] || return 1
      git -C "$1" config --local worktree.useRelativePaths "${relative:-true}"
      ;;
  esac
}

_gwt_init() {
  local dir="${1-.}" default
  [ $# -le 1 ] && [ -n "$dir" ] || _gwt_err "usage: gwt init [<dir>]" || return 1
  [ ! -e "$dir/.git" ] && [ ! -e "$dir/.bare" ] ||
    _gwt_err "'$dir' already contains .git or .bare" || return 1
  _gwt_bare "$dir" && default=$(_gwt_default "$dir") &&
    git -C "$dir" worktree add --orphan -b "$default" "$default"
}

_gwt_clone() {
  local url="${1-}" dir="${2-}" default
  [ -n "$dir" ] || { dir=${url%/}; dir=${dir%/.git}; dir=${dir%.git}; dir=${dir##*[/:]}; }
  [ -n "$dir" ] && [ $# -le 2 ] || _gwt_err "usage: gwt clone <url> [<dir>]" || return 1
  [ ! -e "$dir" ] || _gwt_err "'$dir' already exists" || return 1
  # A relative local path would otherwise be resolved from inside <dir>.
  case $url in /*) ;; *) [ ! -e "$url" ] || url=$PWD/$url ;; esac
  # Not `git clone --bare`: it omits the fetch refspec for remote-tracking
  # branches and creates a local branch for every remote branch.
  if _gwt_bare "$dir" &&
    git -C "$dir" remote add origin "$url" &&
    git -C "$dir" fetch origin; then
    # An empty remote has no default branch to check out. Like `git clone`,
    # succeed with a warning; `gwt new` then starts an orphan branch.
    if [ -z "$(git -C "$dir" for-each-ref --count=1 refs/remotes/origin)" ]; then
      printf 'gwt: cloned an empty repository; no worktree created (to start one: gwt new <branch>)\n' >&2
      return 0
    fi
    git -C "$dir" remote set-head origin --auto &&
      default=$(git -C "$dir" symbolic-ref --quiet refs/remotes/origin/HEAD) &&
      default=${default#refs/remotes/origin/} &&
      git -C "$dir" symbolic-ref HEAD "refs/heads/$default" &&
      git -C "$dir" worktree add --track -b "$default" "$default" "origin/$default" &&
      return 0
  fi
  command rm -rf -- "$dir"
  _gwt_err "clone failed"
}

# Verify both links before entering a worktree at a registered path.
_gwt_worktree_link_matches() {
  local root=$1 wt=$2 dirs admin backlink
  [ -f "$wt/.git" ] && [ ! -L "$wt/.git" ] || return 1
  dirs=$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir --absolute-git-dir 2>/dev/null) ||
    return 1
  admin=${dirs#"$root/.bare"$'\n'}
  [ "$dirs" != "$admin" ] && [ "${admin%/*}" = "$root/.bare/worktrees" ] &&
    [ -f "$admin/gitdir" ] || return 1
  backlink=$(<"$admin/gitdir") || return 1
  case $backlink in /*) ;; *) backlink=$admin/$backlink ;; esac
  case $backlink in */.git) [ "${backlink%/.git}" -ef "$wt" ] ;; *) return 1 ;; esac
}

# Change worktrees, remembering the root of the one the shell left.
_gwt_enter() {
  local root=$1 wt=$2 here
  _gwt_worktree_link_matches "$root" "$wt" ||
    _gwt_err "worktree link does not match its registration: $wt" || return 1
  here=$(git rev-parse --show-toplevel 2>/dev/null && printf '.') || here=''
  here=${here%$'\n'.}
  builtin cd -P -- "$wt" || return 1
  case $here in
    "$root"/*) [ "$here" = "$PWD" ] || _gwt_prev=$here ;;
  esac
}

# Normalize globbing only in subshells that enumerate on-disk entries.
_gwt_enable_globs() {
  set +o noglob
  unset GLOBIGNORE
  if [ -n "${ZSH_VERSION-}" ]; then
    setopt dotglob nullglob
  else
    shopt -u failglob
    shopt -s dotglob nullglob
  fi
}

# Git versions without `worktree list -z` only write absolute links. Read
# these directly so a newline in the path cannot split a worktree record.
_gwt_legacy_worktree_list() (
  local root=$1 admin backlink branch
  _gwt_enable_globs
  for admin in "$root/.bare/worktrees/"*; do
    [ -f "$admin/gitdir" ] || continue
    backlink=$(<"$admin/gitdir") || continue
    case $backlink in /*/.git) ;; *) continue ;; esac
    branch=$(git --git-dir="$admin" symbolic-ref --quiet HEAD 2>/dev/null) || branch=''
    printf 'worktree %s\0branch %s\0\0' "${backlink%/.git}" "$branch"
  done
)

# Emit NUL-terminated records: branch (empty when detached), tab, absolute path.
_gwt_worktree_records() {
  local root=$1 line wt='' branch=''
  {
    git -C "$root" worktree list --porcelain -z 2>/dev/null ||
      _gwt_legacy_worktree_list "$root"
  } | while IFS= read -r -d '' line; do
    case $line in
      'worktree '*) wt=${line#worktree } ;;
      'branch refs/heads/'*) branch=${line#branch refs/heads/} ;;
      '')
        [ -z "$wt" ] || [ "$wt" = "$root/.bare" ] || printf '%s\t%s\0' "$branch" "$wt"
        wt='' branch=''
        ;;
    esac
  done
}

# An unborn branch has no local ref yet but can be checked out in a worktree.
_gwt_has_local_branch() {
  local root=$1 branch=$2 entry
  git -C "$root" show-ref --verify --quiet "refs/heads/$branch" && return 0
  while IFS= read -r -d '' entry; do
    [ "${entry%%$'\t'*}" != "$branch" ] || return 0
  done
  return 1
}

# Find the longest configured remote prefix of $1, reading remote names on stdin.
_gwt_remote_prefix() {
  local remote best=''
  while IFS= read -r remote; do
    case $1 in
      "$remote"/*) [ "${#remote}" -le "${#best}" ] || best=$remote ;;
    esac
  done
  printf '%s\n' "$best"
}

_gwt_has_remote_ref() {
  local ref=$2
  [ "$(git -C "$1" for-each-ref --format='%(refname) %(symref)' "$ref")" = "$ref " ]
}

# Resolve an explicit remote ref or find an exact branch name on one remote.
_gwt_resolve_remote() {
  local root=$1 name=$2 remotes remote qualified found=''
  remotes=$(git -C "$root" remote) || return 1
  qualified=$(_gwt_remote_prefix "$name" <<< "$remotes")
  if [ -n "$qualified" ] && _gwt_has_remote_ref "$root" "refs/remotes/$name"; then
    printf '%s %s\n' "$qualified" "${name#"$qualified"/}"
    return
  fi
  while IFS= read -r remote; do
    [ -n "$remote" ] && _gwt_has_remote_ref "$root" "refs/remotes/$remote/$name" || continue
    [ -z "$found" ] || _gwt_err "'$name' is on several remotes; use <remote>/$name" || return 1
    found=$remote
  done <<< "$remotes"
  [ -n "$found" ] || _gwt_err "no branch '$name' (to create it: gwt new $name)" || return 1
  printf '%s %s\n' "$found" "$name"
}

# Git can create a branch before rejecting an occupied destination.
_gwt_check_destination() (
  local root=$1 wt=$2 ancestor=$2 entry
  while [ ! -d "$ancestor" ]; do
    [ ! -e "$ancestor" ] && [ ! -L "$ancestor" ] ||
      _gwt_err "worktree path is not a directory: $ancestor" || return 1
    ancestor=${ancestor%/*}
    ancestor=${ancestor:-/}
  done
  builtin cd -P -- "$ancestor" || return 1
  case $PWD in
    "$root/.bare"|"$root/.bare"/*) _gwt_err "worktree path is inside .bare: $wt"; return 1 ;;
    "$root"|"$root"/*) ;;
    *) _gwt_err "worktree path is outside the workspace: $wt"; return 1 ;;
  esac
  _gwt_enable_globs
  for entry in "$wt"/*; do
    _gwt_err "worktree path already exists: $wt"
    return 1
  done
)

_gwt_open() {
  local name dir='' root target entry wt current occupied='' branch ref='' resolved upstream
  local -a records=()
  case $# in
    1) name=$1 ;;
    2) dir=$1 name=$2
       case $dir in
         ''|-*|/*|..|../*|*/..|*/../*)
           _gwt_err "<dir> must be a relative path inside the workspace"; return 1 ;;
       esac ;;
    *) name='' ;;
  esac
  case $name in
    -) [ $# -eq 1 ] || name='' ;;
    -*) name='' ;;
  esac
  [ -n "$name" ] || _gwt_err "usage: gwt open ([<dir>] <branch> | -)" || return 1
  root=$(_gwt_root) || return 1
  target=$root/${dir:-$name}
  if [ "$name" = - ]; then
    case ${_gwt_prev-} in
      "$root"/*) target=$_gwt_prev ;;
      *) _gwt_err "no previous worktree"; return 1 ;;
    esac
  fi

  while IFS= read -r -d '' entry; do
    wt=${entry#*$'\t'}
    case $wt in
      "$root"/*)
        if [ "$wt" = "$target" ] || [ "$wt" -ef "$target" ]; then
          if [ -n "$dir" ]; then
            target=$wt occupied=$wt current=${entry%%$'\t'*}
          elif [ -e "$wt/.git" ]; then
            _gwt_enter "$root" "$wt"
            return
          elif [ "$name" != - ]; then
            _gwt_err "worktree is gone: $wt"
            return 1
          fi
        fi
        ;;
    esac
    records+=("$entry")
  done < <(_gwt_worktree_records "$root")
  [ "$name" != - ] ||
    _gwt_err "the previous worktree is gone: ${target#"$root"/}" || return 1

  branch=$name
  if ! _gwt_has_local_branch "$root" "$name" < <(printf '%s\0' "${records[@]}"); then
    resolved=$(_gwt_resolve_remote "$root" "$name") || return 1
    branch=${resolved#* }
    ref=refs/remotes/${resolved%% *}/$branch
    if _gwt_has_local_branch "$root" "$branch" < <(printf '%s\0' "${records[@]}"); then
      upstream=$(git -C "$root" for-each-ref --format='%(upstream)' "refs/heads/$branch")
      [ "$upstream" = "$ref" ] ||
        _gwt_err "local branch '$branch' does not track '${ref#refs/remotes/}'" || return 1
      ref=''
    fi
  fi

  if [ -n "$occupied" ] && [ -n "$dir" ]; then
    [ "$current" = "$branch" ] ||
      _gwt_err "worktree '$occupied' is on ${current:-a detached HEAD}, not '$branch'" || return 1
  fi
  for entry in "${records[@]}"; do
    [ "${entry%%$'\t'*}" = "$branch" ] || continue
    wt=${entry#*$'\t'}
    case $wt in
      "$root"/*)
        if [ -z "$dir" ] || [ "$target" = "$wt" ]; then
          [ -e "$wt/.git" ] || _gwt_err "worktree is gone: $wt" || return 1
          _gwt_enter "$root" "$wt"
          return
        fi
        ;;
    esac
    _gwt_err "branch '$branch' already has a worktree at $wt"
    return 1
  done

  target=$root/${dir:-$branch}
  _gwt_check_destination "$root" "$target" || return 1
  if [ -n "$ref" ]; then
    git -C "$root" worktree add --track -b "$branch" -- "$target" "$ref" || return 1
  else
    git -C "$root" worktree add -- "$target" "$branch" || return 1
  fi
  _gwt_enter "$root" "$target"
}

_gwt_new() {
  local branch=${1-} root target
  [ -n "$branch" ] && [ "${branch#-}" = "$branch" ] && [ $# -le 2 ] &&
    { [ $# -eq 1 ] || [ "$2" = - ] || { [ -n "$2" ] && [ "${2#-}" = "$2" ]; }; } ||
    _gwt_err "usage: gwt new <branch> [<start>]" || return 1
  root=$(_gwt_root) || return 1
  git check-ref-format "refs/heads/$branch" ||
    _gwt_err "invalid branch name: '$branch'" || return 1
  if _gwt_has_local_branch "$root" "$branch" < <(_gwt_worktree_records "$root"); then
    _gwt_err "branch '$branch' already exists"
    return 1
  fi
  target=$root/$branch
  _gwt_check_destination "$root" "$target" || return 1
  shift
  # Resolve HEAD and <start> in the caller's worktree, or in .bare at the root.
  git worktree add -b "$branch" -- "$target" "$@" || return 1
  _gwt_enter "$root" "$target"
}

_gwt_close() {
  local dir='' count=0 arg root wt='' entry candidate here inside=''
  for arg in "$@"; do
    case $arg in -f|--force) ;; *) dir=$arg; count=$((count + 1)) ;; esac
  done
  [ "$count" -eq 1 ] && [ -n "$dir" ] && [ "${dir#-}" = "$dir" ] ||
    _gwt_err "usage: gwt close [-f] <worktree>" || return 1
  root=$(_gwt_root) || return 1
  [ -e "$root/$dir/.git" ] || _gwt_err "no worktree for '$dir'" || return 1
  while IFS= read -r -d '' entry; do
    candidate=${entry#*$'\t'}
    case $candidate in
      "$root"/*)
        if [ "$candidate" -ef "$root/$dir" ]; then wt=$candidate; break; fi ;;
    esac
  done < <(_gwt_worktree_records "$root")
  [ -n "$wt" ] || _gwt_err "no worktree for '$dir'" || return 1
  dir=${wt#"$root"/}
  # Hand git the same arguments, with the directory resolved from the root.
  for arg in "$@"; do
    shift
    case $arg in -f|--force) set -- "$@" "$arg" ;; *) set -- "$@" "$wt" ;; esac
  done
  here=$(pwd -P && printf '.')
  case "${here%$'\n'.}/" in "$wt"/*) inside=1 ;; esac
  git -C "$root" worktree remove "$@" || return 1
  [ -z "$inside" ] || builtin cd "$root" || return 1
  while [ "${dir%/*}" != "$dir" ]; do
    dir=${dir%/*}
    command rmdir "$root/$dir" 2>/dev/null || break
  done
}

# Only use real directories and regular gitfiles for automatic repair.
_gwt_has_gitfile_at() {
  [ -f "$1/.git" ] && [ ! -L "$1/.git" ] &&
    [ "$(builtin cd -P -- "$1" 2>/dev/null && printf '%s/.' "$PWD")" = "$1/." ]
}

_gwt_matches_gitfile() {
  _gwt_has_gitfile_at "$1" && [ "$(<"$1/.git")" = "gitdir: $2" ]
}

_gwt_repair_moved() (
  local root=$1 admin dotgit wt from suffix candidate moved previous_root='' id
  local -a targets=() blocked=()
  [ ! -L "$root/.bare/worktrees" ] ||
    _gwt_err "cannot verify worktree registrations: $root/.bare/worktrees" || return 1
  _gwt_enable_globs

  for admin in "$root/.bare/worktrees/"*; do
    [ -d "$admin" ] || continue
    [ ! -L "$admin" ] && [ ! -L "$admin/gitdir" ] && [ -f "$admin/gitdir" ] ||
      _gwt_err "cannot verify worktree registration: $admin" || return 1
    dotgit=$(<"$admin/gitdir")
    case $dotgit in
      /*/.git) wt=${dotgit%/.git} ;;
      */.git)
        # Relative links retain their registered paths when moved together.
        wt=$(builtin cd -P -- "$admin/${dotgit%/.git}" 2>/dev/null && printf '%s/.' "$PWD") ||
          continue
        wt=${wt%/.}
        ;;
      *) _gwt_err "cannot verify worktree registration: $admin"; return 1 ;;
    esac
    if [ -e "$wt" ] || [ -L "$wt" ]; then
      if ! _gwt_has_gitfile_at "$wt" ||
        [ "$(git -C "$wt" rev-parse --absolute-git-dir 2>/dev/null)" != "$admin" ]; then
        blocked+=("$admin")
      fi
      continue
    fi

    # A moved worktree must match both sides of its original registration:
    # its old location relative to the workspace, and the full old gitdir.
    from='' suffix=${wt#/} moved='' id=${admin##*/}
    while [ "${suffix#*/}" != "$suffix" ]; do
      from=$from/${suffix%%/*}
      suffix=${suffix#*/}
      candidate=$root/$suffix
      case $candidate in "$root/.bare"|"$root/.bare"/*) continue ;; esac
      _gwt_matches_gitfile "$candidate" "$from/.bare/worktrees/$id" || continue
      [ ! -e "$from/.bare/worktrees/$id" ] && [ ! -L "$from/.bare/worktrees/$id" ] ||
        _gwt_err "the old worktree registration still exists: $from/.bare/worktrees/$id" || return 1
      [ -z "$moved" ] || _gwt_err "several paths match worktree registration: $wt" || return 1
      [ -z "$previous_root" ] || [ "$previous_root" = "$from" ] ||
        _gwt_err "worktree links point to different former workspace roots" || return 1
      moved=$candidate previous_root=$from
    done
    [ -z "$moved" ] || targets+=("$moved")
  done

  # Git repairs every registered path that still exists, even when explicit
  # paths are passed. Permit an external worktree only if its original link
  # and its registered location both identify it.
  for admin in "${blocked[@]}"; do
    dotgit=$(<"$admin/gitdir")
    wt=${dotgit%/.git}
    case $wt in
      "$root"/*|"$previous_root"/*) ;;
      /*)
        if [ -n "$previous_root" ] &&
          _gwt_matches_gitfile "$wt" "$previous_root/.bare/worktrees/${admin##*/}"; then
          continue
        fi
        ;;
    esac
    _gwt_err "cannot safely repair: unverified worktree at $wt"
    return 1
  done
  [ "${#targets[@]}" -ne 0 ] || return 0
  git -C "$root/.bare" worktree repair -- "${targets[@]}"
)

_gwt_repair() {
  local root arg options=1
  if root=$(_gwt_root 2>/dev/null) && [ "$(pwd -P && printf '.')" = "$root"$'\n'. ]; then
    if [ $# -eq 0 ]; then
      _gwt_repair_moved "$root"
      return
    fi
    # Without paths, Git uses the current directory as a repair target.
    for arg in "$@"; do
      if [ -z "$options" ] || [ "${arg#-}" = "$arg" ]; then
        git worktree repair "$@"
        return
      fi
      [ "$arg" != -- ] || options=''
    done
    git -C "$root/.bare" worktree repair "$@"
  else
    git worktree repair "$@"
  fi
}

# Completion candidates, one per line, for any shell's completion to use.
# They never fetch, and print nothing outside a workspace.
_gwt_worktrees() {
  local root entry wt
  root=$(_gwt_root 2>/dev/null) || return 1
  while IFS= read -r -d '' entry; do
    wt=${entry#*$'\t'}
    case $wt in
      "$root"/*) printf '%s\n' "${wt#"$root"/}" ;;
    esac
  done < <(_gwt_worktree_records "$root")
}

_gwt_local_branches() {
  local root branch entry checked_out=''
  root=$(_gwt_root 2>/dev/null) || return 1
  while IFS= read -r -d '' entry; do
    checked_out=$checked_out${entry%%$'\t'*}$'\n'
  done < <(_gwt_worktree_records "$root")
  git -C "$root" for-each-ref --format='%(refname:lstrip=2)' refs/heads |
    while IFS= read -r branch; do
      case $'\n'$checked_out in
        *$'\n'"$branch"$'\n'*) ;;
        *) printf '%s\n' "$branch" ;;
      esac
    done
}

_gwt_remotes() {
  local root
  root=$(_gwt_root 2>/dev/null) || return 1
  git -C "$root" remote
}

_gwt_remote_branches() {
  local root ref
  root=$(_gwt_root 2>/dev/null) || return 1
  git -C "$root" for-each-ref --format='%(symref) %(refname)' "refs/remotes/$1/" |
    while IFS= read -r ref; do
      case $ref in
        ' refs/remotes/'*) printf '%s\n' "${ref# refs/remotes/}" ;;
      esac
    done
}

gwt() {
  local cmd="${1-help}"
  case $cmd in
    help|-h|--help) _gwt_help ;;
    init|clone|open|new|close|repair) shift; "_gwt_$cmd" "$@" ;;
    add)
      case ${2-} in
        -c|--create) _gwt_err "use 'gwt new <branch> [<start>]' instead of 'gwt add -c'" ;;
        *) _gwt_err "use 'gwt open [<dir>] <branch>' instead of 'gwt add'" ;;
      esac
      ;;
    switch) _gwt_err "use 'gwt open <worktree>' or 'gwt open -' instead of 'gwt switch'" ;;
    remove) _gwt_err "use 'gwt close [-f] <worktree>' instead of 'gwt remove'" ;;
    *) git worktree "$@" ;;
  esac
}
