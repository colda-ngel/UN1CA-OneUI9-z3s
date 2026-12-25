<h1 align="center">
  <img loading="lazy" src="readme-res/banner.png"/>
</h1>
<p align="center">
  <a href="https://github.com/salvogiangri/UN1CA/blob/sixteen/LICENSE"><img loading="lazy" src="https://img.shields.io/github/license/salvogiangri/UN1CA?style=for-the-badge&logo=github"/></a>
  <a href="https://github.com/salvogiangri/UN1CA/commits/sixteen"><img loading="lazy" src="https://img.shields.io/github/last-commit/salvogiangri/UN1CA/sixteen?style=for-the-badge"/></a>
  <a href="https://github.com/salvogiangri/UN1CA/stargazers"><img loading="lazy" src="https://img.shields.io/github/stars/salvogiangri/UN1CA?style=for-the-badge"/></a>
  <a href="https://github.com/salvogiangri/UN1CA/actions/workflows/ci.yml"><img loading="lazy" src="https://img.shields.io/github/actions/workflow/status/salvogiangri/UN1CA/ci.yml?style=for-the-badge"/></a>
  <a href="https://crowdin.com/project/UN1CA"><img loading="lazy" src="https://img.shields.io/badge/Crowdin-263238?style=for-the-badge&logo=crowdin"/></a>
</p>
<p align="center">UN1CA <i>(/ˈu.ni.ka/)</i> is a work-in-progress custom firmware for Samsung Galaxy devices.</p>

