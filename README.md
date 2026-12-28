# leantube

lightweight native YouTube client for webOS, Android, and Linux

![leantube subscriptions](.github/screenshots/subscriptions.webp)

![leantube player](.github/screenshots/player.webp)

## highlights

- **no browser engine**: pure native UI with fast startup and low memory use
- **ad-free with SponsorBlock**: no YouTube ads and automatic sponsor skipping
- **hardware 4K60 HDR**: Starfish on webOS, Media3 on Android, libmpv on Linux and DRM/KMS
- **background playback and PiP**: lockscreen controls and Picture-in-Picture on Android

## install

### webos

1. open Homebrew Channel and go to **Settings → Repositories → Add repository**
2. enter this repository URL:

    ```text
    https://leantube.app/webos
    ```

3. select **Add repository**, then return to the app list
4. open **LeanTube** and select **Install**

### android

download `leantube-android.apk` from [leantube.app/android](https://leantube.app/android) and sideload it (Android 10+)

### arch

```sh
paru -S leantube-bin
```

```sh
paru -S leantube-git
```

### debian / ubuntu

download `leantube-linux-amd64.deb` or `leantube-linux-arm64.deb` from [releases](https://github.com/hyperpuncher/leantube/releases/latest):

```sh
sudo apt install ./leantube-linux-amd64.deb
```

### fedora / rpm

download `leantube-linux-x86_64.rpm` or `leantube-linux-aarch64.rpm` from [releases](https://github.com/hyperpuncher/leantube/releases/latest):

```sh
sudo dnf install ./leantube-linux-x86_64.rpm
```

## built with

- [odin](https://odin-lang.org/)
- [sdl3](https://www.libsdl.org/)
- [clay-odin](https://github.com/hyperpuncher/clay-odin)
- [sponsorblock](https://sponsor.ajay.app/)

## documentation

- [compatibility and build details](docs/compatibility.md)
