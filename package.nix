{
  pkgs,
  system,
  # Extra command-line flags, always passed to Helium. A string (as in the
  # Nixpkgs Chromium packages) or a list of separate arguments. Override with
  # `helium.override { commandLineArgs = [ "--enable-features=..." ]; }`.
  commandLineArgs ? "",
}:

let
  inherit (pkgs) lib;
  release = import ./version.nix;

  extraFlags =
    if lib.isList commandLineArgs then lib.escapeShellArgs commandLineArgs else commandLineArgs;

  platforms = {
    x86_64-linux = "x86_64";
    aarch64-linux = "arm64";
  };

  platform = platforms.${system} or (throw "Helium is not packaged for ${system}");
  hash = release.hashes.${system} or (throw "Helium has no pinned release hash for ${system}");

  src = pkgs.fetchurl {
    url = "https://github.com/imputnet/helium-linux/releases/download/${release.version}/helium-${release.version}-${platform}_linux.tar.xz";
    inherit hash;
  };

  # Libraries listed in the ELF NEEDED entries of the official `helium` binary
  # (`readelf -d helium`). Without them the browser does not start at all.
  linkedLibraries = with pkgs; [
    alsa-lib # libasound.so.2
    at-spi2-atk # libatk-bridge-2.0.so.0
    at-spi2-core # libatspi.so.0
    atk # libatk-1.0.so.0
    cairo # libcairo.so.2
    cups # libcups.so.2
    dbus # libdbus-1.so.3
    expat # libexpat.so.1
    glib # libglib/gobject/gio-2.0.so.0
    libgbm # libgbm.so.1
    libx11 # libX11.so.6
    libxcb # libxcb.so.1
    libxcomposite # libXcomposite.so.1
    libxdamage # libXdamage.so.1
    libxext # libXext.so.6
    libxfixes # libXfixes.so.3
    libxkbcommon # libxkbcommon.so.0
    libxrandr # libXrandr.so.2
    nspr # libnspr4.so
    nss # libnss3.so, libsmime3.so
    pango # libpango-1.0.so.0
    stdenv.cc.cc.lib # libgcc_s.so.1
    systemd # libudev.so.1
  ];

  # Libraries Chromium opens at runtime with dlopen(). autoPatchelfHook cannot
  # see them, so a missing entry never breaks the build; the browser silently
  # falls back or loses the feature instead. Every soname below is checked in
  # installCheckPhase.
  dlopenLibraries = with pkgs; [
    # Audio. Without libpulse.so.0 Helium logs "Falling back to ALSA" and plays
    # through the ALSA compatibility layer. PipeWire then shows the stream as
    # "PipeWire ALSA [helium]" without an icon. With libpulse Helium sets
    # application.name=Helium and application.icon_name=helium on its streams.
    libpulseaudio # libpulse.so.0

    # Screen and window sharing on Wayland (WebRTC via xdg-desktop-portal).
    pipewire # libpipewire-0.3.so.0

    # Hardware video decoding/encoding through VA-API.
    libva # libva.so.2, libva-drm.so.2

    # Vulkan loader. Replaces the copy bundled in the tarball, because the
    # Nixpkgs loader also searches the NixOS driver directory.
    vulkan-loader # libvulkan.so.1

    # GPU (OpenGL/EGL via glvnd) and GPU blocklist detection.
    libglvnd # libGL.so.1, libEGL.so.1
    mesa
    pciutils # libpci.so.3

    # GTK 3 UI, file chooser and system notifications.
    gdk-pixbuf
    gtk3 # libgtk-3.so.0, libgdk-3.so.0
    libnotify

    # Fonts and text rendering.
    fontconfig
    freetype

    # Wayland and X11 extras.
    wayland
    libxcursor # libXcursor.so.1, cursor themes under X11

    # Web Speech API (speechSynthesis) through speech-dispatcher.
    speechd-minimal # libspeechd.so.2

    gsettings-desktop-schemas
    libdrm
    zlib
  ];

  runtimeLibraries = linkedLibraries ++ dlopenLibraries;

  # Sonames that must resolve from the wrapper's LD_LIBRARY_PATH. Keep this in
  # sync with the comments above.
  requiredDlopenSonames = [
    "libpulse.so.0"
    "libpipewire-0.3.so.0"
    "libva.so.2"
    "libva-drm.so.2"
    "libvulkan.so.1"
    "libGL.so.1"
    "libEGL.so.1"
    "libpci.so.3"
    "libgtk-3.so.0"
    "libXcursor.so.1"
    "libspeechd.so.2"
  ];
