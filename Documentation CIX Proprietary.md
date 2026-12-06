# **Documentation CIX Proprietary**

[https\://gemini.google.com/app/e2de08a385bfb725](https://gemini.google.com/app/e2de08a385bfb725)

*User prompt: Indique qu'est-ce que ce dépôt, à quoi sert ce projet, les pré-requis, la méthode et le processus pour l'installer, le configurer et le mettre en oeuvre en Créant le fichier README.md de ce dépôt https\://github.com/Trak-unixbased/cix\_proprietary\_\_cix\_proprietary*

Response: Je n'ai pas pu accéder directement au contenu du dépôt GitHub partagé (\[https\://github.com/Trak-unixbased/cix\_proprietary\_\_cix\_proprietary\](https\://github.com/Trak-unixbased/cix\_proprietary\_\_cix\_proprietary)). Les explications et le fichier README.md ci-dessous s'appuient donc sur l'architecture standard du composant **cix\_proprietary** du BSP Linux de **CIX Technology** (SoC **CIX P1 / CD8180 / Sky1**, notamment pour cartes **Orange Pi 6 / 6 Plus** et **Radxa Orion O6**) et sur un flux de packaging Debian natif (aarch64).

### **1\. Qu'est-ce que ce dépôt et à quoi sert-il ?**

> * **Nature du dépôt :** cix\_proprietary\_\_cix\_proprietary est le dépôt regroupant les **composants binaires propriétaires (userspace et firmwares)** fournis par CIX Technology dans son SDK Linux BSP pour l'architecture ARM64 (aarch64), préparé pour une intégration système propre (via paquets .deb ou déploiement structuré).  
> * **Rôle dans la pile logicielle :** Contrairement aux pilotes noyau open-source (cix\_opensource\_\_npu\_driver, vpu\_driver, isp\_driver) et aux surcouches libres (cix\_libva, mesa), ce dépôt fournit les **éléments fermés indispensables à l'initialisation matérielle et à l'exécution en espace utilisateur** :  
  * **Firmwares matériels (/lib/firmware) :** microcodes chargés par le noyau au démarrage pour le **NPU** (ARM China Zhouyi AIPU), le **VPU** (décodage/encodage vidéo matériel), l'**ISP** (processeur de signal d'image caméra) et le **DSP audio**.  
  * **Bibliothèques GPU propriétaires (ARM Mali) :** pilotes userspace EGL, OpenGL ES, OpenCL et ICD Vulkan (utilisés lorsque la pile propriétaire est retenue à la place de Mesa/Panthor).  
  * **Bibliothèques ISP, VPU et Multimédia :** bibliothèques de réglage caméra (algorithmes 3A, fichiers de calibration capteurs), bibliothèques multimédia et plugins associés.  
  * **Sécurité & TEE (OP-TEE) :** démon tee-supplicant, bibliothèques libteec et *Trusted Applications* (TA) nécessaires au chiffrement matériel et au DRM.

### **2\. Pré-requis**

