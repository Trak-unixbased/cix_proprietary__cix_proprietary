#!/usr/bin/env bash
# =============================================================================
# build-debs.sh — construit les paquets .deb des composants propriétaires CIX
# (SoC CIX P1 / CD8180 : Orange Pi 6 Plus, Radxa Orion O6...) pour
# Ubuntu 26.04 LTS arm64 à partir de l'arborescence du dépôt.
#
# Le dépôt ne contient aucun code source compilable : uniquement des binaires
# AArch64 précompilés par CIX/Arm. « Construire » consiste donc à :
#   1. préparer (stager) chaque paquet à partir de cix_proprietary-debs/ et
#      cix_module_fw/ en corrigeant l'emplacement des fichiers (usr fusionné,
#      unités systemd sous /usr/lib, pas de binaire sous /etc...) ;
#   2. normaliser les permissions (Debian Policy) ;
#   3. calculer les dépendances à partir des en-têtes ELF (DT_NEEDED,
#      versions GLIBC/GLIBCXX) ;
#   4. générer DEBIAN/{control,md5sums,conffiles,scripts} puis dpkg-deb.
#
# Fonctionne sur un hôte arm64 ou x86_64 (aucune exécution des binaires
# cibles). Prérequis : bash >= 4, dpkg-deb, readelf (binutils), python3.
#
# Usage : packaging/build-debs.sh [options]
#   -o, --out DIR               répertoire de sortie   (défaut : build/debs)
#   -V, --version VER           version Debian         (défaut : déduite du
#                                                        dernier commit amont)
#   -p, --packages a,b          ne construire que ces paquets
#   -c, --compress ALGO         zstd | xz | gzip | none (défaut : zstd)
#       --with-legacy-module-fw inclure firmwares BT/Wi-Fi/AMDGPU (cf. README)
#       --keep-isp-rpath        conserver le RPATH de build CIX d'isp_app et
#                               params_parser (retiré par défaut avec patchelf,
#                               voir stage_cix-isp-umd)
#       --lintian               lancer lintian sur les paquets produits
#   -h, --help
#
# Variables : DEB_MAINTAINER, DEB_REVISION (défaut 1), SOURCE_DATE_EPOCH.
# =============================================================================
set -euo pipefail
shopt -s nullglob

# --- Chemins -----------------------------------------------------------------
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
SRC=$REPO_ROOT/cix_proprietary-debs
MODFW=$REPO_ROOT/cix_module_fw
META=$SCRIPT_DIR/debian
EXTRA=$SCRIPT_DIR/files
LIB=$SCRIPT_DIR/lib
MULTIARCH_LIBDIR=usr/lib/aarch64-linux-gnu

ALL_PACKAGES=(cix-gpu-umd cix-gpu-tools cix-vpu-umd cix-audio-dsp
              cix-noe-umd cix-isp-umd cix-module-firmware cix-proprietary)

# --- Options -----------------------------------------------------------------
OUT_DIR=$REPO_ROOT/build/debs
VERSION=""
ONLY=""
COMPRESS=zstd
WITH_LEGACY_FW=0
STRIP_ISP_RPATH=1
RUN_LINTIAN=0
DEB_MAINTAINER=${DEB_MAINTAINER:-"Trak-unixbased <Trak-unixbased@users.noreply.github.com>"}
DEB_REVISION=${DEB_REVISION:-1}

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mAVERTISSEMENT:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERREUR:\033[0m %s\n' "$*" >&2; exit 1; }
usage() { sed -n '2,36p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        -o|--out)       OUT_DIR=${2:?}; shift 2 ;;
        -V|--version)   VERSION=${2:?}; shift 2 ;;
        -p|--packages)  ONLY=${2:?}; shift 2 ;;
        -c|--compress)  COMPRESS=${2:?}; shift 2 ;;
        --with-legacy-module-fw) WITH_LEGACY_FW=1; shift ;;
        --keep-isp-rpath)        STRIP_ISP_RPATH=0; shift ;;
        --lintian)               RUN_LINTIAN=1; shift ;;
        -h|--help)      usage; exit 0 ;;
        *)              usage >&2; die "option inconnue : $1" ;;
    esac
done

case "$COMPRESS" in zstd|xz|gzip|none) ;; *) die "compression invalide : $COMPRESS" ;; esac

