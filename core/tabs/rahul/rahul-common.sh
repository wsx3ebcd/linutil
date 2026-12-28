#!/bin/sh -e

# Shared helpers for the Rahul tab. Source after ../common-script.sh.
#
#   RAHUL_SRC      base URL or local directory holding the dwm-titus and
#                  mybash repos (default https://github.com/wsx3ebcd)
#   RAHUL_BRANCH   branch to use (default dev)
#   RAHUL_HOME     where the clones live (default ~/.local/share/rahul)
#   RAHUL_DRY_RUN  1 = print what would change, change nothing

# shellcheck disable=SC2034
RAHUL_SRC="${RAHUL_SRC:-https://github.com/wsx3ebcd}"
RAHUL_BRANCH="${RAHUL_BRANCH:-dev}"
RAHUL_HOME="${RAHUL_HOME:-$HOME/.local/share/rahul}"
RAHUL_DRY_RUN="${RAHUL_DRY_RUN:-0}"

isDryRun() {
    [ "$RAHUL_DRY_RUN" = "1" ]
}

# Run a command, or only print it in dry-run mode.
rahulRun() {
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] $*${RC}"
        return 0
    fi
    "$@"
}

# rahulSync NAME [URL BRANCH DEPTH]
# Clone or fast-forward $RAHUL_HOME/NAME. Sets RAHUL_REPO_DIR.
# A dirty or diverged clone is left as it is and reported.
rahulSync() {
    name="$1"
    url="${2:-}"
    branch="${3:-$RAHUL_BRANCH}"
    depth="${4:-}"
    if [ -z "$url" ]; then
        case "$RAHUL_SRC" in
            /*) url="$RAHUL_SRC/$name" ;;
            *) url="${RAHUL_SRC%/}/$name.git" ;;
        esac
    fi
    RAHUL_REPO_DIR="$RAHUL_HOME/$name"

    if ! command_exists git; then
        printf "%b\n" "${RED}git is required${RC}"
        exit 1
    fi

    if [ ! -d "$RAHUL_REPO_DIR/.git" ]; then
        printf "%b\n" "${YELLOW}Cloning $url ($branch) into $RAHUL_REPO_DIR${RC}"
        if isDryRun; then
            printf "%b\n" "${YELLOW}[dry-run] git clone --branch $branch $url $RAHUL_REPO_DIR${RC}"
            return 0
        fi
        mkdir -p "$RAHUL_HOME"
        if [ -n "$depth" ]; then
            git clone --quiet --depth "$depth" --branch "$branch" "$url" "$RAHUL_REPO_DIR"
        else
            git clone --quiet --branch "$branch" "$url" "$RAHUL_REPO_DIR"
        fi
        return 0
    fi

    printf "%b\n" "${CYAN}Updating $RAHUL_REPO_DIR ($branch)${RC}"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] git fetch + fast-forward $branch${RC}"
        return 0
    fi
    git -C "$RAHUL_REPO_DIR" remote set-url origin "$url"
    git -C "$RAHUL_REPO_DIR" fetch --quiet origin "$branch"
    if [ -n "$(git -C "$RAHUL_REPO_DIR" status --porcelain)" ]; then
        printf "%b\n" "${YELLOW}Local changes in $RAHUL_REPO_DIR, not touching the checkout${RC}"
        return 0
    fi
    git -C "$RAHUL_REPO_DIR" checkout --quiet "$branch" 2>/dev/null ||
        git -C "$RAHUL_REPO_DIR" checkout --quiet -B "$branch" "origin/$branch"
    if ! git -C "$RAHUL_REPO_DIR" merge --quiet --ff-only "origin/$branch"; then
        printf "%b\n" "${YELLOW}$branch cannot fast-forward, keeping the local commits${RC}"
    fi
}

# rahulInstallFile SRC DST MODE: install with escalation, only when different.
# Returns 0 and sets RAHUL_CHANGED=1 when it installed (or would install).
rahulInstallFile() {
    src="$1"
    dst="$2"
    mode="${3:-644}"
    RAHUL_CHANGED=0
    if [ -r "$dst" ] && cmp -s "$src" "$dst"; then
        printf "%b\n" "${GREEN}$dst is already up to date${RC}"
        return 0
    fi
    if [ ! -r "$dst" ] && [ -e "$dst" ] && "$ESCALATION_TOOL" cmp -s "$src" "$dst" 2>/dev/null; then
        printf "%b\n" "${GREEN}$dst is already up to date${RC}"
        return 0
    fi
    RAHUL_CHANGED=1
    printf "%b\n" "${YELLOW}Installing $dst${RC}"
    rahulRun "$ESCALATION_TOOL" install -Dm"$mode" "$src" "$dst"
}