> * **Matériel :** Carte équipée d'un SoC **CIX P1 / CD8180 (Sky1)** (ex. Orange Pi 6 / 6 Plus, Radxa Orion O6).  
> * **Système d'exploitation :** Distribution Linux arm64 / aarch64 (Ubuntu 24.04 / 26.04 LTS ou Debian 12 / 13).  
> * **Noyau Linux :** Noyau CIX BSP ou mainline patché intégrant les pilotes matériels correspondants (aipu, amvx, cix-isp, drm, optee).  
> * **Outils système et packaging :**  
  * git, dpkg-dev, debhelper, build-essential, fakeroot  
  * initramfs-tools et kmod (pour l'intégration et le chargement des firmwares au démarrage).

### **3\. Méthode et processus d'installation, configuration et mise en œuvre**

> 1. **Récupération des sources :** Cloner le dépôt localement sur la cible aarch64.  
> 2. **Construction du paquet Debian (recommandé) :** Générer un paquet .deb via dpkg-buildpackage (ou equivs/checkinstall si le répertoire debian/ n'est pas encore présent) afin d'éviter toute pollution de /usr/lib ou /lib/firmware et de gérer proprement les conflits avec Mesa.  
> 3. **Installation et mise à jour de l'initramfs :** Installer le .deb généré, régénérer l'initramfs (update-initramfs \-u) pour embarquer les firmwares nécessaires dès le boot, et rafraîchir le cache de l'éditeur de liens (ldconfig).  
> 4. **Configuration des droits et périphériques :** Vérifier les règles udev pour l'accès non-root aux nœuds /dev/aipu\*, /dev/dri/renderD\*, /dev/video\* et /dev/tee\* (groupes video, render).  
> 5. **Validation :** Contrôler le chargement des firmwares via dmesg et tester les interfaces userspace (clinfo, vulkaninfo, vainfo ou runtime NPU).

### **4\. Fichier README.md prêt à l'emploi**

`# cix_proprietary__cix_proprietary`

``Composants binaires propriétaires (firmwares matériels et bibliothèques espace utilisateur) du BSP Linux **CIX Technology** pour les plateformes **ARM64 (`aarch64`)** basées sur le SoC **CIX P1 / CD8180 (Sky1)** (Orange Pi 6 / 6 Plus, Radxa Orion O6).``

`## Présentation et rôle du projet`

`Ce dépôt regroupe les éléments propriétaires non compilables depuis les sources, indispensables pour activer l'accélération matérielle complète du SoC CIX CD8180 sous Debian/Ubuntu :`

``- **Firmwares matériels (`/lib/firmware`) :**``  
  ``- **NPU (Zhouyi AIPU) :** microcode chargé par le module noyau `aipu`.``  
  ``- **VPU :** microcode de décodage et d'encodage vidéo matériel (`amvx`).``  
  `- **ISP & Caméra :** firmwares et binaires de calibration (3A) pour le traitement d'image.`  
  `- **Audio / DSP :** firmwares du sous-système audio.`  
``- **Bibliothèques espace utilisateur (`/usr/lib/aarch64-linux-gnu`) :**``  
  `- **GPU ARM Mali :** bibliothèques propriétaires EGL, OpenGL ES, OpenCL et ICD Vulkan (selon la configuration graphique retenue).`  
  `- **Runtime NPU & Multimédia :** bibliothèques d'exécution d'inférence NPU et bibliothèques multimédia/VPU propriétaires.`  
  ``- **OP-TEE / Sécurité :** `tee-supplicant`, `libteec` et *Trusted Applications* (TA).``

``> **Note d'architecture :** Ce dépôt fonctionne conjointement avec les pilotes noyau open-source CIX (`aipu`, `amvx`, `isp`) et les bibliothèques libres associées (`cix_libva`, `vulkan-wsi-layer`).``

`---`

`## Pré-requis`

``- **Architecture :** `aarch64` (`arm64`) — SoC CIX P1 / CD8180.``  
``- **Système d'exploitation :** Ubuntu 24.04 / 26.04 LTS ou Debian 12 / 13 (`arm64`).``  
``- **Noyau Linux :** Noyau supportant les pilotes matériels CIX (ex. `6.18.x` ou `7.0.x-cix`).``  
`- **Paquets requis pour la construction et le déploiement :**`

```` ```bash ````  
`sudo apt update`  
`sudo apt install -y git build-essential debhelper dpkg-dev fakeroot initramfs-tools`

## **Installation**

### **1\. Cloner le dépôt**

`git clone [https://github.com/Trak-unixbased/cix_proprietary__cix_proprietary.git](https://github.com/Trak-unixbased/cix_proprietary__cix_proprietary.git)`  
`cd cix_proprietary__cix_proprietary`

### **2\. Construire le paquet Debian (méthode recommandée)**

Si le répertoire debian/ est présent dans le dépôt :

`dpkg-buildpackage -us -uc -b`  
`sudo dpkg -i ../cix-proprietary_*.deb`  
`sudo apt-get install -f -y`

*(En l'absence de répertoire debian/, déployer les firmwares dans /lib/firmware/cix/ et les bibliothèques dans /usr/lib/aarch64-linux-gnu/cix/ en conservant les liens symboliques).*

### **3\. Mettre à jour l'éditeur de liens et l'initramfs**

Cette étape garantit que les bibliothèques partagées sont indexées et que les firmwares sont disponibles dès le démarrage du noyau :

`sudo ldconfig`  
`sudo update-initramfs -u`

## **Configuration**

### **1\. Priorité des bibliothèques partagées (ld.so.conf)**

Si les bibliothèques propriétaires sont installées dans un sous-répertoire dédié (ex. /usr/lib/aarch64-linux-gnu/cix), déclarer ce chemin auprès de ldconfig :

`echo "/usr/lib/aarch64-linux-gnu/cix" | sudo tee /etc/ld.so.conf.d/00-cix-proprietary.conf`  
`sudo ldconfig`

### **2\. Permissions d'accès matériel (udev)**

Ajouter l'utilisateur courant aux groupes matériels requis pour accéder au GPU, au VPU et au NPU sans privilèges root :

`sudo usermod -aG video,render $USER`

Créer ou vérifier la règle udev pour le NPU (aipu) et le TEE :

`cat << 'EOF' | sudo tee /etc/udev/rules.d/99-cix-hardware.rules`  
`KERNEL=="aipu*", MODE="0660", GROUP="render"`  
`KERNEL=="tee*", MODE="0660", GROUP="video"`  
`EOF`

`sudo udevadm control --reload-rules`  
`sudo udevadm trigger`

### **3\. Activation du service OP-TEE (si applicable)**

`sudo systemctl enable --now tee-supplicant.service`

Redémarrer la machine pour valider le chargement complet des firmwares au démarrage :

`sudo reboot`

## **Mise en œuvre et vérification**

Après le redémarrage, contrôler l'état des composants matériels et logiciels :

> 1. **Vérifier le chargement des firmwares dans le journal noyau :**  
>    `sudo dmesg | grep -iE "firmware|aipu|amvx|cix|isp|optee"`

> 2. **Vérifier la présence des périphériques matériels :**  
>    `ls -l /dev/aipu* /dev/dri/renderD* /dev/video* /dev/tee* 2>/dev/null`

> 3. **Tester l'accélération graphique et de calcul (OpenCL / Vulkan / VA-API) :**  
>    `clinfo | grep -E "Platform Name|Device Name"`  
>    `vulkaninfo --summary`  
>    `vainfo`

## **Dépannage**

> * **Conflits entre bibliothèques GPU propriétaires et Mesa :** Vérifier l'ordre de résolution des bibliothèques avec ldd /usr/bin/glxinfo ou ldd /usr/bin/vulkaninfo et ajuster /etc/ld.so.conf.d/ ou les fichiers ICD JSON dans /usr/share/vulkan/icd.d/ et /etc/OpenCL/vendors/.  
> * **Firmware introuvable au démarrage (Direct firmware load failed) :** S'assurer que les fichiers binaires sont bien présents dans /lib/firmware/ (ou /lib/firmware/cix/) et relancer sudo update-initramfs \-u.

``Si vous souhaitez que j'adapte ce `README.md` à l'arborescence exacte de votre dépôt (noms précis des sous-répertoires, fichiers `debian/control` ou scripts d'installation spécifiques), vous pouvez coller ici le résultat de `tree -L 3` ou le contenu de vos fichiers et j'ajusterai la documentation en conséquence.``

`<ElicitationsGroup message="Pour finaliser l'intégration de ce dépôt dans votre environnement :">`  
  `<Elicitation label="Générer le répertoire debian/ complet pour packager ce dépôt en .deb" query="Génère les fichiers debian/control, debian/rules, debian/install et debian/postinst pour packager cix_proprietary__cix_proprietary en .deb sur Ubuntu 26.04 arm64."/>`  
  `<Elicitation label="Configurer la cohabitation entre les pilotes Mali propriétaires et Mesa" query="Explique comment configurer proprement la cohabitation entre les bibliothèques GPU ARM Mali propriétaires et Mesa/Panthor sur CIX CD8180 via ld.so.conf et Vulkan ICD."/>`  
  `<Elicitation label="Vérifier la chaîne complète NPU Zhouyi AIPU (driver + firmware + runtime)" query="Donne la procédure complète de test et validation du NPU Zhouyi AIPU sur CIX P1 / CD8180 entre le module noyau aipu, le firmware et le runtime userspace."/>`  
`</ElicitationsGroup>`  
`<FollowUp label="Souhaitez-vous que je génère également les fichiers debian/ (control, rules, install) pour automatiser la création du paquet .deb ?" query="Oui, génère les fichiers complets du répertoire debian/ (control, rules, install, postinst, changelog) pour packager cix_proprietary__cix_proprietary en .deb propre sur Ubuntu 26.04 aarch64."/>`

---