# --- Prérequis ---------------------------------------------------------------
check_prereqs() {
    local t missing=()
    for t in dpkg-deb readelf python3 md5sum find sort du; do
        command -v "$t" >/dev/null 2>&1 || missing+=("$t")
    done
    [ "${BASH_VERSINFO[0]}" -ge 4 ] || die "bash >= 4 requis"
    [ ${#missing[@]} -eq 0 ] || die "outils manquants : ${missing[*]} (apt install dpkg-dev binutils python3)"
    [ -d "$SRC" ]   || die "arborescence absente : $SRC"
    [ -d "$MODFW" ] || die "arborescence absente : $MODFW"
    if [ "$STRIP_ISP_RPATH" -eq 1 ] && ! command -v patchelf >/dev/null 2>&1; then
        warn "patchelf absent : RPATH de build CIX conservé dans isp_app (apt install patchelf)"
        STRIP_ISP_RPATH=0
    fi
    command -v gzip >/dev/null 2>&1 || die "gzip requis"

    # dpkg-deb >= 1.19.0 : --root-owner-group évite fakeroot.
    dpkg-deb --help 2>/dev/null | grep -q -- '--root-owner-group' \
        || die "dpkg-deb trop ancien (--root-owner-group requis, dpkg >= 1.19)"
}

# --- Version -----------------------------------------------------------------
# « CIX P1 2026Q2 RC4 RELEASE » -> 2026.2~rc4 ; « CIX P1 2025Q4 RELEASE » ->
# 2025.4. Le tilde garantit que 2026.2~rc4 < 2026.2 (version finale).
detect_version() {
    local subject y q rc
    if [ -n "$VERSION" ]; then
        return
    fi
    subject=$(git -C "$REPO_ROOT" log -1 --format=%s -- cix_proprietary-debs 2>/dev/null || true)
    if [[ "$subject" =~ ([0-9]{4})Q([1-4])([[:space:]]+RC([0-9]+))? ]]; then
        y=${BASH_REMATCH[1]}; q=${BASH_REMATCH[2]}; rc=${BASH_REMATCH[4]}
        VERSION="$y.$q${rc:+~rc$rc}-$DEB_REVISION"
    else
        VERSION="0.0~git$(date -u +%Y%m%d)-$DEB_REVISION"
        warn "version amont non reconnue (« $subject ») : $VERSION"
    fi
    [[ "$VERSION" =~ ^[0-9][A-Za-z0-9.+~:-]*$ ]] || die "version Debian invalide : $VERSION"
}

# --- Outils de staging -------------------------------------------------------
STAGE_ROOT=""
stage_dir() { echo "$STAGE_ROOT/$1"; }

# put SOURCE DESTINATION_RELATIVE : copie en préservant les liens symboliques.
put() {
    local src=$1 dst=$2
    [ -e "$src" ] || [ -L "$src" ] || die "fichier source absent : $src"
    mkdir -p "$(dirname "$dst")"
    cp -a "$src" "$dst"
}

# Copie le contenu d'un répertoire (y compris fichiers cachés).
put_tree() {
    local src=$1 dst=$2
    [ -d "$src" ] || die "répertoire source absent : $src"
    mkdir -p "$dst"
    cp -a "$src"/. "$dst"/
}

install_doc() {
    local pkg=$1 d copyright
    d=$(stage_dir "$pkg")/usr/share/doc/$pkg
    mkdir -p "$d"
    case "$pkg" in
        cix-gpu-umd|cix-gpu-tools) copyright=$SRC/cix-gpu-umd/usr/share/doc/cix-gpu-umd/copyright ;;
        cix-audio-dsp)             copyright=$SRC/cix-audio-dsp/usr/share/doc/cix-audio-dsp/copyright ;;
        *)                         copyright="" ;;
    esac
    if [ -n "$copyright" ]; then
        install -m 0644 "$copyright" "$d/copyright"
    else
        cat > "$d/copyright" <<EOF
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: $pkg
Source: https://github.com/Trak-unixbased/cix_proprietary__cix_proprietary

Files: *
Copyright: 2024-2026 Cix Technology Group Co., Ltd.
License: proprietary
 Logiciel et firmwares propriétaires distribués par Cix Technology Group.
 Aucun texte de licence n'accompagne ces fichiers dans le dépôt amont ;
 leur redistribution est soumise aux conditions fixées par CIX.