> **Fork provenance:** This repository is a device-focused fork of [salvogiangri/UN1CA](https://github.com/salvogiangri/UN1CA), with additional ports and compatibility work for the supported devices.

<p align="center">
  <a href="https://github.com/salvogiangri/UN1CA/discussions">🚀 Discussions</a>
  •
  <a href="https://t.me/unicarom">💬 Telegram</a>
</p>

---

# 📱 Samsung Galaxy S20 Ultra 5G Exynos (`z3s`) — One UI 9.0 (`2026-12-05`)

Готова кастомна прошивка **UN1CA 5.0.0 (One UI 9.0 / Android 17)** для **Samsung Galaxy S20 Ultra 5G Exynos (`z3s` / `SM-G988B` / `SM-G988N`)** із патчем безпеки від **5 грудня 2026 року (`2026-12-05`)**.

Custom **UN1CA 5.0.0 (One UI 9.0 / Android 17, API 37)** firmware build & reproducible source tree for **Samsung Galaxy S20 Ultra 5G Exynos (`z3s` / `SM-G988B` / `SM-G988N`)** featuring the **`2026-12-05`** Android Security Patch Level.

### 🧾 Специфікації збірки / Build Specifications
| Параметр / Property | Значення / Value |
| :--- | :--- |
| **Пристрій / Device** | Samsung Galaxy S20 Ultra 5G Exynos (`z3s` / `SM-G988B` / `SM-G988N`) |
| **ОС / OS** | One UI 9.0 (Android 17, API 37) |
| **Донор системи / System Donor** | Galaxy S26+ Exynos (`SM-S947B`, `S947BXXS7BZL3`) |
| **Цільова база / Target Base** | Galaxy S20 Ultra (`SM-G988B`, `G988BXXSNHYB1`) |
| **Рівень патчу безпеки / Security Patch** | **`2026-12-05`** (TEEgris Keymaster 4.0 vendor-safe via `prophide`) |
| **Версія збірки / Build File** | `UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip` (`7,578,061,887` B / ~7.1 GB) |
| **SHA-256 (повний `.zip`)** | `b2866222f02602f21eaf8f8cf43364c0aa438109d1e81dce66525b8267493448` |
| **MD5 (повний `.zip`)** | `69a5753ca6ef0b2df15802dc165f1386` |

### ⬇️ Завантаження / Downloads
- **GitHub Release (основне сховище / primary archive):** [**`v5.0.0-20261225-z3s`**](https://github.com/colda-ngel/UN1CA-OneUI9-z3s/releases/tag/v5.0.0-20261225-z3s)  
  *(Через ліміт GitHub 2 GiB на один файл прошивку збережено у 4 частинах `.zip.001`–`.zip.004` разом із `SHA256SUMS.txt` та `BenlyROM_SM-G988B_OdinPack.tar`.)*
- **GoFile Mirror (єдиним файлом / single-file mirror):** <https://gofile.io/d/o18XlCQQ>

### 🧩 Як об'єднати частини `.zip.001`–`.zip.004` / Reassembling Split Parts
> **Важливо / Important:** **Не розпаковуйте** вміст самої прошивки (`boot.img`, `system.new.dat.br` тощо)! Об'єднайте 4 частини в один підписаний файл `UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip` і перевірте `SHA-256` перед прошиванням у TWRP.  
> Do **not** extract the inner files of the ROM ZIP — only join `.001`..`.004` back into the single SignApk-signed `UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip`.

- **Linux / macOS / Termux:**
  ```bash
  cat UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip.00* > UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip
  sha256sum UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip
  # Очікується / Expected: b2866222f02602f21eaf8f8cf43364c0aa438109d1e81dce66525b8267493448
  ```
- **Windows (CMD):**
  ```bat
  copy /b UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip.001 + UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip.002 + UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip.003 + UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip.004 UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip
  certutil -hashfile UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip SHA256
  ```
- **Windows (7-Zip GUI):** Правий клік на `.zip.001` → **7-Zip** → **Combine files...** (Об'єднати файли) → отримаєте `UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip`.

### ⚡ Інструкція зі встановлення (Clean Flash)
1. Переконайтеся, що завантажувач (Bootloader) розблоковано, а на пристрої встановлено останній стоковий бутлоадер/модем (`G988BXXSNHYB1` або новіший).
2. За потреби прошийте `BenlyROM_SM-G988B_OdinPack.tar` (TWRP + `vbmeta`) через **Odin** у слот `AP` та одразу завантажтесь у TWRP.
3. У **TWRP**: виконайте **Wipe → Format Data** (введіть `yes`) → **Reboot to Recovery**.
4. Скопіюйте `UN1CA_5.0.0-bd15c98_20261225_z3s-sign.zip` на телефон / SD-карту / USB-OTG (або використайте `adb sideload`).
5. Встановіть архів через **Install**, після завершення натисніть **Reboot System** (перше завантаження One UI 9.0 триває 5–10 хвилин).

### 🛠️ Самостійна збірка (Non-Root Userspace Build on Ubuntu 24.04)
У цій гілці реалізовано повністю безрутове розпакування образів EROFS/EXT4 (`scripts/userspace_unpack.py`), патч безпеки `2026-12-05` (`unica/patches/__props/customize.sh`) та оптимізацію розміру під стоковий `super` розділ `z3s` (`target/z3s/debloat.sh`):
```bash
git clone --recurse-submodules https://github.com/colda-ngel/UN1CA-OneUI9-z3s.git
cd UN1CA-OneUI9-z3s
source buildenv.sh z3s
run_cmd download_fw
run_cmd extract_fw
run_cmd make_rom
```

---

# What is UN1CA?
UN1CA is a work-in-progress custom firmware for Samsung Galaxy devices, designed to provide a refined, optimized and more rich One UI experience.
It is based on the latest and greatest iteration of Samsung's UX and it integrates numerous improvements, optimizations and exclusive features.

The UN1CA build system automatically builds the required tools, downloads and extracts firmware components, applies the required patches and generates a flashable zip for the target device.

The goal is to deliver a fast, smooth and modern UX while offering additional tools, modifications and system‑level enhancements tailored for power users.

Any form of contribution, suggestions, bug report or feature request for the project will be welcome.

# Features
### Core features:
- Based on the latest stable Galaxy S22 firmware
- EROFS powered
- Galaxy S25 wallpapers/sounds included
- Galaxy AI support
  - Audio eraser
  - Browsing assist
  - Call assist
  - Drawing assist
  - Interpreter
  - Note assist
  - Now brief
  - Photo assist
  - Semantic search
  - Transcript assist
  - Writing assist
- High end animations
- Native/live blur support
- AOD clock transition support
- Adaptive color tone support
- Adaptive refresh rate support
- Extra brightness support
- Picture remaster support
- Object, shadow and reflection eraser support
- Image clipper support
- Multi user support
- Samsung DeX support*
- Camera privacy toggle support
- Debloated from useless system services/additional apps
- Dual Messenger available for all apps
- Custom FlipFont fonts support
- Outdoor mode support
- Auto PIN confirm with 4 digits
- [BluetoothLibraryPatcher](https://github.com/3arthur6/BluetoothLibraryPatcher) integrated
- [KnoxPatch](https://github.com/salvogiangri/KnoxPatch) integrated
- Extra CSC features enabled (Call recording, Hiya, Network speed in status bar, AltZLife)

\* DeX via HDMI not available for devices without USB-C DP support

### UN1CA-exclusive features:
- Integrated OTA updates app
- Native/live blur toggle
- One UI Home animations option
- Vulkan renderer toggle
- Key attestation spoof ([TrickyStore](https://github.com/5ec1cff/TrickyStore)) options*
- Play Integrity Fix integrated
- Ability to hide installed apps ([Hide My Applist](https://github.com/Dr-TSNG/Hide-My-Applist))
- Ability to hide developer options
- Allow app downgrade toggle
- Allow installing apps with old targetSdk toggle
- Allow secure screenshot toggle
- Screenshot/screen recording detection toggle
- Unlimited backup storage on Google Photos
- Games FPS unlock toggle

\* Requires a valid keybox

# Licensing
This project is licensed under the terms of the [GNU General Public License v3.0](LICENSE). External dependencies might be distributed under a different license, such as:
- [android-tools](https://github.com/nmeum/android-tools), licensed under the [Apache License 2.0](https://github.com/nmeum/android-tools/blob/master/LICENSE)
- [apktool](https://github.com/iBotPeaches/Apktool), licensed under the [Apache License 2.0](https://github.com/iBotPeaches/Apktool/blob/master/LICENSE.md)
- [erofs-utils](https://github.com/sekaiacg/erofs-utils/), dual license ([GPL-2.0](https://github.com/sekaiacg/erofs-utils/blob/dev/LICENSES/GPL-2.0), [Apache-2.0](https://github.com/sekaiacg/erofs-utils/blob/dev/LICENSES/Apache-2.0))
- [img2sdat](https://github.com/xpirt/img2sdat), licensed under the [MIT License](https://github.com/xpirt/img2sdat/blob/master/LICENSE)
- [platform_build](https://android.googlesource.com/platform/build/) (ext4_utils, f2fs_utils, signapk), licensed under the [Apache License 2.0](https://source.android.com/docs/setup/about/licenses)

# Contributors
<a href="https://github.com/salvogiangri/UN1CA/graphs/contributors"><img loading="lazy" src="https://contrib.rocks/image?repo=salvogiangri/UN1CA"/></a>

# Credits
A special thanks goes to the following for their invaluable contributions in no particular order:
- **[ShaDisNX255](https://github.com/ShaDisNX255)** for his help, time and for his [NcX ROM](https://github.com/ShaDisNX255/NcX_Stock) which inspired this project
- **[DavidArsene](https://github.com/DavidArsene)** for his help and time
- **[paulowesll](https://github.com/paulowesll)** for his help and support
- **[Simon1511](https://github.com/Simon1511)** for his support and some of the device-specific patches
- **[ananjaser1211](https://github.com/ananjaser1211)** for troubleshooting and his time
- **[Fede2782](https://github.com/Fede2782)** for his contributions and help with Exynos/MTK support
- **[iDrinkCoffee](https://github.com/iDrinkCoffee-TG)** and **[RisenID](https://github.com/RisenID)** for their support
- **[LineageOS Team](https://www.lineageos.org/)** for their original [OTA updater implementation](https://github.com/LineageOS/android_packages_apps_Updater)
- *All the UN1CA project forks, contributors, testers and users ❤️*
