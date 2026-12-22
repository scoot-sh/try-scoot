# `:selkies` variant image: the same scoot desktop streamed by Selkies
# (websockets mode by default) instead of wayvnc + noVNC.
#
# Fresh MIT work for this repo. It reuses the desktop seeding (scoot config,
# bar, foot, launcher, palette look) so the two tags show the same desktop,
# but the streaming stack is Selkies' own Wayland compositor backend with
# scoot nested inside it -- there is no X server, no VNC, and no nginx here:
# Selkies serves its HTTP + WebSocket API itself on one TCP port.
#
# Layers mirror the default image's approach:
# - `selkies-l0`: Selkies + audio daemon only. The compositor comes up empty
#   (no desktop nested yet); the web UI loads and the encoder runs. This is
#   the smallest thing that proves the Selkies pipeline streams.
# - `image-try-scoot-selkies`: L0 + nested scoot + bar + wallpaper daemon +
#   launcher + the default look. The shippable variant.
{
  lib,
  pkgs,
  dockerTools,
  buildEnv,
  runCommand,
  writeShellScriptBin,
  scootPkg,
  scootbgPkg,
  scootbarPkg,
  scootlaunchPkg,
  scootnotifyPkg,
  mocuPkg,
  selkiesStack,
  scootFlake,
  homeManagerFlake,
}: {
  name,
  tag ? "latest",
  title ? "try-scoot",
  withDesktop ? true,
  withLook ? true,
  maxLayers ? 60,
}: let
  tinyLocales = pkgs.glibcLocales.override {allLocales = false;};

  look = import ./look.nix {inherit lib;} {inherit scootFlake;};

  # Same desktop profile as the default image, but without the
  # virtual-keyboard binds flag (Selkies delivers chords through the
  # seat keymap; the flag is a no-op there).
  desktopProfile =
    import ./desktop-profile.nix {inherit lib pkgs scootFlake homeManagerFlake;}
    {withVirtualBinds = false;};

  # Same show_disks fix as the default image: no block devices here.
  btopConfProfileFixed = runCommand "btop-profile.conf" {} ''
    cat ${desktopProfile.btopConfig} > $out
    if grep -q '^show_disks' $out; then
      sed -i 's/^show_disks.*/show_disks = False/' $out
    else
      echo 'show_disks = False' >> $out
    fi
  '';

  basePackages = with pkgs;
    [
      bashInteractive
      coreutils
      findutils
      gnugrep
      gnused
      gawk
      which
      procps
      psmisc
      util-linux
      shadow
      curl
      gnutar
      gzip
      xz
      iproute2
      cacert
      tzdata
      tinyLocales
      glibc.bin
      s6
      execline
      dbus
      xkeyboard_config
      fontconfig
      dejavu_fonts
      # The look's faces (Inter for the bar, JetBrains Mono for foot) and
      # the Nerd symbols font for the bar icons and starship glyphs.
      pkgs.inter
      pkgs.jetbrains-mono
      pkgs.nerd-fonts.symbols-only
      hicolor-icon-theme
      adwaita-icon-theme
      glib
      dconf
      shared-mime-info
      # The Selkies capture backend composites and encodes itself, so unlike
      # the VNC image this variant keeps a GL stack: pixelflux resolves EGL
      # and GBM by soname even when the encoder ends up running on software.
      mesa
      libGL
      libglvnd
      libgbm
      pulseaudio
      selkiesStack.selkies
      foot
      # Show-it-off apps, same as the default image: neovim (unwrapped:
      # the wrapper's providers cost ~190 MB NAR) and btop (the look's
      # btop theme), plus starship and bash-completion.
      pkgs.neovim-unwrapped
      pkgs.btop
      pkgs.starship
      pkgs.bash-completion
    ]
    ++ lib.optionals withDesktop [fuzzel scootbarPkg scootbgPkg scootPkg]
    # Mocu, scoot's default cursor theme since v0.2.1 (see nix/image.nix).
    ++ lib.optionals (withDesktop && withLook) [mocuPkg]
    # Desktop profile packages (binds carry absolute store paths).
    ++ lib.optionals (withDesktop && withLook) desktopProfile.packages;

  rootEnv = buildEnv {
    name = "${name}-root-env";
    paths = basePackages;
    pathsToLink = ["/bin" "/sbin" "/share" "/lib" "/libexec" "/etc"];
    # Same benign-distro-data reasoning as the default image; recorded there.
    ignoreCollisions = true;
  };

  fontsConf = pkgs.makeFontsConf {
    fontDirectories = with pkgs; [dejavu_fonts inter jetbrains-mono nerd-fonts.symbols-only];
  };

  # The wallpaper's file name under /defaults: the look's own format
  # (WebP for afterglow) when the look is on, else the generated PNG.
  wallpaperName =
    if withLook
    then desktopProfile.wallpaperName
    else "wallpaper.png";
  wallpaperFile =
    if withLook
    then desktopProfile.wallpaperFile
    else
      runCommand "try-scoot-wallpaper.png"
      {nativeBuildInputs = [pkgs.python3];} ''
        python3 - "$out" <<'PY'
        import struct, sys, zlib
        out = sys.argv[1]
        w, h = 1280, 800
        r, g, b = 0x1E, 0x1A, 0x2B
        raw = b"".join(b"\x00" + bytes([r, g, b]) * w for _ in range(h))
        def chunk(t, d):
            c = struct.pack(">I", len(d)) + t + d
            return c + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
        png = (b"\x89PNG\r\n\x1a\n"
               + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
               + chunk(b"IDAT", zlib.compress(raw, 9))
               + chunk(b"IEND", b""))
        open(out, "wb").write(png)
        PY
      '';

  scootConfig =
    if withLook
    then desktopProfile.scootConfig
    else
      pkgs.writeText "scoot-config.toml" ''
        [layout]
        default_column_width = 1

        [appearance]
        background_color = "#1e1a2b"
        prefer_no_csd = true

        [output]
        [virtual_input]
        enabled = true
        # NOTE: deliberately no `binds = true` here, unlike nix/image.nix.
        # That flag governs virtual-keyboard input only; the Selkies path
        # delivers remote chords through the compositor seat keymap (real seat
        # input to the nested scoot, not virtual-keyboard), so chords fire
        # regardless and the flag would be a no-op. See docs/selkies.md.

        [wallpaper]
        ${lib.optionalString withDesktop ''            image = "/defaults/wallpaper.png"
                  mode = "fill"''}

        [autostart]
        ${lib.optionalString withDesktop ''          commands = [
                  "spawn scoot-bar-look",
                ]''}

        [binds]
        "alt+Return" = "spawn foot"
        "super+Return" = "spawn foot"
        "alt+t" = "spawn foot"
        "super+t" = "spawn foot"
        "alt+d" = "spawn fuzzel"
        "super+d" = "spawn fuzzel"
        "alt+q" = "close"
        "super+q" = "close"
        "alt+h" = "focus-column left"
        "alt+l" = "focus-column right"
        "super+h" = "focus-column left"
        "super+l" = "focus-column right"
      '';

  barConfig =
    if withLook
    then desktopProfile.barConfig
    else
      pkgs.writeText "scoot-bar.toml" ''
        left = ["workspaces"]
        center = ["clock"]
        right = []

        [bar]
        height = 36

        [colors]
        background = "#1e1a2b"
        foreground = "#e6e1f5"
        accent = "#7c6cf0"

        [clock]
        format = "%H:%M"
      '';

  footConfig =
    if withLook
    then desktopProfile.footConfig
    else
      pkgs.writeText "foot.ini" ''
        font = DejaVu Sans Mono:size=11
        dpi-aware = no

        [colors-dark]
        background = 1e1a2b
        foreground = e6e1f5
      '';

  fuzzelConfig = pkgs.writeText "fuzzel.ini" ''
    [main]
    terminal = foot
    layer = overlay
  '';

  # Same bar face as the default image (the look's Inter; icons from the
  # Nerd symbols fallback in the generated bar.toml).
  barLookWrapper = writeShellScriptBin "scoot-bar-look" ''
    exec ${scootbarPkg}/bin/scootbar daemon --font ${pkgs.inter}/share/fonts/truetype/InterVariable.ttf "$@"
  '';

  # Same tiny bar helpers as the default image (see nix/image.nix).
  barLoad = writeShellScriptBin "scoot-bar-load" ''
    while :; do cut -d' ' -f1 /proc/loadavg; sleep 10; done
  '';
  barCpu = writeShellScriptBin "scoot-bar-cpu" ''
    read -r _ a b c d e f g h _ < /proc/stat
    pt=$((a + b + c + d + e + f + g + h)); pi=$((d + e))
    while :; do
      sleep 10
      read -r _ a b c d e f g h _ < /proc/stat || continue
      t=$((a + b + c + d + e + f + g + h)); i=$((d + e))
      dt=$((t - pt))
      if [ "$dt" -gt 0 ]; then printf '%s%%\n' "$((100 * (dt - (i - pi)) / dt))"; fi
      pt=$t; pi=$i
    done
  '';

  fuzzelLookWrapper = writeShellScriptBin "fuzzel-look" ''
    exec ${pkgs.fuzzel}/bin/fuzzel${look.fuzzelFlags} "$@"
  '';

  wtypeShim = writeShellScriptBin "wtype" ''
    literal=0
    if [ "''${1:-}" = "--" ]; then literal=1; shift; fi
    if [ "$literal" = 0 ]; then
      for arg in "$@"; do
        case "$arg" in
          -*) echo "wtype: unsupported option $arg (scoot shim)" >&2; exit 64 ;;
        esac
      done
    fi
    [ "$#" -gt 0 ] || exit 0
    exec ${scootPkg}/bin/scoot msg type "$*"
  '';

  etcFiles = runCommand "${name}-etc" {} ''
    mkdir -p $out/etc/{pam.d,fonts,ssl/certs}
    cat > $out/etc/passwd <<'PW'
    root:x:0:0:root:/root:/bin/bash
    abc:x:911:911::/config:/bin/bash
    nobody:x:65534:65534:nobody:/nonexistent:/bin/false
    PW
    cat > $out/etc/group <<'GR'
    root:x:0:
    audio:x:29:abc
    video:x:44:abc
    input:x:104:abc
    render:x:105:abc
    abc:x:911:
    nobody:x:65534:
    nogroup:x:65533:
    GR
    cat > $out/etc/shadow <<'SH'
    root:!:19000:0:99999:7:::
    abc:!:19000:0:99999:7:::
    nobody:!:19000:0:99999:7:::
    SH
    cp $out/etc/group $out/etc/gshadow
    sed -i 's/:x:/:!::/' $out/etc/gshadow
    cat > $out/etc/sudoers <<'SD'
    root ALL=(ALL:ALL) ALL
    SD
    for f in sudo other login su; do
      cat > $out/etc/pam.d/$f <<'PAM'
    auth     sufficient pam_permit.so
    account  required   pam_permit.so
    password required   pam_deny.so
    session  required   pam_permit.so
    PAM
    done
    cat > $out/etc/nsswitch.conf <<'NS'
    passwd: files
    group: files
    shadow: files
    hosts: files dns
    NS
    cat > $out/etc/os-release <<'OS'
    NAME="try-scoot"
    ID=nixos
    PRETTY_NAME="try-scoot Selkies variant"
    OS
    cat > $out/etc/profile <<'PR'
    export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    PR
    echo "try-scoot-selkies" > $out/etc/hostname
    cp ${fontsConf} $out/etc/fonts/fonts.conf
    ln -s ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt $out/etc/ssl/certs/ca-bundle.crt
  '';

  skeleton = runCommand "${name}-skeleton" {} ''
    mkdir -p $out/usr $out/lib $out/lib64 $out/defaults $out/etc/s6 $out/usr/local/bin
    ln -s ${rootEnv}/bin     $out/usr/bin
    ln -s ${rootEnv}/sbin    $out/usr/sbin
    mkdir -p $out/usr/share
    for d in ${rootEnv}/share/*; do
      case "$(basename "$d")" in
        man|doc|info|gtk-doc) ;;
        *) ln -s "$d" $out/usr/share/ ;;
      esac
    done
    ln -s ${rootEnv}/lib     $out/usr/lib
    ln -s ${rootEnv}/libexec $out/usr/libexec
    ln -s ${rootEnv}/etc     $out/usr/etc
    ln -s usr/bin            $out/bin
    ln -s usr/sbin           $out/sbin
    for l in ${pkgs.glibc}/lib/ld-linux*; do
      ln -s "$l" $out/lib/; ln -s "$l" $out/lib64/
    done
    mkdir -p $out/run
    cp -r ${../rootfs/defaults}/. $out/defaults/
    cp -r ${../rootfs/selkies/defaults}/. $out/defaults/
    cp ${wallpaperFile} $out/defaults/${wallpaperName}
    ${lib.optionalString (wallpaperName != "wallpaper.png") ''
      # Compat for /config volumes seeded before scoot v0.8.0: their
      # config.toml still names /defaults/wallpaper.png (seed never
      # overwrites). scootbg tells formats apart by content, not name.
      ln -s ${wallpaperName} $out/defaults/wallpaper.png
    ''}
    cp ${scootConfig} $out/defaults/scoot-config.toml
    cp ${barConfig} $out/defaults/bar.toml
    cp ${footConfig} $out/defaults/foot.ini
    cp ${fuzzelConfig} $out/defaults/fuzzel.ini
    ${
      if withLook
      then ''
        cp ${desktopProfile.starshipConfig} $out/defaults/starship.toml
        cp ${desktopProfile.notifyConfig} $out/defaults/notify.toml
        ${lib.optionalString (desktopProfile.launchConfig != null) "cp ${desktopProfile.launchConfig} $out/defaults/launch.toml"}
      ''
      else ''
        cp ${pkgs.writeText "starship.toml" look.starshipText} $out/defaults/starship.toml
      ''
    }
    ${
      if withLook
      then ''
        cp ${desktopProfile.nvimColors} $out/defaults/nvim-colors.lua
        cp ${desktopProfile.nvimPlugin} $out/defaults/nvim-plugin.lua
        cat > $out/defaults/nvim-init.vim <<'VIM'
        " try-scoot nvim defaults (MIT): options only, no colors.
        " Colors follow the look via nvim/colors/scoot-look.lua
        " + nvim/plugin/scoot-look.lua from the desktop profile.
        set termguicolors
        set background=dark
        syntax on
        set number
        set cursorline
        set showmatch
        VIM
        cp ${desktopProfile.mimeApps} $out/defaults/mimeapps.list
        cp ${desktopProfile.editorDesktopEntry} $out/defaults/scoot-editor.desktop
      ''
      else ''
        cp ${pkgs.writeText "init.vim" look.nvimInit} $out/defaults/nvim-init.vim
      ''
    }
    ${
      if withLook
      then ''
        cp ${btopConfProfileFixed} $out/defaults/btop.conf
        mkdir -p $out/defaults/btop-themes
        cp ${desktopProfile.btopTheme} $out/defaults/btop-themes/${desktopProfile.btopThemeNameBase}
      ''
      else ''
        cp ${pkgs.writeText "btop.conf" look.btopConfText} $out/defaults/btop.conf
        mkdir -p $out/defaults/btop-themes
        cp ${pkgs.writeText look.btopThemeName look.btopThemeText} $out/defaults/btop-themes/${look.btopThemeName}
      ''
    }
    mkdir -p $out/usr/local/bin
    ${lib.optionalString withDesktop ''
      cp ${barLookWrapper}/bin/scoot-bar-look $out/usr/local/bin/scoot-bar-look
      cp ${barLoad}/bin/scoot-bar-load $out/usr/local/bin/scoot-bar-load
      cp ${barCpu}/bin/scoot-bar-cpu $out/usr/local/bin/scoot-bar-cpu
      cp ${wtypeShim}/bin/wtype $out/usr/local/bin/wtype
      chmod +x $out/usr/local/bin/scoot-bar-look $out/usr/local/bin/scoot-bar-load $out/usr/local/bin/scoot-bar-cpu $out/usr/local/bin/wtype
    ''}
    mkdir -p $out/usr/share/doc/nerd-fonts
    cp ${../rootfs/defaults/OFL.txt} $out/usr/share/doc/nerd-fonts/OFL.txt
    ${lib.optionalString withLook ''
      # The wallpaper is CC BY 4.0: its attribution ships in the image.
      mkdir -p $out/usr/share/doc/scoot-wallpaper
      cp ${look.wallpaperCreditsFile} $out/usr/share/doc/scoot-wallpaper/credits.json
      cp ${pkgs.writeText "CREDITS" look.wallpaperCreditText} $out/usr/share/doc/scoot-wallpaper/CREDITS
    ''}
    ${lib.optionalString (withDesktop && withLook) ''
      cp ${fuzzelLookWrapper}/bin/fuzzel-look $out/usr/local/bin/fuzzel-look
      chmod +x $out/usr/local/bin/fuzzel-look
    ''}
    cp -r ${../rootfs/selkies/s6}/. $out/etc/s6/
    chmod -R u+w $out/etc/s6
    ${lib.optionalString (!withDesktop) ''
      rm -rf $out/etc/s6/service/de
    ''}
    cp ${../rootfs/init} $out/init
    chmod +x $out/init $out/defaults/*.sh
    find $out/etc/s6 -name run -exec chmod +x {} +
  '';

  imageEnv =
    [
      "PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
      "HOME=/config"
      "TITLE=${title}"
      "LANG=en_US.UTF-8"
      "LOCALE_ARCHIVE=${tinyLocales}/lib/locale/locale-archive"
      "TZDIR=${pkgs.tzdata}/share/zoneinfo"
      "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
      "XDG_DATA_DIRS=/usr/share"
      "FONTCONFIG_FILE=/etc/fonts/fonts.conf"
      "XKB_CONFIG_ROOT=${pkgs.xkeyboard_config}/share/X11/xkb"
      "XDG_CURRENT_DESKTOP=scoot"
      "XDG_SESSION_TYPE=wayland"
      "GDK_BACKEND=wayland"
      "TERMINAL=foot"
      "EDITOR=nvim"
      "VISUAL=nvim"
      "PULSE_SERVER=unix:/run/pulse/native"
      "SELKIES_UI_TITLE=try-scoot"
    ]
    ++ lib.optionals (withDesktop && withLook) [
      "XCURSOR_THEME=${look.cursor.name}"
      "XCURSOR_SIZE=${toString look.cursor.size}"
    ];
in
  dockerTools.buildLayeredImage {
    inherit name tag maxLayers;
    created = "2026-01-01T00:00:00Z";
    contents = [skeleton etcFiles];
    extraCommands = ''
      mkdir -p tmp config run var/tmp
      chmod 1777 tmp var/tmp
    '';
    fakeRootCommands = ''
      for f in etc/passwd etc/group etc/shadow etc/gshadow; do
        target="$(readlink -f "$f")"
        rm -f "$f"
        cp "$target" "$f"
        chown 0:0 "$f"
      done
      chmod 0644 etc/passwd etc/group
      chmod 0640 etc/shadow etc/gshadow
      chown 911:911 config
    '';
    config = {
      Cmd = ["/init"];
      Env = imageEnv;
      ExposedPorts = {
        "8080/tcp" = {};
      };
      Volumes = {"/config" = {};};
      WorkingDir = "/config";
      Labels = {
        "org.opencontainers.image.title" = title;
        "org.opencontainers.image.description" = "Minimal scoot desktop in the browser via Selkies (nested scoot + software H.264)";
        "org.opencontainers.image.source" = "https://github.com/scoot-sh/try-scoot";
      };
    };
  }
