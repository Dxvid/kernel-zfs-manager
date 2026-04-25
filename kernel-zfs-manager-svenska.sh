#!/usr/bin/env bash
set -euo pipefail

# This script is intended to run on OpenSUSE SlowRoll which uses service releases
# in the format sr plus a date. Example: sr20260402

LOGFILE="/var/log/kernel-zfs-manager.log"
DRYRUN=false

if [[ "${1:-}" == "--dry-run" ]]; then
    DRYRUN=true
    echo "[DRY-RUN] Ingen installation eller ändring kommer utföras."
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
    read -rp "$msg [j/N]: " svar
    [[ "$svar" =~ ^[jJyY]$ ]]
}

run() {
    if $DRYRUN; then
        log "[DRY-RUN] $*"
    else
        log "[RUN] $*"
        "$@"
    fi
}

log "=== Startar kernel-zfs-manager ==="

# ---------------------------------------------------------
# 1. Hämta tillgängliga sr-versioner
# ---------------------------------------------------------

log "Hämtar tillgängliga kernel- och ZFS-versioner..."

mapfile -t KERNEL_DEFAULT_SR < <(zypper se -s kernel-default   2>/dev/null | awk -F'|' '/kernel-default/   && /sr[0-9]+/ {gsub(/^ +| +$/,"",$4); print $4}' | sort -Vu || true)
mapfile -t KERNEL_LONGTERM_SR < <(zypper se -s kernel-longterm 2>/dev/null | awk -F'|' '/kernel-longterm/ && /sr[0-9]+/ {gsub(/^ +| +$/,"",$4); print $4}' | sort -Vu || true)
mapfile -t ZFS_DEFAULT_SR    < <(zypper se -s zfs-kmp-default  2>/dev/null | awk -F'|' '/zfs-kmp-default/  && /sr[0-9]+/ {gsub(/^ +| +$/,"",$4); print $4}' | sort -Vu || true)
mapfile -t ZFS_LONGTERM_SR   < <(zypper se -s zfs-kmp-longterm 2>/dev/null | awk -F'|' '/zfs-kmp-longterm/ && /sr[0-9]+/ {gsub(/^ +| +$/,"",$4); print $4}' | sort -Vu || true)