in
pkgs.stdenv.mkDerivation {
  pname = "helium";
  inherit (release) version;
  inherit src;

  strictDeps = true;
  sourceRoot = ".";

  nativeBuildInputs = [
    pkgs.autoPatchelfHook
    pkgs.imagemagick
    pkgs.makeWrapper
    pkgs.wrapGAppsHook3
  ];

  # adwaita-icon-theme provides the icons used by the GTK file chooser;
  # wrapGAppsHook3 adds it to XDG_DATA_DIRS.
  buildInputs = runtimeLibraries ++ [ pkgs.adwaita-icon-theme ];

  # The official archive includes optional Qt input-method shims. Helium itself
  # is Chromium/GTK based, so these optional Sonames are not runtime requirements.
  autoPatchelfIgnoreMissingDeps = [
    "libQt5Core.so.5"
    "libQt5Gui.so.5"
    "libQt5Widgets.so.5"
    "libQt6Core.so.6"
    "libQt6Gui.so.6"
    "libQt6Widgets.so.6"
  ];

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/opt/helium" "$out/bin"

    heliumRoot="$(find . -maxdepth 3 -type f -name helium -printf '%h\n' | head -n1)"
    if [ -z "$heliumRoot" ]; then
      echo "Helium binary not found in the official release archive" >&2
      find . -maxdepth 4 -type f -print >&2
      exit 1
    fi

    cp -a "$heliumRoot/." "$out/opt/helium/"

    # Use the Nixpkgs Vulkan loader instead of the bundled copy, so Vulkan
    # finds the drivers NixOS installs under /run/opengl-driver.
    if [ -e "$out/opt/helium/libvulkan.so.1" ]; then
      rm "$out/opt/helium/libvulkan.so.1"
      ln -s "${lib.getLib pkgs.vulkan-loader}/lib/libvulkan.so.1" "$out/opt/helium/libvulkan.so.1"
    fi

    # GTK keeps its compiled GSettings schemas in a versioned subdirectory
    # rather than in the ordinary share root. The upstream binary does not
    # know the Nix store layout, so expose that directory explicitly. Without
    # it GTK aborts as soon as the file chooser settings are read.
    #
    # makeShellWrapper is used on purpose: wrapGAppsHook3 turns makeWrapper
    # into the binary wrapper, which cannot expand the NIXOS_OZONE_WL
    # expression below. NIXOS_OZONE_WL=1 is the standard NixOS switch for
    # native Wayland in Chromium-based browsers.
    makeShellWrapper "$out/opt/helium/helium" "$out/bin/helium" \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath runtimeLibraries}" \
      --prefix XDG_DATA_DIRS : "${pkgs.gtk3}/share/gsettings-schemas/gtk+3-${pkgs.gtk3.version}" \
      --prefix PATH : "${
        lib.makeBinPath [
          pkgs.coreutils
          pkgs.xdg-utils
        ]
      }" \
      --set-default CHROME_VERSION_EXTRA nix \
      --add-flags "--disable-breakpad" \
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations --enable-wayland-ime=true}}" \
      --add-flags ${lib.escapeShellArg extraFlags}

    desktopFile="$(find "$out/opt/helium" -maxdepth 4 -type f -name '*.desktop' | head -n1 || true)"
    if [ -n "$desktopFile" ]; then
      install -Dm644 "$desktopFile" "$out/share/applications/helium.desktop"
      substituteInPlace "$out/share/applications/helium.desktop" \
        --replace-warn 'Exec=helium' "Exec=$out/bin/helium"
    fi

    # Upstream ships only a 256 px logo. Smaller sizes are scaled from it, so
    # panels, mixers and notifications get a sharp icon instead of a blurry
    # runtime downscale.
    logo="$out/opt/helium/product_logo_256.png"
    if [ ! -f "$logo" ]; then
      echo "product_logo_256.png not found in the release archive" >&2
      exit 1
    fi
    install -Dm644 "$logo" "$out/share/icons/hicolor/256x256/apps/helium.png"
    for size in 16 24 32 48 64 128; do
      mkdir -p "$out/share/icons/hicolor/''${size}x''${size}/apps"
      magick "$logo" -resize "''${size}x''${size}" \
        "$out/share/icons/hicolor/''${size}x''${size}/apps/helium.png"
    done

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    test -x "$out/bin/helium"
    test -x "$out/opt/helium/helium"
    "$out/bin/helium" --version >/dev/null

    # Every library Helium loads with dlopen() must resolve from the wrapper's
    # library path, otherwise features fail silently at runtime.
    libraryPath="${lib.makeLibraryPath runtimeLibraries}"
    missing=0
    for soname in ${lib.escapeShellArgs requiredDlopenSonames}; do
      found=""
      IFS=: read -ra dirs <<< "$libraryPath"
      for dir in "''${dirs[@]}"; do
        if [ -e "$dir/$soname" ]; then
          found="$dir/$soname"
          break
        fi
      done
      if [ -z "$found" ]; then
        echo "missing runtime library: $soname" >&2
        missing=1
      fi
    done
    [ "$missing" -eq 0 ]

    test -e "$out/opt/helium/libvulkan.so.1"
    test -f "$out/share/applications/helium.desktop"
    for size in 16 24 32 48 64 128 256; do
      test -s "$out/share/icons/hicolor/''${size}x''${size}/apps/helium.png"
    done
    grep -qx 'Icon=helium' "$out/share/applications/helium.desktop"
    runHook postInstallCheck
  '';

  passthru = {
    inherit src;
    updateScript = ./scripts/update.py;
  };

  meta = {
    description = "Fast, private Chromium-based web browser";
    homepage = "https://github.com/imputnet/helium-linux";
    license = with lib.licenses; [
      gpl3Only
      bsd3
    ];
    mainProgram = "helium";
    platforms = builtins.attrNames platforms;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
