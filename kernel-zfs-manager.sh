#!/usr/bin/env bash
set -euo pipefail

# This script is intended to run on OpenSUSE SlowRoll which uses service releases
# in the format sr plus a date. Example: sr20260402

LOGFILE="/var/log/kernel-zfs-manager.log"
DRYRUN=false

if [[ "${1:-}" == "--dry-run" ]]; then
    DRYRUN=true
    echo "[DRY-RUN] No installation or changes will be performed."
fi

log() {
    echo -e "$1"
    echo -e "$(date '+%F %T') $1" >> "$LOGFILE"
}

confirm() {
    local msg=$1
    if $DRYRUN; then
        return 0
    fi
    echo
    read -rp "$msg [y/N]: " answer
    [[ "$answer" =~ ^[yY]$ ]]
}

run() {
    if $DRYRUN; then
        log "[DRY-RUN] $*"
    else
        log "[RUN] $*"
        "$@"
    fi
}

log "=== Starting kernel-zfs-manager ==="

# ---------------------------------------------------------
# 1. Fetch available sr versions
# ---------------------------------------------------------

log "Fetching available kernel and ZFS versions..."

mapfile -t KERNEL_DEFAULT_SR < <(zypper se -s kernel-default   2>/dev/null | awk -F'|' '/kernel-default/   && /sr[0-9]+/ {gsub(/^ +| +$/,"",$4); print $4}' | sort -Vu || true)
mapfile -t KERNEL_LONGTERM_SR < <(zypper se -s kernel-longterm 2>/dev/null | awk -F'|' '/kernel-longterm/ && /sr[0-9]+/ {gsub(/^ +| +$/,"",$4); print $4}' | sort -Vu || true)
mapfile -t ZFS_DEFAULT_SR    < <(zypper se -s zfs-kmp-default  2>/dev/null | awk -F'|' '/zfs-kmp-default/  && /sr[0-9]+/ {gsub(/^ +| +$/,"",$4); print $4}' | sort -Vu || true)
mapfile -t ZFS_LONGTERM_SR   < <(zypper se -s zfs-kmp-longterm 2>/dev/null | awk -F'|' '/zfs-kmp-longterm/ && /sr[0-9]+/ {gsub(/^ +| +$/,"",$4); print $4}' | sort -Vu || true)

