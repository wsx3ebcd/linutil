#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

# Dell Precision 5820: GTX 1050 draws the desktop, RTX 3060 is for compute only.
# Writes the 5820-only GPU and boot fixes. Files live in ./dell-5820/.
#
#   RAHUL_5820_FORCE=1       run on a machine that is not a Precision 5820
#   RAHUL_5820_RENDER=<dir>  write every file it would install into <dir>
#                            (same absolute paths below it), change nothing
#   RAHUL_DRY_RUN=1          print the install commands, change nothing
#   RAHUL_DMI_DIR            default /sys/class/dmi/id (test override)
#   RAHUL_OS_RELEASE         default /etc/os-release (test override)
#   RAHUL_5820_PCI_LIST      file with `lspci -D` output (test override)
#
# Also installs the nvidia driver as this PC has it: rpmfusion free+nonfree,
# akmod-nvidia-580xx (last branch with Pascal/GTX 1050 and Ampere/RTX 3060)
# and its CUDA userspace, an akmods build, a versionlock on nvidia-modprobe and
# nvidia-persistenced, the nvidia suspend/resume/hibernate units and the
# nvidia-health-check timer (GPU temperature every 5 minutes).
#
# Not in this step: RustDesk (remote/rustdesk.sh), the LightDM theme
# (system-lightdm-theme.sh), selinux/iommu kernel args.

SRC="$(pwd)/dell-5820"
# shortcut: pinned to the 580xx branch; move it when rpmfusion adds a branch that still supports Pascal.
NV_BRANCH="${RAHUL_5820_NV_BRANCH:-580xx}"
NV_PKGS="akmod-nvidia-$NV_BRANCH xorg-x11-drv-nvidia-$NV_BRANCH-cuda"
NV_LOCKS="nvidia-modprobe nvidia-persistenced"
NV_UNITS="nvidia-suspend nvidia-resume nvidia-hibernate"
GRUB_DEF="${RAHUL_GRUB_DEFAULT:-/etc/default/grub}"
KCMD="${RAHUL_KERNEL_CMDLINE:-/etc/kernel/cmdline}"
VCONSOLE="${RAHUL_VCONSOLE:-/etc/vconsole.conf}"
KARGS="rd.driver.blacklist=nouveau,nova_core modprobe.blacklist=nouveau,nova_core video=DP-1:1920x1080@60"
STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP_DIR="/var/backups/rahul-dell-5820/$STAMP"

guard() {
    os="${RAHUL_OS_RELEASE:-/etc/os-release}"
    if ! grep -qx 'ID=fedora' "$os" 2>/dev/null; then
        printf "%b\n" "${RED}Fedora only. Stop.${RC}"
        exit 1
    fi
    product=$(cat "${RAHUL_DMI_DIR:-/sys/class/dmi/id}/product_name" 2>/dev/null || true)
    case "$product" in
        *"Precision 5820"*) ;;
        *)
            if [ "${RAHUL_5820_FORCE:-0}" = "1" ]; then
                printf "%b\n" "${YELLOW}Not a Precision 5820 ('${product:-unknown}'), RAHUL_5820_FORCE=1 so going on${RC}"
            else
                printf "%b\n" "${YELLOW}Not a Dell Precision 5820 ('${product:-unknown}'). Skipping. Set RAHUL_5820_FORCE=1 to override.${RC}"
                exit 1
            fi
            ;;
    esac
}

# Sets BDF_1050, BDF_3060 (0000:04:00.0), SLOT_*, XORG_BUSID_1050.
detectGpus() {
    if [ -n "${RAHUL_5820_PCI_LIST:-}" ]; then
        pci=$(cat "$RAHUL_5820_PCI_LIST")
    else
        command_exists lspci || {
            printf "%b\n" "${RED}lspci is missing (pciutils). Stop.${RC}"
            exit 1
        }
        pci=$(lspci -D)
    fi
    BDF_1050=$(printf '%s\n' "$pci" | grep -E 'VGA|3D' | grep 'GTX 1050' | head -n 1 | cut -d' ' -f1)
    BDF_3060=$(printf '%s\n' "$pci" | grep -E 'VGA|3D' | grep 'RTX 3060' | head -n 1 | cut -d' ' -f1)
    if [ -z "$BDF_1050" ]; then
        printf "%b\n" "${RED}No GTX 1050 found with lspci. Stop.${RC}"
        exit 1
    fi
    if [ -z "$BDF_3060" ]; then
        printf "%b\n" "${YELLOW}No RTX 3060 found; the LightDM wait covers the 1050 only${RC}"
        BDF_3060=0000:ff:00.0
    fi
    SLOT_1050=${BDF_1050#*:}
    SLOT_3060_UP=$(printf '%s' "${BDF_3060#*:}" | tr 'a-f' 'A-F')
    bus=${SLOT_1050%%:*}
    rest=${SLOT_1050#*:}
    XORG_BUSID_1050="PCI:$((0x$bus)):$((0x${rest%.*})):$((0x${rest#*.}))"
}

fillTemplate() {
    sed -e "s|@BDF_1050@|$BDF_1050|g" -e "s|@BDF_3060@|$BDF_3060|g" \
        -e "s|@SLOT_1050@|$SLOT_1050|g" -e "s|@SLOT_3060_UP@|$SLOT_3060_UP|g" \
        -e "s|@XORG_BUSID_1050@|$XORG_BUSID_1050|g" "$1"
}

# put TEMPLATE DST MODE: write DST under the render root.
put() {
    mkdir -p "$(dirname "$OUT$2")"
    case "$1" in
        *.in) fillTemplate "$SRC/$1" >"$OUT$2" ;;
        *) cp "$SRC/$1" "$OUT$2" ;;
    esac
    echo "$2 $3" >>"$OUT/.manifest"
}

