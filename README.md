# CyDelete for iOS 15–18

Jailbreak-твик: удаление приложений с рабочего стола, как у App Store. Порт оригинального CyDelete под **iOS 15–18**.

## Что умеет

- Показывает крестик / пункт Delete у приложений, которые SpringBoard обычно не даёт сносить
- Jailbreak-приложения снимаются через `dpkg -r` (root daemon, без `sudo`/`system()`)
- Системные приложения Apple **скрываются**, а не удаляются — Signed System Volume на iOS 15+ не даёт стереть `/Applications`
- Защита пакетных менеджеров (Cydia / Sileo / Zebra / Installer) и jailbreak-приложений (Dopamine, palera1n, unc0ver, TrollStore…)
- Rootless (`iphoneos-arm64`, Dopamine / palera1n rootless) и rootful (`iphoneos-arm`, palera1n rootful)

## Почему старый CyDelete12 не работал

На iOS 12+ SpringBoard больше не идёт в `-[SBApplicationController uninstallApplication:]` как раньше. Удаление идёт через `SBHIconManager` и `LSApplicationWorkspace`, из‑за этого появлялось:

`You're not allowed to uninstall this application at this time. Try again later.`

Плюс `system("sudo …")` из SpringBoard режется sandbox. Здесь хуки обновлены под iOS 15–18, а привилегированная работа вынесена в `cydeletehelper`.

## Сборка

Сборка идёт в GitHub Actions (`.github/workflows/build.yml`). Локально, если установлен [Theos](https://theos.dev):

```sh
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
make package FINALPACKAGE=1
```

Готовые `.deb` лежат в `packages/` и в артефактах Actions.

## Установка

1. Скачай артефакт нужной схемы (rootless для Dopamine / palera1n rootless)
2. Поставь через Sileo / Zebra / installer
3. Respring

Настройки: **Settings → CyDelete**.

## Авторы

- Dustin L. Howett — оригинальный CyDelete
- Ryan Burke — iOS 7/8
- Tony Ciroussel / Akebu — iOS 9
- a-b-cd — попытка iOS 12
- Этот порт — iOS 15–18, rootless, GitHub Actions

Лицензия: GPL-2.0 (как у исходного сурса).