# Filter to only the two latest sr tags per package
filter_two_latest_sr() {
    local -a versions=("$@")
    if (( ${#versions[@]} == 0 )); then
        return
    fi
    # Extract unique sr tags, sorted
    local -a tags
    mapfile -t tags < <(printf "%s\n" "${versions[@]}" | grep -oP 'sr[0-9]{8}' | sort -Vu)
    local count=${#tags[@]}
    if (( count == 0 )); then
        return
    fi
    local latest="${tags[-1]}"
    local prev=""
    if (( count > 1 )); then
        prev="${tags[-2]}"
    fi
    for v in "${versions[@]}"; do
        local t
        t=$(grep -oP 'sr[0-9]{8}' <<< "$v" || true)
        if [[ "$t" == "$latest" || ( -n "$prev" && "$t" == "$prev" ) ]]; then
            echo "$v"
        fi
    done
}

mapfile -t KERNEL_DEFAULT_SR < <(filter_two_latest_sr "${KERNEL_DEFAULT_SR[@]+${KERNEL_DEFAULT_SR[@]}}")
mapfile -t KERNEL_LONGTERM_SR < <(filter_two_latest_sr "${KERNEL_LONGTERM_SR[@]+${KERNEL_LONGTERM_SR[@]}}")
mapfile -t ZFS_DEFAULT_SR < <(filter_two_latest_sr "${ZFS_DEFAULT_SR[@]+${ZFS_DEFAULT_SR[@]}}")
mapfile -t ZFS_LONGTERM_SR < <(filter_two_latest_sr "${ZFS_LONGTERM_SR[@]+${ZFS_LONGTERM_SR[@]}}")

log "Versions from the two latest sr tags:"
log "  kernel-default:  ${KERNEL_DEFAULT_SR[*]:-(none)}"
log "  kernel-longterm: ${KERNEL_LONGTERM_SR[*]:-(none)}"
log "  zfs-kmp-default: ${ZFS_DEFAULT_SR[*]:-(no sr version found)}"
log "  zfs-kmp-longterm: ${ZFS_LONGTERM_SR[*]:-(none)}"

match_versions() {
    local -n kernels=$1
    local -n zfss=$2
    local -a matches=()

    if (( ${#kernels[@]} == 0 || ${#zfss[@]} == 0 )); then
        return
    fi

    # Collect unique sr tags from zfs packages
    local -A zfs_tags=()
    for z in "${zfss[@]}"; do
        local zt
        zt=$(grep -oP 'sr[0-9]{8}' <<< "$z" || true)
        [[ -n "$zt" ]] && zfs_tags["$zt"]=1
    done

    # Match kernel versions whose sr tag exists among the zfs sr tags
    for k in "${kernels[@]}"; do
        local kt
        kt=$(grep -oP 'sr[0-9]{8}' <<< "$k" || true)
        if [[ -n "$kt" && -n "${zfs_tags[$kt]:-}" ]]; then
            matches+=("$k")
        fi
    done

    (( ${#matches[@]} )) && printf "%s\n" "${matches[@]}"
}

mapfile -t MATCH_DEFAULT < <(match_versions KERNEL_DEFAULT_SR ZFS_DEFAULT_SR)
mapfile -t MATCH_LONGTERM < <(match_versions KERNEL_LONGTERM_SR ZFS_LONGTERM_SR)

LATEST_DEFAULT=""
PREV_DEFAULT=""
if (( ${#MATCH_DEFAULT[@]} > 0 )); then
    LATEST_DEFAULT="${MATCH_DEFAULT[-1]}"
    if (( ${#MATCH_DEFAULT[@]} > 1 )); then
        PREV_DEFAULT="${MATCH_DEFAULT[-2]}"
    fi
fi
LATEST_LONGTERM=""
PREV_LONGTERM=""
if (( ${#MATCH_LONGTERM[@]} > 0 )); then
    LATEST_LONGTERM="${MATCH_LONGTERM[-1]}"
    if (( ${#MATCH_LONGTERM[@]} > 1 )); then
        PREV_LONGTERM="${MATCH_LONGTERM[-2]}"
    fi
fi

log ""
if (( ${#ZFS_DEFAULT_SR[@]} == 0 )); then
    log "NOTE: zfs-kmp-default has no sr versions in the repo right now."
    log "      kernel-default can be installed without a matching ZFS."
fi
if (( ${#ZFS_LONGTERM_SR[@]} == 0 )); then
    log "NOTE: zfs-kmp-longterm has no sr versions in the repo right now."
fi
log ""
log "Matching sr versions (kernel + zfs available for the same sr tag):"
log "  Default:  ${MATCH_DEFAULT[*]:-(none)}"
log "  Longterm: ${MATCH_LONGTERM[*]:-(none)}"
log ""
log "Latest matching version:"
log "  Default:  ${LATEST_DEFAULT:-none}"
log "  Longterm: ${LATEST_LONGTERM:-none}"
log "Previous matching version:"
log "  Default:  ${PREV_DEFAULT:-none}"
log "  Longterm: ${PREV_LONGTERM:-none}"

if [[ -z "$LATEST_DEFAULT" && -z "$LATEST_LONGTERM" ]]; then
    log "No matching sr versions found."
    log "This may be because ZFS packages lack sr tags in the repo."
    log "Aborting."
    exit 1
fi

# ---------------------------------------------------------
# 2. Check installed versions
# ---------------------------------------------------------

installed_version() {
    rpm -q "$1" --qf "%{VERSION}-%{RELEASE}" 2>/dev/null || echo ""
}

INSTALLED_DEFAULT=$(installed_version kernel-default)
INSTALLED_LONGTERM=$(installed_version kernel-longterm)

log "Installed versions:"
log "  kernel-default:  ${INSTALLED_DEFAULT:-none}"
log "  kernel-longterm: ${INSTALLED_LONGTERM:-none}"

version_newer() {
    [[ "$(printf "%s\n%s" "$1" "$2" | sort -V | tail -n1)" == "$1" ]] && [[ "$1" != "$2" ]]
}

# ---------------------------------------------------------
# 3. Install only if a newer version is available
# ---------------------------------------------------------

install_pkg() {
    local pkg=$1
    local ver=$2
    run zypper -n in "$pkg=$ver"
}

# Find the latest zfs version matching a given sr tag
find_zfs_version_for_sr() {
    local -n zfs_versions=$1
    local sr_tag=$2
    local result=""
    for z in "${zfs_versions[@]}"; do
        local zt
        zt=$(grep -oP 'sr[0-9]{8}' <<< "$z" || true)
        if [[ "$zt" == "$sr_tag" ]]; then
            result="$z"
        fi
    done
    echo "$result"
}

log ""
log "--- Step 3: Installation check ---"

if [[ -n "$LATEST_DEFAULT" ]] && version_newer "$LATEST_DEFAULT" "$INSTALLED_DEFAULT"; then
    LATEST_DEFAULT_SR_TAG=$(grep -oP 'sr[0-9]{8}' <<< "$LATEST_DEFAULT" || true)
    ZFS_FOR_DEFAULT=$(find_zfs_version_for_sr ZFS_DEFAULT_SR "$LATEST_DEFAULT_SR_TAG")
    log "Newer kernel-default available: $LATEST_DEFAULT (installed: ${INSTALLED_DEFAULT:-none})"
    [[ -n "$ZFS_FOR_DEFAULT" ]] && log "  Matching zfs-kmp-default: $ZFS_FOR_DEFAULT"
    if confirm "Do you want to install kernel-default + zfs-kmp-default version $LATEST_DEFAULT?"; then
        install_pkg kernel-default "$LATEST_DEFAULT"
        [[ -n "$ZFS_FOR_DEFAULT" ]] && install_pkg zfs-kmp-default "$ZFS_FOR_DEFAULT"
    else
        log "User skipped installation of kernel-default."
    fi
else
    log "Skipping kernel-default (no newer sr version than installed)."
fi

if [[ -n "$LATEST_LONGTERM" ]] && version_newer "$LATEST_LONGTERM" "$INSTALLED_LONGTERM"; then
    LATEST_LONGTERM_SR_TAG=$(grep -oP 'sr[0-9]{8}' <<< "$LATEST_LONGTERM" || true)
    ZFS_FOR_LONGTERM=$(find_zfs_version_for_sr ZFS_LONGTERM_SR "$LATEST_LONGTERM_SR_TAG")
    log "Newer kernel-longterm available: $LATEST_LONGTERM (installed: ${INSTALLED_LONGTERM:-none})"
    [[ -n "$ZFS_FOR_LONGTERM" ]] && log "  Matching zfs-kmp-longterm: $ZFS_FOR_LONGTERM"
    if confirm "Do you want to install kernel-longterm + zfs-kmp-longterm version $LATEST_LONGTERM?"; then
        install_pkg kernel-longterm "$LATEST_LONGTERM"
        [[ -n "$ZFS_FOR_LONGTERM" ]] && install_pkg zfs-kmp-longterm "$ZFS_FOR_LONGTERM"
    else
        log "User skipped installation of kernel-longterm."
    fi
else
    log "Skipping kernel-longterm (no newer sr version than installed)."
fi

# ---------------------------------------------------------
# 4. Lock all versions from the latest and previous sr tag
# ---------------------------------------------------------

log ""
log "--- Step 4: Lock management ---"

extract_sr_tag() {
    local ver=$1
    if [[ "$ver" =~ (sr[0-9]{8}) ]]; then
        echo "${BASH_REMATCH[1]}"
    else
        echo ""
    fi
}

unique_sr_tags() {
    local -a versions=("$@")
    local -A seen=()
    local -a tags=()
    local tag
    for v in "${versions[@]}"; do
        tag=$(extract_sr_tag "$v")
        [[ -z "$tag" ]] && continue
        if [[ -z "${seen[$tag]:-}" ]]; then
            seen["$tag"]=1
            tags+=("$tag")
        fi
    done
    printf "%s\n" "${tags[@]}" | sort -V
}

lock_pkg() {
    local pkg=$1
    run zypper -n al "$pkg"
}

unlock_pkg() {
    local pkg=$1
    # Ignore errors if the lock doesn't exist
    run zypper -n rl "$pkg" 2>/dev/null || true
}

lock_by_sr_tags() {
    local -n versions=$1
    local pkg_kernel=$2
    local pkg_zfs=$3

    # Find all sr tags in these versions
    mapfile -t TAGS < <(unique_sr_tags "${versions[@]}")
    local count=${#TAGS[@]}
    if (( count == 0 )); then
        return
    fi

    local latest_tag="${TAGS[-1]}"
    local prev_tag=""
    if (( count > 1 )); then
        prev_tag="${TAGS[-2]}"
    fi

    log "  $pkg_kernel: latest sr tag: $latest_tag, previous: ${prev_tag:-none}"

    for v in "${versions[@]}"; do
        local tag
        tag=$(extract_sr_tag "$v")

        if [[ -z "$tag" ]]; then
            # No sr tag — remove any existing lock
            log "  Removing lock for ${pkg_kernel}-${v} (no sr tag)."
            unlock_pkg "${pkg_kernel}-${v}"
            unlock_pkg "${pkg_zfs}-${v}"
            continue
        fi

        if [[ "$tag" == "$latest_tag" || ( -n "$prev_tag" && "$tag" == "$prev_tag" ) ]]; then
            lock_pkg "${pkg_kernel}-${v}"
            lock_pkg "${pkg_zfs}-${v}"
        else
            log "  Removing lock for ${pkg_kernel}-${v} (sr tag $tag is older than the two latest)."
            unlock_pkg "${pkg_kernel}-${v}"
            unlock_pkg "${pkg_zfs}-${v}"
        fi
    done
}

if confirm "Do you want to update package locks (lock latest/previous sr, unlock older)?"; then
    lock_by_sr_tags MATCH_DEFAULT  "kernel-default"  "zfs-kmp-default"
    lock_by_sr_tags MATCH_LONGTERM "kernel-longterm" "zfs-kmp-longterm"
else
    log "User skipped lock management."
fi

# ---------------------------------------------------------
# 5. Run dup
# ---------------------------------------------------------

log ""
log "--- Step 5: System upgrade ---"
if confirm "Do you want to run zypper dup?"; then
    log "Running zypper dup..."
    run zypper -n dup
else
    log "User skipped zypper dup."
fi

log "=== DONE ==="

echo
echo "Finished. Log available at: $LOGFILE"
