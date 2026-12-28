# Contributing to Open Island

Thanks for helping. A few things keep Open Island feeling like part of macOS:

- **Follow Apple's design.** Use the Human Interface Guidelines and Liquid Glass. Corners should be concentric and padding even: use the tokens in `Sources/Island/Design/Theme.swift`. Use official SF Symbols only, with no decorative headers or invented artwork.
- **Keep the island fast.** Music, timers, battery and hover must never wait on a model or the network.
- **Keep it private.** Open Island has no servers, accounts or analytics. Apple Intelligence uses the on-device model only.
- **Swift 6 with strict concurrency.** Anything that runs on an audio, speech or recognition thread is created outside the main actor; see `AudioLevelService` and `VoiceService`.

## Building

```bash
./build.sh                    # build/Open Island.app, OpenIsland.dmg and .zip
swift build                   # debug build
.build/debug/Island --snapshots /tmp/open-island         # render every island state to PNGs
.build/debug/Island --window-snapshots /tmp/window  # render every page of the window
```

The snapshot modes let you check layout without taking screenshots of your own screen.

## Pull requests

Describe what changed and how you checked it, ideally with snapshots before and after. Keep each pull request to one change.