# Filtrera till bara de två senaste sr-taggarna per paket
filter_two_latest_sr() {
    local -a versions=("$@")
    if (( ${#versions[@]} == 0 )); then
        return
    fi
    # Extrahera unika sr-taggar, sorterade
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

log "Versioner från de två senaste sr-taggarna:"
log "  kernel-default:  ${KERNEL_DEFAULT_SR[*]:-(inga)}"
log "  kernel-longterm: ${KERNEL_LONGTERM_SR[*]:-(inga)}"
log "  zfs-kmp-default: ${ZFS_DEFAULT_SR[*]:-(inga sr-version hittades)}"
log "  zfs-kmp-longterm: ${ZFS_LONGTERM_SR[*]:-(inga)}"

match_versions() {
    local -n kernels=$1
    local -n zfss=$2
    local -a matches=()

    if (( ${#kernels[@]} == 0 || ${#zfss[@]} == 0 )); then
        return
    fi

    # Samla unika sr-taggar från zfs-paketen
    local -A zfs_tags=()
    for z in "${zfss[@]}"; do
        local zt
        zt=$(grep -oP 'sr[0-9]{8}' <<< "$z" || true)
        [[ -n "$zt" ]] && zfs_tags["$zt"]=1
    done

    # Matcha kernel-versioner vars sr-tagg finns bland zfs sr-taggarna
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
    log "OBS: zfs-kmp-default har inga sr-versioner i repot just nu."
    log "      Kernel-default kan installeras utan matchande ZFS."
fi
if (( ${#ZFS_LONGTERM_SR[@]} == 0 )); then
    log "OBS: zfs-kmp-longterm har inga sr-versioner i repot just nu."
fi
log ""
log "Matchande sr-versioner (kernel + zfs finns för samma sr-tagg):"
log "  Default:  ${MATCH_DEFAULT[*]:-(inga)}"
log "  Longterm: ${MATCH_LONGTERM[*]:-(inga)}"
log ""
log "Senaste matchande version:"
log "  Default:  ${LATEST_DEFAULT:-ingen}"
log "  Longterm: ${LATEST_LONGTERM:-ingen}"
log "Föregående matchande version:"
log "  Default:  ${PREV_DEFAULT:-ingen}"
log "  Longterm: ${PREV_LONGTERM:-ingen}"

if [[ -z "$LATEST_DEFAULT" && -z "$LATEST_LONGTERM" ]]; then
    log "Inga matchande sr-versioner hittades."
    log "Detta kan bero på att ZFS-paket saknar sr-taggar i repot."
    log "Avbryter."
    exit 1
fi

# ---------------------------------------------------------
# 2. Kontrollera installerade versioner
# ---------------------------------------------------------

installed_version() {
    rpm -q "$1" --qf "%{VERSION}-%{RELEASE}" 2>/dev/null || echo ""
}

INSTALLED_DEFAULT=$(installed_version kernel-default)
INSTALLED_LONGTERM=$(installed_version kernel-longterm)

log "Installerade versioner:"
log "  kernel-default:  ${INSTALLED_DEFAULT:-ingen}"
log "  kernel-longterm: ${INSTALLED_LONGTERM:-ingen}"

version_newer() {
    [[ "$(printf "%s\n%s" "$1" "$2" | sort -V | tail -n1)" == "$1" ]] && [[ "$1" != "$2" ]]
}

# ---------------------------------------------------------
# 3. Installera endast om nyare version finns
# ---------------------------------------------------------

install_pkg() {
    local pkg=$1
    local ver=$2
    run zypper -n in "$pkg=$ver"
}

# Hitta senaste zfs-version som matchar en given sr-tagg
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
log "--- Steg 3: Installationskontroll ---"

if [[ -n "$LATEST_DEFAULT" ]] && version_newer "$LATEST_DEFAULT" "$INSTALLED_DEFAULT"; then
    LATEST_DEFAULT_SR_TAG=$(grep -oP 'sr[0-9]{8}' <<< "$LATEST_DEFAULT" || true)
    ZFS_FOR_DEFAULT=$(find_zfs_version_for_sr ZFS_DEFAULT_SR "$LATEST_DEFAULT_SR_TAG")
    log "Nyare kernel-default tillgänglig: $LATEST_DEFAULT (installerad: ${INSTALLED_DEFAULT:-ingen})"
    [[ -n "$ZFS_FOR_DEFAULT" ]] && log "  Matchande zfs-kmp-default: $ZFS_FOR_DEFAULT"
    if confirm "Vill du installera kernel-default + zfs-kmp-default version $LATEST_DEFAULT?"; then
        install_pkg kernel-default "$LATEST_DEFAULT"
        [[ -n "$ZFS_FOR_DEFAULT" ]] && install_pkg zfs-kmp-default "$ZFS_FOR_DEFAULT"
    else
        log "Användaren hoppade över installation av kernel-default."
    fi
else
    log "Hoppar över kernel-default (ingen nyare sr-version än installerad)."
fi

if [[ -n "$LATEST_LONGTERM" ]] && version_newer "$LATEST_LONGTERM" "$INSTALLED_LONGTERM"; then
    LATEST_LONGTERM_SR_TAG=$(grep -oP 'sr[0-9]{8}' <<< "$LATEST_LONGTERM" || true)
    ZFS_FOR_LONGTERM=$(find_zfs_version_for_sr ZFS_LONGTERM_SR "$LATEST_LONGTERM_SR_TAG")
    log "Nyare kernel-longterm tillgänglig: $LATEST_LONGTERM (installerad: ${INSTALLED_LONGTERM:-ingen})"
    [[ -n "$ZFS_FOR_LONGTERM" ]] && log "  Matchande zfs-kmp-longterm: $ZFS_FOR_LONGTERM"
    if confirm "Vill du installera kernel-longterm + zfs-kmp-longterm version $LATEST_LONGTERM?"; then
        install_pkg kernel-longterm "$LATEST_LONGTERM"
        [[ -n "$ZFS_FOR_LONGTERM" ]] && install_pkg zfs-kmp-longterm "$ZFS_FOR_LONGTERM"
    else
        log "Användaren hoppade över installation av kernel-longterm."
    fi
else
    log "Hoppar över kernel-longterm (ingen nyare sr-version än installerad)."
fi

# ---------------------------------------------------------
# 4. Lås alla versioner från senaste och föregående sr-tag
# ---------------------------------------------------------

log ""
log "--- Steg 4: Låshantering ---"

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
    # Ignorera fel om låset inte finns
    run zypper -n rl "$pkg" 2>/dev/null || true
}

lock_by_sr_tags() {
    local -n versions=$1
    local pkg_kernel=$2
    local pkg_zfs=$3

    # Hitta alla sr-taggar i dessa versioner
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

    log "  $pkg_kernel: senaste sr-tag: $latest_tag, föregående: ${prev_tag:-ingen}"

    for v in "${versions[@]}"; do
        local tag
        tag=$(extract_sr_tag "$v")

        if [[ -z "$tag" ]]; then
            # Ingen sr-tagg — ta bort eventuellt lås
            log "  Tar bort lås för ${pkg_kernel}-${v} (ingen sr-tagg)."
            unlock_pkg "${pkg_kernel}-${v}"
            unlock_pkg "${pkg_zfs}-${v}"
            continue
        fi

        if [[ "$tag" == "$latest_tag" || ( -n "$prev_tag" && "$tag" == "$prev_tag" ) ]]; then
            lock_pkg "${pkg_kernel}-${v}"
            lock_pkg "${pkg_zfs}-${v}"
        else
            log "  Tar bort lås för ${pkg_kernel}-${v} (sr-tag $tag är äldre än två senaste)."
            unlock_pkg "${pkg_kernel}-${v}"
            unlock_pkg "${pkg_zfs}-${v}"
        fi
    done
}

if confirm "Vill du uppdatera paketlås (lås senaste/föregående sr, lås upp äldre)?"; then
    lock_by_sr_tags MATCH_DEFAULT  "kernel-default"  "zfs-kmp-default"
    lock_by_sr_tags MATCH_LONGTERM "kernel-longterm" "zfs-kmp-longterm"
else
    log "Användaren hoppade över låshantering."
fi

# ---------------------------------------------------------
# 5. Kör dup
# ---------------------------------------------------------

log ""
log "--- Steg 5: Systemuppgradering ---"
if confirm "Vill du köra zypper dup?"; then
    log "Kör zypper dup..."
    run zypper -n dup
else
    log "Användaren hoppade över zypper dup."
fi

log "=== KLART ==="

echo
echo "Färdigt. Logg finns i: $LOGFILE"