EOF
        chmod 0644 "$d/copyright"
    fi
    if [ -f "$META/$pkg/README.Debian" ]; then
        install -m 0644 "$META/$pkg/README.Debian" "$d/README.Debian"
    fi
    # changelog.Debian.gz (obligatoire, paquet non natif) généré à partir de
    # packaging/debian/changelog.in ; gzip -n : sortie reproductible.
    sed -e "s|@PACKAGE@|$pkg|g" -e "s|@VERSION@|$VERSION|g" \
        -e "s|@MAINTAINER@|$DEB_MAINTAINER|g" \
        -e "s|@DATE@|$(LC_ALL=C date -u -R -d "@$SOURCE_DATE_EPOCH")|g" \
        "$META/changelog.in" | gzip -9n > "$d/changelog.Debian.gz"
    chmod 0644 "$d/changelog.Debian.gz"
    # Surcharges lintian justifiées (propriétés des binaires fournis).
    if [ -f "$META/$pkg/lintian-overrides" ]; then
        install -D -m 0644 "$META/$pkg/lintian-overrides" \
            "$(stage_dir "$pkg")/usr/share/lintian/overrides/$pkg"
    fi
}

# --- Staging par paquet ------------------------------------------------------
stage_cix-gpu-umd() {
    local s g=$SRC/cix-gpu-umd libdir=opt/cixgpu-pro/lib/aarch64-linux-gnu
    s=$(stage_dir cix-gpu-umd)
    put_tree "$g/$libdir" "$s/$libdir"
    # Couche WSI : binaire déplacé hors de /etc (FHS) à côté de libmali ;
    # le manifeste référence désormais ce chemin absolu.
    put "$g/etc/vulkan/implicit_layer.d/libVkLayer_window_system_integration.so" \
        "$s/$libdir/libVkLayer_window_system_integration.so"
    put "$g/usr/lib/firmware/mali_csffw.bin" "$s/usr/lib/firmware/mali_csffw.bin"
    put "$g/usr/bin/graphics-switch.sh" "$s/usr/bin/graphics-switch.sh"
    put "$g/etc/systemd/system/graphics-switch.service" \
        "$s/usr/lib/systemd/system/graphics-switch.service"
    put "$g/lib/udev/rules.d/99-cma-device.rules" \
        "$s/usr/lib/udev/rules.d/99-cma-device.rules"
    # Manifestes de référence ; activés par graphics-switch.sh via liens /etc.
    put "$g/etc/vulkan/icd.d/mali.json" "$s/usr/share/cix/gpu/vulkan/icd.d/mali.json"
    put "$g/etc/vulkan/implicit_layer.d/VkLayer_window_system_integration.json" \
        "$s/usr/share/cix/gpu/vulkan/implicit_layer.d/VkLayer_window_system_integration.json"
    put "$g/opt/cixgpu-compat/share/glvnd/egl_vendor.d/40_cix.json" \
        "$s/usr/share/cix/gpu/glvnd/egl_vendor.d/40_cix.json"
    # Emplacement attendu par cix-libglvnd (préfixe /opt/cixgpu-compat).
    put "$g/opt/cixgpu-compat/share/glvnd/egl_vendor.d/40_cix.json" \
        "$s/opt/cixgpu-compat/share/glvnd/egl_vendor.d/40_cix.json"
    put_tree "$EXTRA/cix-gpu-umd" "$s"
    mkdir -p "$s/usr/share/man/man8"
    gzip -9n < "$META/cix-gpu-umd/graphics-switch.sh.8" > "$s/usr/share/man/man8/graphics-switch.sh.8.gz"
    # Volontairement NON repris : etc/ld.so.conf.d/00-cixgpu-pro.conf (géré par
    # graphics-switch.sh, il n'est plus un conffile dpkg).
    install_doc cix-gpu-umd
}

