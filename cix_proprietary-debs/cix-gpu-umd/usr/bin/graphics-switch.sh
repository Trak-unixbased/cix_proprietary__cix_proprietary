#!/bin/sh
set -e

enable_cix_driver() {
    echo "/opt/cixgpu-pro/lib/aarch64-linux-gnu" > /etc/ld.so.conf.d/00-cixgpu-pro.conf
    echo "/opt/cixgpu-compat/lib/aarch64-linux-gnu" > /etc/ld.so.conf.d/01-cixgpu-compat.conf
    # Enable the Wayland session for CIX GPU
    /usr/libexec/gdm-runtime-config set daemon WaylandEnable true
    /usr/libexec/gdm-runtime-config set daemon XorgEnable false
    # Enable Mali Vulkan WSI layer (restore if it was disabled)
    if [ -d /etc/vulkan/implicit_layer.d ] && [ -f /etc/vulkan/implicit_layer.d/VkLayer_window_system_integration.json.disabled ]; then
        mv /etc/vulkan/implicit_layer.d/VkLayer_window_system_integration.json.disabled \
           /etc/vulkan/implicit_layer.d/VkLayer_window_system_integration.json
    fi
    # Enable Mali Vulkan ICD (restore if it was disabled)
    if [ -d /etc/vulkan/icd.d ] && [ -f /etc/vulkan/icd.d/mali.json.disabled ]; then
        mv /etc/vulkan/icd.d/mali.json.disabled /etc/vulkan/icd.d/mali.json
    fi
}

disable_cix_driver() {
    if [ -f /etc/ld.so.conf.d/00-cixgpu-pro.conf ] || [ -f /etc/ld.so.conf.d/01-cixgpu-compat.conf ]; then
        rm -f /etc/ld.so.conf.d/00-cixgpu-pro.conf /etc/ld.so.conf.d/01-cixgpu-compat.conf
    fi
    if [ -d /etc/vulkan/implicit_layer.d ] && [ -f /etc/vulkan/implicit_layer.d/VkLayer_window_system_integration.json ]; then
        mv /etc/vulkan/implicit_layer.d/VkLayer_window_system_integration.json \
           /etc/vulkan/implicit_layer.d/VkLayer_window_system_integration.json.disabled
        echo "Disabling Mali Vulkan WSI layer"
    fi
    if [ -d /etc/vulkan/icd.d ] && [ -f /etc/vulkan/icd.d/mali.json ]; then
        mv /etc/vulkan/icd.d/mali.json /etc/vulkan/icd.d/mali.json.disabled
        echo "Disabling Mali Vulkan ICD (mali.json)"
    fi
}

# enable CIX driver by default
enable_cix_driver

cnt=0
for f in /sys/class/drm/card*-*/status; do
    # Only check connected displays first (early exit optimization)
    if [ -f "$f" ] && [ "$(cat "$f")" = "connected" ]; then
        # Extract card path: remove prefix and suffix to get card name
        # e.g., /sys/class/drm/card0-HDMI-A-1/status -> card0-HDMI-A-1 -> card0
        card_path="${f#/sys/class/drm/}"
        card_path="${card_path%%/*}"
        # Extract just the card number part (card0, card1, etc.)
        card_path="${card_path%%-*}"

        if [ -n "$card_path" ]; then
            modalias="/sys/class/drm/${card_path}/device/modalias"

            if [ -f "$modalias" ] && grep -qiE "linlon|CIXH5010" "$modalias"; then
                cnt=$((cnt + 1))
                echo "Display connected to LINLON DPU at $f"
            fi
        fi
    fi
done

# Only check for GPU if no CIX DPU display is connected (skip unnecessary work)
nvidia_present=0
amd_present=0
if [ "$cnt" -eq 0 ]; then
    # Check for NVIDIA and AMD GPU in a single loop (more efficient)
    for f in /sys/class/drm/card*/device/vendor; do
        if [ -f "$f" ]; then
            vendor=$(cat "$f")
            case "$vendor" in
                "0x10de")
                    echo "NVIDIA GPU detected"
                    nvidia_present=1
                    ;;
                "0x1002")
                    echo "AMD GPU detected"
                    amd_present=1
                    ;;
            esac
            # Exit early if both are found (optional optimization)
            if [ "$nvidia_present" -eq 1 ] && [ "$amd_present" -eq 1 ]; then
                break
            fi
        fi
    done
    # if dGPU is not present, double check lspci info
    if [ "$nvidia_present" -eq 0 ] && [ "$amd_present" -eq 0 ]; then
        if lspci -n | grep -E "0300|0302" | grep -q "10de:"; then
            echo "NVIDIA GPU detected via lspci"
            nvidia_present=1
        fi
        if lspci -n | grep -E "0300|0302" | grep -q "1002:"; then
            echo "AMD GPU detected via lspci"
            amd_present=1
        fi
    fi
fi

# if display is connected to CIX DPU
#     enable CIX driver
# elif NVIDIA or AMD GPU is present
#     disable CIX driver
#     if NVIDIA GPU is present
#         set gnome session to Xorg
#     elif AMD GPU is present
#         set gnome session to Wayland
#     fi
# else no dGPU present and no display connected to CIX DPU
#     enable CIX driver for offscreen
# fi

if [ "$cnt" -gt 0 ]; then
    echo "Enabling CIX driver"
    enable_cix_driver
elif [ "$nvidia_present" -eq 1 ] || [ "$amd_present" -eq 1 ]; then
    echo "Disabling CIX driver"
    disable_cix_driver
    if [ "$nvidia_present" -eq 1 ]; then
        echo "Setting GDM to use Xorg session for NVIDIA GPU"
        # Set GDM to use Xorg session for NVIDIA GPU
        /usr/libexec/gdm-runtime-config set daemon WaylandEnable false
        /usr/libexec/gdm-runtime-config set daemon XorgEnable true
    elif [ "$amd_present" -eq 1 ]; then
        echo "Setting GDM to use Wayland session for AMD GPU"
        # Set GDM to use Wayland session for AMD GPU
        /usr/libexec/gdm-runtime-config set daemon WaylandEnable true
        /usr/libexec/gdm-runtime-config set daemon XorgEnable false
    fi
else
    echo "Enabling CIX driver for offscreen"
    enable_cix_driver
fi
ldconfig