# Add each word of ARGS to the quoted GRUB_CMDLINE_LINUX line when missing.
renderGrubDefault() {
    dst="$OUT$GRUB_DEF"
    mkdir -p "$(dirname "$dst")"
    cp "$GRUB_DEF" "$dst" 2>/dev/null || : >"$dst"
    for a in $KARGS; do
        grep "^GRUB_CMDLINE_LINUX=" "$dst" | grep -qF -- "$a" ||
            sed -i "s|^\(GRUB_CMDLINE_LINUX=\"[^\"]*\)\"|\1 $a\"|" "$dst"
    done
    setKey "$dst" GRUB_GFXMODE 1920x1080
    setKey "$dst" GRUB_GFXPAYLOAD_LINUX keep
    setKey "$dst" GRUB_TERMINAL_OUTPUT '"gfxterm"'
    echo "$GRUB_DEF 644" >>"$OUT/.manifest"
}

renderKernelCmdline() {
    [ -f "$KCMD" ] || return 0
    dst="$OUT$KCMD"
    mkdir -p "$(dirname "$dst")"
    cp "$KCMD" "$dst"
    for a in $KARGS; do
        grep -qF -- "$a" "$dst" || sed -i "1s|[[:space:]]*\$| $a|" "$dst"
    done
    echo "$KCMD 644" >>"$OUT/.manifest"
}

renderVconsole() {
    dst="$OUT$VCONSOLE"
    mkdir -p "$(dirname "$dst")"
    cp "$VCONSOLE" "$dst" 2>/dev/null || : >"$dst"
    setKey "$dst" FONT ter-v18b
    echo "$VCONSOLE 644" >>"$OUT/.manifest"
}

# setKey FILE KEY VALUE: replace the KEY= line or add one.
setKey() {
    if grep -q "^$2=" "$1"; then
        sed -i "s|^$2=.*|$2=$3|" "$1"
    else
        echo "$2=$3" >>"$1"
    fi
}

renderAll() {
    : >"$OUT/.manifest"
    put modprobe-nvidia-gsp.conf /etc/modprobe.d/nvidia-gsp.conf 644
    put modprobe-blacklist-nouveau.conf /etc/modprobe.d/blacklist-nouveau.conf 644
    put modules-load-nvidia.conf /etc/modules-load.d/50-dell-5820-nvidia.conf 644
    put xorg-10-nvidia-display.conf.in /etc/X11/xorg.conf.d/10-nvidia-display.conf 644
    put lightdm-50-xserver.conf /etc/lightdm/lightdm.conf.d/50-dell-5820-xserver.conf 644
    put lightdm-90-headless-display.conf /etc/lightdm/lightdm.conf.d/90-dell-5820-headless-display.conf 644
    put lightdm-headless-display.sh /etc/lightdm/headless-display.sh 755
    put lightdm-service-wait-gpu.conf.in /etc/systemd/system/lightdm.service.d/50-dell-5820-wait-gpu.conf 644
    put gpu-boot-check.in /usr/local/bin/gpu-boot-check 755
    put nvidia-health-check /usr/local/libexec/nvidia-health-check 755
    put nvidia-health-check.service /etc/systemd/system/nvidia-health-check.service 644
    put nvidia-health-check.timer /etc/systemd/system/nvidia-health-check.timer 644
    renderGrubDefault
    renderKernelCmdline
    renderVconsole
}

# 90-dwm-titus-display.conf is written by dwm-display-setup; only seed it.
SEED_ONLY=/etc/X11/xorg.conf.d/90-dwm-titus-display.conf