stage_cix-gpu-tools() {
    local s g=$SRC/cix-gpu-umd f name
    s=$(stage_dir cix-gpu-tools)
    for name in mali_clcc malisc gpu_utilization_clock_tracing; do
        put "$g/usr/bin/$name" "$s/usr/bin/$name"
    done
    mkdir -p "$s/usr/share/cix/bin"
    for f in "$g"/usr/share/cix/bin/* "$g"/usr/share/cix/bin/.[!.]*; do
        name=$(basename "$f")
        case "$name" in
            # Binaire x86-64 (machine hôte de développement) : inutilisable
            # sur la carte et interdit dans un paquet arm64.
            malisc_host) warn "exclu : $name (binaire x86-64)"; continue ;;
            # Module noyau compilé pour le noyau CIX 6.6 : « invalid module
            # format » sur un noyau 7.x (vermagic différent).
            *.ko) warn "exclu : $name (module compilé pour un autre noyau)"; continue ;;
        esac
        put "$f" "$s/usr/share/cix/bin/$name"
    done
    install_doc cix-gpu-tools
}

stage_cix-vpu-umd() {
    local s
    s=$(stage_dir cix-vpu-umd)
    put_tree "$SRC/cix-vpu-umd/usr/lib/firmware" "$s/usr/lib/firmware"
    install_doc cix-vpu-umd
}

stage_cix-audio-dsp() {
    local s
    s=$(stage_dir cix-audio-dsp)
    put_tree "$SRC/cix-audio-dsp/usr/lib/firmware" "$s/usr/lib/firmware"
    put_tree "$SRC/cix-audio-dsp/usr/share/cix" "$s/usr/share/cix"
    # libdsp_wrap.so dans le répertoire multiarch (trouvée sans modifier le
    # chemin du chargeur) ; lien relatif de compatibilité à l'emplacement amont.
    mkdir -p "$s/$MULTIARCH_LIBDIR"
    mv "$s/usr/share/cix/lib/libdsp_wrap.so" "$s/$MULTIARCH_LIBDIR/libdsp_wrap.so"
    ln -s "../../../lib/aarch64-linux-gnu/libdsp_wrap.so" "$s/usr/share/cix/lib/libdsp_wrap.so"
    install_doc cix-audio-dsp
}

stage_cix-noe-umd() {
    local s n=$SRC/cix-noe-umd lib=usr/share/cix/lib l
    s=$(stage_dir cix-noe-umd)
    # Amont : trois COPIES identiques (1,9 Mo chacune) au lieu de liens.
    # Bibliothèque placée dans le répertoire multiarch standard : plus besoin
    # d'ajouter /usr/share/cix/lib au chemin global du chargeur.
    put "$n/$lib/libnoe.so.3.1.0" "$s/$MULTIARCH_LIBDIR/libnoe.so.3.1.0"
    ln -s libnoe.so.3.1.0 "$s/$MULTIARCH_LIBDIR/libnoe.so.3"
    # SONAME amont = « libnoe.so » : ce lien est requis À L'EXÉCUTION (et non
    # seulement pour le développement), d'où sa présence dans ce paquet.
    ln -s libnoe.so.3.1.0 "$s/$MULTIARCH_LIBDIR/libnoe.so"
    # Liens relatifs de compatibilité vers l'emplacement amont.
    mkdir -p "$s/$lib"
    for l in libnoe.so libnoe.so.3 libnoe.so.3.1.0; do
        ln -s "../../../lib/aarch64-linux-gnu/$l" "$s/$lib/$l"
    done
    put_tree "$n/usr/share/cix/include" "$s/usr/share/cix/include"
    put_tree "$n/usr/share/cix/pypi" "$s/usr/share/cix/pypi"
    put_tree "$n/usr/lib/aarch64-linux-gnu/pkgconfig" "$s/usr/lib/aarch64-linux-gnu/pkgconfig"
    # libnoe.a exclue : archive incomplète (voir README.Debian).
    install_doc cix-noe-umd
}

stage_cix-isp-umd() {
    local s i=$SRC/cix-isp-umd
    s=$(stage_dir cix-isp-umd)
    put_tree "$i/usr/share/cix" "$s/usr/share/cix"
    put "$i/etc/systemd/system/isp-daemon.service" \
        "$s/usr/lib/systemd/system/isp-daemon.service"
    if [ "$STRIP_ISP_RPATH" -eq 1 ]; then
        # RPATH amont : /data/devops/jenkins/... (machine de build CIX). Le
        # chargeur y cherche libdrm_cix.so.1 AVANT les chemins système : sur un
        # système où /data existe et appartient à un utilisateur (partition de
        # données), celui-ci pourrait y déposer une bibliothèque exécutée en
        # root par isp-daemon (élévation de privilèges). Retrait = seule
        # modification apportée à un binaire fourni ; --keep-isp-rpath l'évite.
        local b
        for b in isp_app params_parser; do
            patchelf --remove-rpath "$s/usr/share/cix/bin/$b"
            log "RPATH retiré : $b"
        done
    fi
    install_doc cix-isp-umd
}

stage_cix-module-firmware() {
    local s f
    s=$(stage_dir cix-module-firmware)
    mkdir -p "$s/usr/lib/firmware" "$s/usr/share/cix/firmware/lt7911"
    for f in "$MODFW"/sfh_fw/*; do
        put "$f" "$s/usr/lib/firmware/$(basename "$f")"
    done
    put_tree "$MODFW/sensor/lt7911" "$s/usr/share/cix/firmware/lt7911"
    if [ "$WITH_LEGACY_FW" -eq 1 ]; then
        warn "firmwares BT/Wi-Fi/AMDGPU amont inclus (--with-legacy-module-fw)"
        put_tree "$MODFW/bt_fw"   "$s/usr/lib/firmware"
        put_tree "$MODFW/wlan_fw" "$s/usr/lib/firmware"
        put_tree "$MODFW/amdgpu_fw" "$s/usr/lib/firmware"
    fi
    install_doc cix-module-firmware
}

stage_cix-proprietary() {
    install_doc cix-proprietary
}

# --- Génération des métadonnées ---------------------------------------------
# Remplace @VERSION@ / @CONFFILES@ dans un script mainteneur.
render_script() {
    local src=$1 dst=$2 pkg=$3 conff=""
    if [ -f "$META/$pkg/maintscript-conffiles" ]; then
        conff=$(grep -v '^\s*#' "$META/$pkg/maintscript-conffiles" | grep -v '^\s*$' | tr '\n' ' ')
    fi
    sed -e "s|@VERSION@|$VERSION|g" -e "s|@CONFFILES@|${conff% }|g" "$src" > "$dst"
    chmod 0755 "$dst"
}

# Fusionne « Depends: statiques, @SHLIBS@ » avec les dépendances calculées.
render_control() {
    local pkg=$1 shlibs=$2 s size line
    s=$(stage_dir "$pkg")
    size=$(du -sk --apparent-size "$s" --exclude=DEBIAN | cut -f1)
    {
        while IFS= read -r line; do
            case "$line" in
                Depends:*)
                    line=${line//@SHLIBS@/$shlibs}
                    # Nettoyage des séparateurs si la liste calculée est vide.
                    line=$(echo "$line" | sed -e 's/, *,/,/g' -e 's/: *, */: /' -e 's/, *$//')
                    [ "$line" = "Depends:" ] && continue
                    ;;
            esac
            line=${line//@VERSION@/$VERSION}
            if [[ "$line" == Package:* ]]; then
                echo "$line"
                echo "Version: $VERSION"
                echo "Maintainer: $DEB_MAINTAINER"
                echo "Installed-Size: $size"
                echo "Homepage: https://github.com/Trak-unixbased/cix_proprietary__cix_proprietary"
                continue
            fi
            echo "$line"
        done < "$META/$pkg/control"
    } > "$s/DEBIAN/control"
}

