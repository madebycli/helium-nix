# How Helium runs on Nix

This document explains what the official Helium Linux tarball contains, what
it needs at runtime, and how `package.nix` provides it. It is the reference for
anyone changing dependencies.

## What upstream ships

The release archive `helium-<version>-<arch>_linux.tar.xz` from
`imputnet/helium-linux` contains a ready-built Chromium-based browser:

| File | Purpose |
| --- | --- |
| `helium` | Main browser binary (`chrome` is a symlink to it) |
| `helium-wrapper` | Upstream shell launcher; sets `LD_LIBRARY_PATH` and `CHROME_VERSION_EXTRA` |
| `helium_crashpad_handler` | Crash reporter helper |
| `chromedriver` | WebDriver for automated testing |
| `libEGL.so`, `libGLESv2.so` | ANGLE (OpenGL ES on top of the host GPU driver) |
| `libvk_swiftshader.so`, `vk_swiftshader_icd.json` | Software Vulkan fallback |
| `libvulkan.so.1` | Bundled Vulkan loader (replaced by Nixpkgs, see below) |
| `libqt5_shim.so`, `libqt6_shim.so` | Optional Qt theme integration, not required |
| `helium.desktop` | Desktop entry with `Icon=helium` and `Exec=helium %U` |
| `product_logo_256.png` | The only icon in the archive |
| `*.pak`, `locales/`, `icudtl.dat`, `v8_context_snapshot.bin` | Resources |
| `apparmor.cfg` | AppArmor profile for distributions that use AppArmor |

`package.nix` copies everything to `$out/opt/helium`, patches the ELF files
with `autoPatchelfHook`, and creates `$out/bin/helium` as a wrapper. The
desktop entry is installed unchanged except for the absolute `Exec=` path, and
the 256 px logo is installed as the `helium` icon together with 16 to 128 px
copies scaled from it.

## Two kinds of library dependencies

Chromium loads libraries in two ways, and Nix treats them very differently.

1. **Linked libraries** are listed in the ELF `NEEDED` entries
   (`readelf -d helium`). `autoPatchelfHook` finds them and writes them into
   the RPATH. If one is missing, the build fails. These are `linkedLibraries`
   in `package.nix`.
2. **dlopen libraries** are opened by name at runtime. `autoPatchelfHook`
   cannot see them, so a missing one never breaks the build. The browser
   silently falls back or loses a feature instead. These are
   `dlopenLibraries` and must be reachable through the wrapper's
   `LD_LIBRARY_PATH`.

`installCheckPhase` checks every soname in `requiredDlopenSonames`, so a
dropped dlopen dependency now fails the build instead of failing on users'
machines.

### dlopen libraries and what breaks without them

| Soname | Nixpkgs package | Without it |
| --- | --- | --- |
| `libpulse.so.0` | `libpulseaudio` | Audio falls back to ALSA. PipeWire shows the stream as "PipeWire ALSA [helium]" without an icon |
| `libpipewire-0.3.so.0` | `pipewire` | No screen or window sharing on Wayland (WebRTC through xdg-desktop-portal) |
| `libva.so.2`, `libva-drm.so.2` | `libva` | No VA-API hardware video decode or encode |
| `libvulkan.so.1` | `vulkan-loader` | No Vulkan; the bundled loader is replaced by the Nixpkgs one, which is built with `SYSCONFDIR=/run/opengl-driver/share` and finds NixOS drivers |
| `libGL.so.1`, `libEGL.so.1` | `libglvnd` | No GPU acceleration |
| `libpci.so.3` | `pciutils` | Chromium cannot read GPU details through libpci when collecting GPU info |
| `libgtk-3.so.0` | `gtk3` | No GTK file chooser, dialogs or theme integration |
| `libXcursor.so.1` | `libxcursor` | X11 cursor themes and sizes are ignored |
| `libspeechd.so.2` | `speechd-minimal` | Web Speech API (`speechSynthesis`) has no voices |

Libraries Helium can load but that are deliberately not included:

- `libgtk-4.so.1`: only used with `--gtk-version=4`; GTK 3 is the default.
- `libQt5*/libQt6*`: only used by the optional Qt shims for the "Use Qt"
  appearance setting.
- `libunity.so.*`: Ubuntu Unity launcher integration.

## Why the audio stream had the wrong name and no icon

Helium patches Chromium's PulseAudio code (`media/audio/pulse/pulse_util.cc`
in `imputnet/helium-linux`, `change-chromium-branding.patch`) so that every
stream carries:

```text
application.name      = "Helium"
application.icon_name = "helium"
```

That only happens when `libpulse.so.0` can be loaded. Before this change the
package did not ship it, Helium logged "Falling back to ALSA", and the
PipeWire ALSA plugin named the stream after itself. With `libpulseaudio` in
the wrapper, PipeWire (through `pipewire-pulse`) or PulseAudio receives the
properties above, and mixers resolve the icon `helium` from
`share/icons/hicolor/256x256/apps/helium.png`.

The flake check `audio-stream` (`tests/audio-stream.nix`) guards this: it
starts a PulseAudio null sink, plays a WebAudio tone in headless Helium and
fails unless the stream reports these properties. Its output:

```text
Sink Input #0
    application.icon_name = "helium"
    media.name = "Playback"
    application.name = "Helium"
    application.process.binary = "helium"
```

## The wrapper

`$out/bin/helium` sets:

| Setting | Why |
| --- | --- |
| `LD_LIBRARY_PATH` | dlopen libraries listed above |
| `XDG_DATA_DIRS` += GTK 3 GSettings schemas | GTK aborts in the file chooser without them |
| `XDG_DATA_DIRS` += icon themes (via `wrapGAppsHook3` and `adwaita-icon-theme`) | Icons in GTK dialogs |
| `PATH` += `coreutils`, `xdg-utils` | `xdg-open`, `xdg-settings` for default-browser handling |
| `CHROME_VERSION_EXTRA=nix` (default only) | Upstream asks packagers to set this so bug reports show the source |
| `--disable-breakpad` | No crash uploads |
| `NIXOS_OZONE_WL=1` + `WAYLAND_DISPLAY` | Starts natively on Wayland, same as the Nixpkgs Chromium and Chrome wrappers |
| `commandLineArgs` | Extra flags from `helium.override { commandLineArgs = ...; }` or the modules |

The wrapper is a shell script on purpose. `wrapGAppsHook3` replaces
`makeWrapper` with the binary wrapper, which cannot evaluate the
`NIXOS_OZONE_WL` expression, so `package.nix` calls `makeShellWrapper`.

## Paths Helium reads on the host

| Path | Purpose |
| --- | --- |
| `~/.config/net.imput.helium` | Profile directory (`HELIUM_CONFIG_HOME` replaces the `~/.config` part) |
| `/etc/chromium/policies/managed/*.json` | Enterprise policies (Helium keeps the Chromium path) |
| `/etc/chromium/native-messaging-hosts` | System-wide native messaging hosts |
| `HELIUM_DESKTOP` | Overrides the desktop file name Helium uses for default-browser checks (default `helium.desktop`) |

## Relation to the Nixpkgs pull request

[NixOS/nixpkgs#498572](https://github.com/NixOS/nixpkgs/pull/498572) adds
Helium to Nixpkgs as a Chromium variant built from source. That path links
PulseAudio directly and does not need these runtime tricks, but it builds a
whole Chromium and, at its last commit, packaged Helium 0.20.3 while this
repository already tracks 0.22.5.1. This repository keeps the
official signed binary and only supplies the runtime environment it expects.
