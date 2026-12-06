# cix_proprietary__cix_proprietary

Composants binaires propriétaires (firmwares matériels et bibliothèques espace utilisateur) du BSP Linux **CIX Technology** pour les plateformes **ARM64 (`aarch64`)** basées sur le SoC **CIX P1 / CD8180 (Sky1)** (Orange Pi 6 / 6 Plus, Radxa Orion O6).

## Présentation et rôle du projet

Ce dépôt regroupe les éléments propriétaires non compilables depuis les sources, indispensables pour activer l'accélération matérielle complète du SoC CIX CD8180 sous Debian/Ubuntu :

- **Firmwares matériels (`/lib/firmware`) :**
  - **NPU (Zhouyi AIPU) :** microcode chargé par le module noyau `aipu`.
  - **VPU :** microcode de décodage et d'encodage vidéo matériel (`amvx`).
  - **ISP & Caméra :** firmwares et binaires de calibration (3A) pour le traitement d'image.
  - **Audio / DSP :** firmwares du sous-système audio.
- **Bibliothèques espace utilisateur (`/usr/lib/aarch64-linux-gnu`) :**
  - **GPU ARM Mali :** bibliothèques propriétaires EGL, OpenGL ES, OpenCL et ICD Vulkan (selon la configuration graphique retenue).
  - **Runtime NPU & Multimédia :** bibliothèques d'exécution d'inférence NPU et bibliothèques multimédia/VPU propriétaires.
  - **OP-TEE / Sécurité :** `tee-supplicant`, `libteec` et *Trusted Applications* (TA).

> **Note d'architecture :** Ce dépôt fonctionne conjointement avec les pilotes noyau open-source CIX (`aipu`, `amvx`, `isp`) et les bibliothèques libres associées (`cix_libva`, `vulkan-wsi-layer`).

---

## Pré-requis

- **Architecture :** `aarch64` (`arm64`) — SoC CIX P1 / CD8180.
- **Système d'exploitation :** Ubuntu 24.04 / 26.04 LTS ou Debian 12 / 13 (`arm64`).
- **Noyau Linux :** Noyau supportant les pilotes matériels CIX (ex. `6.18.x` ou `7.0.x-cix`).
- **Paquets requis pour la construction et le déploiement :**

```bash
sudo apt update
sudo apt install -y git build-essential debhelper dpkg-dev fakeroot initramfs-tools
