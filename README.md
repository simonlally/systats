# Systats

A small macOS menu bar app that shows CPU, memory, and startup disk usage in one compact item:

```text
 12%   48%   63%
 CPU   RAM   SSD
```

It has no Dock icon or main window. Click the readout for Settings and Quit.

See the [changelog](CHANGELOG.md) for version history.

## Requirements

- macOS 14 or later
- Xcode 16 or later to build
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), only if you change `project.yml`

## Build and run

```sh
xcodebuild -scheme Systats -configuration Release -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Release/Systats.app
```

To install it, copy `Systats.app` into `/Applications`. The build is signed ad hoc, so it runs on the machine that built it. Sharing it with other Macs needs a Developer ID signature and notarization.

Or open `Systats.xcodeproj` in Xcode and run the `Systats` scheme.

## Settings

Settings lists the three metrics in display order. Each row has a checkbox to show or hide the metric and arrows to move it. Changes apply immediately and persist across launches. A hidden metric keeps its position. If you hide all three, a small gauge icon stays in the menu bar so you can still reach Settings.

## What the numbers mean

| Metric | Meaning | Refresh |
| --- | --- | --- |
| CPU | Busy share of total CPU capacity across all cores, from the change in aggregate tick counters between samples. | 2 s |
| RAM | App memory (non-purgeable internal pages) + wired + compressed memory, divided by installed RAM. Excludes file cache and swap. Should be close to Activity Monitor's "Memory Used". | 2 s |
| SSD | Used space on the startup data volume (`/System/Volumes/Data`): total minus available capacity. | 60 s |

`--` means a reading is unavailable. After launch, wake, or showing CPU again, CPU shows `--` until there are two samples to compare. If the startup data volume is unavailable, SSD shows `--` until a scheduled check succeeds.

SSD is volume space used, not drive wear or writes. APFS volumes share one container, so the figure can differ from Finder's available space, which counts purgeable space as available.

Systats samples only visible metrics. With only SSD visible, it runs once a minute. Sampling pauses during sleep and while every metric is hidden.

## Menu bar space

On Macs with a notch, items that don't fit to the right of the notch are hidden. Apps can't choose their own position. To keep Systats visible:

- Hold ⌘ and drag Systats next to Control Center so it gets space before other items.
- Hide icons you don't need in System Settings › Menu Bar.
- Reduce spacing between all menu bar items, then log out and back in:

  ```sh
  defaults -currentHost write -globalDomain NSStatusItemSpacing -int 6
  defaults -currentHost write -globalDomain NSStatusItemSelectionPadding -int 6
  ```

  Run the same commands with `delete` in place of `write … -int 6` to undo.

## Development

| File | Responsibility |
| --- | --- |
| `Systats/SystatsApp.swift` | App lifetime, menu bar label rendering, Settings and Quit, sleep and wake notifications |
| `Systats/AppModel.swift` | Readings, ordered preferences, formatting, persistence |
| `Systats/SamplingLoop.swift` | Sampling deadlines, cancellation, CPU baseline, and retained readings |
| `Systats/SystemSampler.swift` | Mach and Foundation calls, usage calculations |
| `Systats/SettingsView.swift` | Visibility checkboxes and move buttons |

The Xcode project is generated from `project.yml`. After editing that file, run `xcodegen generate`.

Run the tests:

```sh
xcodebuild -scheme Systats -derivedDataPath build/DerivedData test
```

The tests cover usage calculations, sampling schedules, cancellation, recovery after failed reads, and menu bar updates. They also validate saved preferences and all 48 combinations of metric order and visibility across a model reload.

Add user-visible changes to the unreleased section of [CHANGELOG.md](CHANGELOG.md). When releasing, replace “Unreleased” with the release date.

The label's sizes and spacing are constants at the top of `StatusImage` in `SystatsApp.swift`.

## License

MIT. See [LICENSE](LICENSE).
