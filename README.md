# leantube

lightweight native YouTube client for webOS, Android TV, and Linux

![leantube subscriptions](.github/screenshots/subscriptions.webp)

![leantube player](.github/screenshots/player.webp)

## built with

- [odin](https://odin-lang.org/)
- [sdl3](https://www.libsdl.org/)
- [clay](https://github.com/nicbarker/clay)
- [sponsorblock](https://sponsor.ajay.app/)

## install

### webos

1. open Homebrew Channel and go to **Settings → Repositories → Add repository**.
2. enter this repository URL:

    ```text
    https://github.com/hyperpuncher/leantube/releases/latest/download/repo.json
    ```

3. select **Add repository**, then return to the app list.
4. open **LeanTube** and select **Install**.

### android

download `leantube-android.apk` from [releases](https://github.com/hyperpuncher/leantube/releases/latest) and sideload it (Android 10+).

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

## documentation

- [compatibility and build details](docs/compatibility.md)
- [display and UI resolution](docs/display.md)