installOne() {
    dst="$1"
    mode="$2"
    new="$OUT$dst"
    if [ -e "$dst" ] && { cmp -s "$new" "$dst" || "$ESCALATION_TOOL" cmp -s "$new" "$dst" 2>/dev/null; }; then
        printf "%b\n" "${GREEN}$dst is already up to date${RC}"
        return 0
    fi
    if [ -e "$dst" ]; then
        rahulRun "$ESCALATION_TOOL" install -Dm600 "$dst" "$BACKUP_DIR$dst"
        echo "$ESCALATION_TOOL cp -a '$BACKUP_DIR$dst' '$dst'" >>"$UNDO"
    else
        echo "$ESCALATION_TOOL rm -f '$dst'" >>"$UNDO"
    fi
    CHANGED_ANY=1
    case "$dst" in "$GRUB_DEF" | "$KCMD") GRUB_CHANGED=1 ;; esac
    printf "%b\n" "${YELLOW}Installing $dst${RC}"
    rahulRun "$ESCALATION_TOOL" install -Dm"$mode" "$new" "$dst"
}

# Driver as installed on the 5820 (see header). Needs the UNDO file.
installDriver() {
    if ! command_exists rpm || ! command_exists "$PACKAGER"; then
        printf "%b\n" "${RED}No rpm/dnf. Stop.${RC}"
        exit 1
    fi
    rel=$(rpm -E %fedora)
    for flavor in free nonfree; do
        if rpm -q "rpmfusion-$flavor-release" >/dev/null 2>&1; then
            printf "%b\n" "${GREEN}rpmfusion-$flavor is already enabled${RC}"
        else
            printf "%b\n" "${YELLOW}Enabling rpmfusion-$flavor${RC}"
            rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y "https://mirrors.rpmfusion.org/$flavor/fedora/rpmfusion-$flavor-release-$rel.noarch.rpm"
            echo "$ESCALATION_TOOL $PACKAGER remove -y rpmfusion-$flavor-release" >>"$UNDO"
        fi
    done
    missing=""
    for pkg in $NV_PKGS; do
        rpm -q "$pkg" >/dev/null 2>&1 || missing="$missing $pkg"
    done
    if [ -n "$missing" ]; then
        printf "%b\n" "${YELLOW}Installing$missing${RC}"
        # shellcheck disable=SC2086
        rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y $missing
        CHANGED_ANY=1
        # shellcheck disable=SC2086
        echo "$ESCALATION_TOOL $PACKAGER remove -y $missing" >>"$UNDO"
    else
        printf "%b\n" "${GREEN}nvidia $NV_BRANCH driver packages are installed${RC}"
    fi
    # The akmod builds the module for the running and the newest installed kernel
    # (they differ after a kernel update and before the reboot). It needs
    # kernel-devel for each; the build can take a few minutes.
    newest=$(rpm -q kernel-core --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' 2>/dev/null | sort -V | tail -n 1)
    kernels=$(uname -r)
    [ -n "$newest" ] && [ "$newest" != "$(uname -r)" ] && kernels="$kernels $newest"
    for k in $kernels; do
        if rpm -q "kernel-devel-$k" >/dev/null 2>&1; then
            :
        else
            printf "%b\n" "${YELLOW}Installing kernel-devel-$k${RC}"
            rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y "kernel-devel-$k" ||
                printf "%b\n" "${YELLOW}kernel-devel-$k is not available; akmods builds it on the next boot${RC}"
        fi
        if isDryRun; then
            printf "%b\n" "${YELLOW}[dry-run] akmods --force --kernels $k if modinfo -k $k nvidia fails${RC}"
        elif modinfo -k "$k" nvidia >/dev/null 2>&1; then
            printf "%b\n" "${GREEN}nvidia module is built for $k${RC}"
        else
            printf "%b\n" "${YELLOW}Building the nvidia module for $k${RC}"
            "$ESCALATION_TOOL" akmods --force --kernels "$k" || true
            modinfo -k "$k" nvidia >/dev/null 2>&1 ||
                printf "%b\n" "${RED}modinfo -k $k nvidia still fails. Check /var/cache/akmods and wait for the build before reboot.${RC}"
        fi
    done
    # Keep nvidia-modprobe and nvidia-persistenced at the installed version: rpmfusion
    # ships them from a newer branch (620) than the 580xx driver; the lock stops an
    # update from changing them alone (dnf5 versionlock plugin).
    if ! "$PACKAGER" versionlock list >/dev/null 2>&1; then
        rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y dnf5-plugins
    fi
    locked=$("$PACKAGER" versionlock list 2>/dev/null || true)
    for pkg in $NV_LOCKS; do
        rpm -q "$pkg" >/dev/null 2>&1 || continue
        if printf '%s\n' "$locked" | grep -qx "Package name: $pkg"; then
            printf "%b\n" "${GREEN}$pkg is already version-locked${RC}"
        else
            rahulRun "$ESCALATION_TOOL" "$PACKAGER" versionlock add "$pkg"
            echo "$ESCALATION_TOOL $PACKAGER versionlock delete $pkg" >>"$UNDO"
        fi
    done
    for unit in $NV_UNITS; do
        if [ -e "/usr/lib/systemd/system/$unit.service" ] && ! systemctl is-enabled --quiet "$unit" 2>/dev/null; then
            rahulRun "$ESCALATION_TOOL" systemctl enable "$unit.service"
            echo "$ESCALATION_TOOL systemctl disable $unit.service" >>"$UNDO"
        fi
    done
}

applyAll() {
    UNDO="$OUT/undo.sh"
    printf '#!/bin/sh\n# Undo of hw-dell-5820.sh (%s)\n' "$STAMP" >"$UNDO"
    CHANGED_ANY=0
    GRUB_CHANGED=0
    installDriver
    while read -r dst mode; do
        installOne "$dst" "$mode"
    done <"$OUT/.manifest"

    # Seed the display timings only when no file exists (the tool owns it).
    if [ ! -e "$SEED_ONLY" ]; then
        printf "%b\n" "${YELLOW}Seeding $SEED_ONLY${RC}"
        rahulRun "$ESCALATION_TOOL" install -Dm644 "$SRC/xorg-90-dwm-titus-display.conf" "$SEED_ONLY"
        echo "$ESCALATION_TOOL rm -f '$SEED_ONLY'" >>"$UNDO"
        CHANGED_ANY=1
    else
        printf "%b\n" "${GREEN}$SEED_ONLY exists, left to dwm-display-setup${RC}"
    fi

    # Kernel arguments of the installed kernels (BLS entries).
    if command_exists grubby; then
        info=$("$ESCALATION_TOOL" grubby --info=ALL 2>/dev/null || grubby --info=ALL 2>/dev/null || true)
        [ -n "$info" ] || printf "%b\n" "${YELLOW}grubby gave no kernel list; kernel args are not checked${RC}"
        for a in $KARGS; do
            [ -n "$info" ] || break
            if ! printf '%s\n' "$info" | grep '^args' | grep -qF -- "$a"; then
                printf "%b\n" "${YELLOW}grubby: adding $a to all kernels${RC}"
                rahulRun "$ESCALATION_TOOL" grubby --update-kernel=ALL --args="$a"
                echo "$ESCALATION_TOOL grubby --update-kernel=ALL --remove-args='$a'" >>"$UNDO"
                CHANGED_ANY=1
            fi
        done
    fi
    if [ "$GRUB_CHANGED" = 1 ] && command_exists grub2-mkconfig; then
        cfg=$(readlink -f /etc/grub2-efi.cfg 2>/dev/null || readlink -f /etc/grub2.cfg)
        printf "%b\n" "${YELLOW}Rebuilding $cfg${RC}"
        rahulRun "$ESCALATION_TOOL" grub2-mkconfig -o "$cfg"
        echo "$ESCALATION_TOOL grub2-mkconfig -o '$cfg'" >>"$UNDO"
    fi
    if command_exists rpm && ! rpm -q terminus-fonts-console >/dev/null 2>&1; then
        rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y terminus-fonts-console
    fi
    if ! systemctl is-enabled --quiet nvidia-health-check.timer 2>/dev/null; then
        rahulRun "$ESCALATION_TOOL" systemctl enable nvidia-health-check.timer
        echo "$ESCALATION_TOOL systemctl disable nvidia-health-check.timer" >>"$UNDO"
        CHANGED_ANY=1
    fi
    modinfo nvidia >/dev/null 2>&1 || modinfo -k "$newest" nvidia >/dev/null 2>&1 ||
        printf "%b\n" "${YELLOW}The nvidia driver is not installed. Install it, then reboot.${RC}"
    [ "$CHANGED_ANY" = 1 ] || return 0
    rahulRun "$ESCALATION_TOOL" systemctl daemon-reload
    echo "$ESCALATION_TOOL systemctl daemon-reload" >>"$UNDO"
    if ! isDryRun; then
        "$ESCALATION_TOOL" install -Dm700 "$UNDO" "$BACKUP_DIR/undo.sh"
        printf "%b\n" "${CYAN}Backups: $BACKUP_DIR${RC}"
        printf "%b\n" "${CYAN}Undo: sh $BACKUP_DIR/undo.sh   (then reboot)${RC}"
    else
        printf "%b\n" "${CYAN}Undo commands would be:${RC}"
        cat "$UNDO"
    fi
    printf "%b\n" "${CYAN}Reboot to use the new kernel arguments and GPU layout.${RC}"
}

if [ -n "${RAHUL_5820_RENDER:-}" ]; then
    guard
    detectGpus
    OUT="$RAHUL_5820_RENDER"
    mkdir -p "$OUT"
    renderAll
    printf "%b\n" "${GREEN}Rendered into $OUT${RC}"
    exit 0
fi

checkEnv --no-aur
guard
detectGpus
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
renderAll
applyAll