finalize_pkg() {
    local pkg=$1 shlibs=$2 s script
    s=$(stage_dir "$pkg")
    mkdir -p "$s/DEBIAN"
    render_control "$pkg" "$shlibs"
    for script in preinst postinst prerm postrm; do
        [ -f "$META/$pkg/$script" ] && render_script "$META/$pkg/$script" "$s/DEBIAN/$script" "$pkg"
    done
    [ -f "$META/$pkg/triggers" ] && install -m 0644 "$META/$pkg/triggers" "$s/DEBIAN/triggers"
    # conffiles : tout fichier régulier livré sous /etc.
    if [ -d "$s/etc" ]; then
        (cd "$s" && find etc -type f | sort | sed 's|^|/|') > "$s/DEBIAN/conffiles"
        [ -s "$s/DEBIAN/conffiles" ] || rm -f "$s/DEBIAN/conffiles"
    fi
    # md5sums (vérification par debsums / dpkg --verify).
    (cd "$s" && find . -path ./DEBIAN -prune -o -type f -print0 | sort -z \
        | xargs -0r md5sum | sed 's|  \./|  |') > "$s/DEBIAN/md5sums"
    [ -s "$s/DEBIAN/md5sums" ] || rm -f "$s/DEBIAN/md5sums"
    chmod 0644 "$s"/DEBIAN/control "$s"/DEBIAN/md5sums 2>/dev/null || true
    if [ -f "$s/DEBIAN/conffiles" ]; then chmod 0644 "$s/DEBIAN/conffiles"; fi
}

