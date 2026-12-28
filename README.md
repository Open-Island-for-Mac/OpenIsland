<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Open Island app icon">
</p>

<h1 align="center">Open Island</h1>

This is the open-source code of Open Island, a free Dynamic Island for the Mac notch. It's here for anyone who wants to see how it works or make their own fork.

Open Island is a native macOS app written in Swift. It shows music, timers, meetings and downloads around the notch, and has search and Apple Intelligence built in.

## Look around

| Folder | What's in it |
|---|---|
| `Sources/Island/Views` | What the island looks like |
| `Sources/Island/Model` | What the island shows, and when |
| `Sources/Island/Services` | Music, timers, calendar, search, trackpad and more |
| `Sources/Island/App` | The app's windows and startup |
| `Helper` | A small helper that reads what's playing |

## Build it

There's no ready-made download yet, so you build it yourself. You need a Mac with Apple silicon and Xcode 27.

```bash
git clone https://github.com/Open-Island-for-Mac/OpenIsland.git
cd OpenIsland
./build.sh            # makes the app in the build folder
./build.sh --install  # also moves it to Applications and opens it
```

Now Playing and the trackpad controls use private Apple frameworks, so a macOS update could break them.

## Make your own fork

Click **Fork** at the top of this page and change anything you like. If you share your version, please give it its own name and its own app ID in `Resources/Info.plist`, so the two apps don't get mixed up.

Found a bug or have an idea? Open an issue or a pull request. [CONTRIBUTING.md](CONTRIBUTING.md) has a few tips.

## Licence

Open Island is under the [MIT licence](LICENSE). You can use, change and share the code, as long as you keep the licence text with it.