build_pkg() {
    local pkg=$1 s arch out
    s=$(stage_dir "$pkg")
    arch=$(sed -n 's/^Architecture: //p' "$s/DEBIAN/control")
    out="$OUT_DIR/${pkg}_${VERSION}_${arch}.deb"
    local zopt=()
    case "$COMPRESS" in
        zstd) zopt=(-Zzstd -z19) ;;
        xz)   zopt=(-Zxz -z6) ;;
        gzip) zopt=(-Zgzip -z9) ;;
        none) zopt=(-Znone) ;;
    esac
    # --root-owner-group : fichiers root:root sans fakeroot.
    # SOURCE_DATE_EPOCH : horodatages reproductibles.
    dpkg-deb --root-owner-group "${zopt[@]}" --build "$s" "$out" >/dev/null
    log "paquet : $(basename "$out") ($(du -h "$out" | cut -f1))"
}

# --- Programme principal -----------------------------------------------------
main() {
    check_prereqs
    detect_version
    export SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-$(git -C "$REPO_ROOT" log -1 --format=%ct 2>/dev/null || date +%s)}

    local packages=("${ALL_PACKAGES[@]}") p
    if [ -n "$ONLY" ]; then
        IFS=, read -r -a packages <<< "$ONLY"
        for p in "${packages[@]}"; do
            [[ " ${ALL_PACKAGES[*]} " == *" $p "* ]] || die "paquet inconnu : $p"
        done
    fi

    STAGE_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/cix-debs.XXXXXX")
    trap 'rm -rf "$STAGE_ROOT"' EXIT
    mkdir -p "$OUT_DIR" "$STAGE_ROOT/.scan"
    log "version $VERSION, sortie $OUT_DIR"

    for p in "${packages[@]}"; do
        log "préparation de $p"
        mkdir -p "$(stage_dir "$p")"
        "stage_$p"
        # Artefacts locaux jamais livrés (caches Python, fichiers git).
        find "$(stage_dir "$p")" \( -name __pycache__ -o -name '*.pyc' \
            -o -name .gitattributes -o -name .gitignore -o -name .gitkeep \) \
            -prune -exec rm -rf {} +
        python3 "$LIB/elfinfo.py" perms "$(stage_dir "$p")" >/dev/null
        python3 "$LIB/elfinfo.py" scan "$(stage_dir "$p")" > "$STAGE_ROOT/.scan/$p.json"
    done

    # Garde-fou : aucun binaire d'architecture inattendue dans un paquet.
    # Légitimes : firmwares (coprocesseurs Cortex-M du SFH = ELF ARM 32 bits,
    # DSP...) sous usr/lib/firmware, et ELF Xtensa (EM 94) des codecs exécutés
    # par le DSP audio Cadence HiFi. Un binaire x86-64 (EM 62) est toujours
    # refusé.
    python3 - "$STAGE_ROOT/.scan" <<'PY'
import json, os, sys
bad = []
for fn in os.listdir(sys.argv[1]):
    for f in json.load(open(os.path.join(sys.argv[1], fn)))["foreign"]:
        firmware = f["path"].startswith("usr/lib/firmware/")
        if f["machine"] == 62 or not (firmware or f["machine"] == 94):
            bad.append(f"{fn[:-5]}: {f['path']} (e_machine={f['machine']})")
if bad:
    print("binaires d'architecture inattendue :\n  " + "\n  ".join(bad), file=sys.stderr)
    sys.exit(1)
PY

    declare -A SHLIBS=()
    local line
    while IFS=$'\t' read -r p line; do
        SHLIBS[$p]=$line
    done < <(python3 "$LIB/gendeps.py" "$LIB/shlibs.map" "$VERSION" "$STAGE_ROOT/.scan")

    for p in "${packages[@]}"; do
        finalize_pkg "$p" "${SHLIBS[$p]:-}"
        build_pkg "$p"
    done

    if [ "$RUN_LINTIAN" -eq 1 ]; then
        if command -v lintian >/dev/null 2>&1; then
            log "lintian"
            lintian --no-tag-display-limit --suppress-tags-from-file \
                "$SCRIPT_DIR/lintian-suppress.txt" "$OUT_DIR"/*_"$VERSION"_*.deb || true
        else
            warn "lintian absent"
        fi
    fi
    log "terminé : ${#packages[@]} paquet(s) dans $OUT_DIR"
}

main
