# Desktop config from the real `programs.scoot.desktop` profile.
#
# Evaluates a home-manager configuration at build time (home-manager
# follows nixpkgs; scoot's `homeModules` from the scoot flake input)
# with the session look (nix/look.nix) and container-appropriate slots, then
# exposes the generated files for the image's /defaults seeding.
#
# Slots that need systemd/hardware are off: idle/lock/mediaInhibit
# (a demo must never lock or blank; no swayidle/swaylock in the
# image), audio, network/Bluetooth pickers, power, clipboard (would
# pull wl-clipboard + perl), capture, displays, nightlight,
# automount, auth/secrets. Input method stays opt-in (off).
#
# Kept on: launcher (scootlaunch, no daemon), notifications
# (scootnotify config; the daemon starts via s6 only if it runs
# headless without systemd), theme (foot/starship/btop files),
# terminal, bar (via scootbar module), wallpaper, keys.
#
# Container-specific overrides (not in the profile): virtual_input
# for remote binds, and the first-run autostart columns (foot, btop).
# Takes `withVirtualBinds`: true for the VNC image (remote chords
# through virtual-keyboard), false for Selkies (seat keymap; the flag
# is a no-op there).
{
  lib,
  pkgs,
  scootFlake,
  homeManagerFlake,
}: {withVirtualBinds ? true}: let
  hmLib = homeManagerFlake.lib.homeManagerConfiguration;
  # Look values for static theming (appearance, wallpaper): the
  # profile's runtime look layer needs `scoot look sync` + catalog,
  # which the container does not run. Bake the look's own values
  # into the generated config instead, read live from the scoot
  # flake so the bump moves them. Binds/autostart/virtual_input
  # still come from the profile below.
  look = import ./look.nix {inherit lib;} {inherit scootFlake;};
  # The look's own bar tokens (`[apps.scootbar]` in look.toml, dotted
  # keys like "bar.padding"), applied here the way the runtime look layer
  # would: the container runs no `scoot look sync`.
  barTokens = look.manifest.apps.scootbar or {};
  barToken = key: fallback: barTokens.${key} or fallback;
  # Manifest tables `render_scoot`/`render_bar` read (see below).
  lookShape = look.manifest.shape or {};
  lookWall = look.manifest.wallpaper or {};
  lookEffects = look.manifest.effects or {};
  cursorAccent = (look.manifest.cursor or {}).accent or look.manifest.palette.focus;
  # `pt_to_px` in scoot-look: floor((pt * 4 + 1) / 3), clamped 1..256.
  ptToPx = pt: let
    px = builtins.floor ((pt * 4.0 + 1.0) / 3.0);
  in
    lib.max 1 (lib.min 256 px);
  # Icons for the two container-only modules (the look ships none for
  # them): Material Design glyphs from the Nerd symbols font, the ones
  # scoot's retired ginger-night bar used. Decoded through TOML so the
  # `\U` escapes become the characters.
  containerIcons = builtins.fromTOML ''
    load = "\U000F061A"
    cpu = "\U000F0EE0"
  '';
  hmConfig = hmLib {
    inherit pkgs;
    modules = [
      scootFlake.homeModules.scoot
      scootFlake.homeModules.scootbar
      {
        home.username = "abc";
        home.homeDirectory = "/config";
        home.stateVersion = "26.05";
        programs.home-manager.enable = false;
        # No XDG user dirs in the container (avoids perl/xdg-utils
        # closure growth; the image seeds only what scoot reads).
        xdg.userDirs.enable = false;

        programs.scoot.enable = true;
        programs.scoot.desktop.enable = true;
        programs.scoot.look = look.name;
        # Only the demo look in the image (default is every shipped
        # look; the others would ride the closure for nothing).
        programs.scoot.looks = [look.name];

        # Bar modules for the container: the look's own arrangement
        # (workspaces, minimap and window title left; the clock last on
        # the right) where a container can back it. Volume/battery need a
        # sound server or hardware that is not here, so the two
        # command-fed modules (load, cpu) stand in for them.
        # Static theming from the look's own files (no runtime layer
        # in the container): colors, shape, opacity and icons baked
        # here, following the scoot bump via nix/look.nix.
        programs.scootbar.enable = true;
        programs.scootbar.systemd.enable = false;
        programs.scootbar.settings = {
          left = ["workspaces" "minimap" "window-title"];
          center = [];
          right = ["load" "cpu" "network" "clock"];
          bar =
            {
              inherit (look.barExample.bar) height margin radius;
              opacity = look.manifest.opacity.bar;
              padding = barToken "bar.padding" 10;
              spacing = barToken "bar.spacing" 8;
              shadow = barToken "bar.shadow" (lookEffects.shadow or "none");
              font-weight = look.manifest.fonts.ui-weight or 400;
              # `render_bar`'s font size and popup motion from the look.
              font-size = ptToPx (look.manifest.fonts.size or 10.0);
            }
            // lib.optionalAttrs (lookEffects ? motion) {inherit (lookEffects) motion;}
            // lib.optionalAttrs (lookEffects ? motion-duration-ms) {inherit (lookEffects) motion-duration-ms;}
            // lib.optionalAttrs (lookEffects ? motion-bounce) {inherit (lookEffects) motion-bounce;}
            // lib.optionalAttrs (lookEffects ? fill) {inherit (lookEffects) fill;}
            // {
              # The look's UI face (Inter, instanced at the look's weight);
              # it has no icon glyphs (see the look's bar.toml), so the Nerd
              # symbols font carries the module icons. The image's
              # `scoot-bar-look` wrapper passes the same face.
              font = "${pkgs.inter}/share/fonts/truetype/InterVariable.ttf";
              fallback-fonts = ["${pkgs.nerd-fonts.symbols-only}/share/fonts/truetype/NerdFonts/Symbols/SymbolsNerdFont-Regular.ttf"];
            };
          colors = {
            inherit (look.look.barColors) background foreground accent dim urgent;
            hover = look.look.barColors.hover or look.look.barColors.accent;
          };
          workspaces = {
            pill-shape = barToken "workspaces.pill-shape" look.barExample.workspaces.pill-shape;
            pill-inset = look.barExample.workspaces.pill-inset;
            item-gap = barToken "workspaces.item-gap" 1;
            inactive-color = barToken "workspaces.inactive-color" look.look.barColors.dim;
          };
          window-title = {
            inherit (look.barExample."window-title") show-app-id max-width;
          };
          clock = {
            inherit (look.barExample.clock) format;
          };
          exec.load = {
            command = ["/usr/local/bin/scoot-bar-load"];
            icon = containerIcons.load;
            placeholder = "...";
          };
          exec.cpu = {
            command = ["/usr/local/bin/scoot-bar-cpu"];
            icon = containerIcons.cpu;
            placeholder = "...";
          };
          network = {
            inherit (look.barExample.network) icon-wifi icon-ethernet show-text;
          };
        };

        # No lock or blanking in the demo.
        programs.scoot.desktop.idle.enable = false;
        programs.scoot.desktop.idle.lock.enable = false;
        programs.scoot.desktop.idle.mediaInhibit.enable = false;

        # No hardware/systemd services in the container.
        programs.scoot.desktop.audio.enable = false;
        programs.scoot.desktop.apps.network.enable = false;
        programs.scoot.desktop.apps.bluetooth.enable = false;
        programs.scoot.desktop.power.enable = false;
        programs.scoot.desktop.clipboard.enable = false;
        programs.scoot.desktop.capture.enable = false;
        programs.scoot.desktop.displays.enable = false;
        programs.scoot.desktop.nightlight.enable = false;
        programs.scoot.desktop.automount.enable = false;
        programs.scoot.desktop.auth.enable = false;
        programs.scoot.desktop.secrets.enable = false;
        programs.scoot.desktop.inputMethod.enable = false;
        # Terminal stays (foot); no file manager in the image.
        programs.scoot.desktop.apps.fileManager.enable = false;

        # No GTK/Qt theming in the container (no GTK/Qt apps ship
        # here; foot/btop are terminal, nvim is terminal too but its
        # colorscheme follows the look). Keeps qt6ct/adwaita-qt
        # out of the closure; foot/starship/btop/nvim theming stays on
        # via the theme module's terminal/shell/monitor/editor leaves.
        programs.scoot.desktop.theme.targets.gtk.enable = false;
        programs.scoot.desktop.theme.targets.qt.enable = false;

        # nvim is the image's default editor (EDITOR/VISUAL, text/plain
        # via the profile, colorscheme following the look): link the
        # look's colorscheme and select it (no programs.neovim in the
        # container, so the selection lands).
        programs.scoot.desktop.theme.targets.editor.nvim.enable = true;
        programs.scoot.desktop.apps.editor.default = "nvim";
        # Keep the image lean: the profile default is wrapped neovim
        # (perl/python providers, ~190 MB NAR for nothing a plugin-free
        # config can use); the image already ships neovim-unwrapped.
        programs.scoot.desktop.apps.editor.package = pkgs.neovim-unwrapped;

        # Launcher via fuzzel (not the profile's default scootlaunch):
        # fuzzel carries the look's colors as CLI flags (static,
        # no runtime look layer needed), while scootlaunch themes
        # through the runtime layer the container does not run.
        # One-line override, same binds.
        programs.scoot.desktop.launcher.daemon = "fuzzel";

        # Container overrides: remote binds + first-run columns.
        programs.scoot.settings.virtual_input.enabled = true;
        programs.scoot.settings.virtual_input.binds = withVirtualBinds;
        programs.scoot.settings.autostart.commands = [
          "spawn scoot-bar-look"
          "spawn foot"
          "spawn foot btop"
        ];

        # Static look (no runtime `scoot look sync` in the container):
        # appearance, wallpaper and layout baked from the look's own
        # files (via nix/look.nix, following the scoot bump).
        # Binds/autostart above still come from the profile.
        programs.scoot.settings.layout = look.scootExample.layout;
        programs.scoot.settings.animation = look.scootExample.animation;
        programs.scoot.settings.appearance =
          {
            background_color = look.look.appearance.background_color;
            corner_radius = look.manifest.shape.radius;
            focus_ring_width = look.manifest.shape.ring-width;
            focus_ring_inactive_width = look.manifest.shape.ring-inactive-width;
            focus_ring_active_color = look.look.appearance.focus_ring_active_color;
            focus_ring_inactive_color = look.look.appearance.focus_ring_inactive_color;
            cursor_theme = look.cursor.name;
            cursor_size = look.cursor.size;
            prefer_no_csd = true;
          }
          # What scoot-look's `render_scoot` adds from the look
          # (crates/scoot-look/src/render.rs in scoot v0.8.0): the ring's
          # app tint and glow only where the look sets them, and the cursor
          # fill, which defaults to the palette's focus color and is left
          # out for "none".
          // lib.optionalAttrs (lookShape ? ring-tint) {focus_ring_app_tint = lookShape.ring-tint;}
          // lib.optionalAttrs (lookShape ? ring-glow) {focus_ring_glow = lookShape.ring-glow;}
          // lib.optionalAttrs (cursorAccent != "none") {cursor_color = cursorAccent;};
        # The wallpaper as `render_scoot` writes it: transition (default
        # "none") and its tunables, the tunables as strings.
        programs.scoot.settings.wallpaper =
          {
            image = "/defaults/${look.wallpaperName}";
            mode = lookWall.mode or "fill";
            fill = lookWall.fill or look.look.barColors.background;
            transition = lookWall.transition or "none";
          }
          // lib.optionalAttrs (lookWall ? duration-ms) {duration-ms = toString lookWall.duration-ms;}
          // lib.optionalAttrs (lookWall ? position) {inherit (lookWall) position;}
          // lib.optionalAttrs (lookWall ? feather) {feather = toString lookWall.feather;}
          // lib.optionalAttrs (lookWall ? glow) {inherit (lookWall) glow;};
        programs.scoot.settings.binds = {
          "alt+Return" = "spawn foot";
          "super+Return" = "spawn foot";
          "alt+t" = "spawn foot";
          "super+t" = "spawn foot";
          "alt+q" = "close";
          "super+q" = "close";
          "alt+h" = "focus-column left";
          "alt+l" = "focus-column right";
          "super+h" = "focus-column left";
          "super+l" = "focus-column right";
        };

        # No hardware keys in the container: drop the tools (keeps the
        # closure lean: no wireplumber/playerctl/brightnessctl) and the
        # binds (a demo must never lock; no locker in the image).
        programs.scoot.desktop.keys.brightnessPackage = null;
        programs.scoot.desktop.keys.volumePackage = null;
        programs.scoot.desktop.keys.mediaPackage = null;
        programs.scoot.desktop.keys.binds.brightnessUp.enable = false;
        programs.scoot.desktop.keys.binds.brightnessDown.enable = false;
        programs.scoot.desktop.keys.binds.volumeUp.enable = false;
        programs.scoot.desktop.keys.binds.volumeDown.enable = false;
        programs.scoot.desktop.keys.binds.volumeMute.enable = false;
        programs.scoot.desktop.keys.binds.micMute.enable = false;
        programs.scoot.desktop.keys.binds.mediaPlay.enable = false;
        programs.scoot.desktop.keys.binds.mediaPause.enable = false;
        programs.scoot.desktop.keys.binds.mediaStop.enable = false;
        programs.scoot.desktop.keys.binds.mediaNext.enable = false;
        programs.scoot.desktop.keys.binds.mediaPrev.enable = false;
        programs.scoot.desktop.keys.binds.lock.enable = false;
      }
    ];
  };
  cfg = hmConfig.config;
  # Helper: resolve an xdg.configFile entry to a store path, whether
  # it was set via `source` or `text`.
  fileOf = name: fallback: let
    entry = cfg.xdg.configFile.${name} or null;
  in
    if entry == null
    then fallback
    else if entry.source or null != null
    then entry.source
    else if entry.text or null != null
    then pkgs.writeText name entry.text
    else fallback;
  # Helper for xdg.dataFile entries (the editor desktop entry).
  dataFileOf = name: fallback: let
    entry = cfg.xdg.dataFile.${name} or null;
  in
    if entry == null
    then fallback
    else if entry.source or null != null
    then entry.source
    else if entry.text or null != null
    then pkgs.writeText (baseNameOf name) entry.text
    else fallback;
  # btop theme lives under btop/themes/<name>; find it.
  btopThemeName = let
    names = builtins.filter (n: lib.hasPrefix "btop/themes/" n) (builtins.attrNames cfg.xdg.configFile);
  in
    if names == []
    then null
    else builtins.head names;
  # Look catalog for the runtime layer (`scoot look sync`): the
  # declared default plus the linked looks/rendered trees. The
  # container seeds these into /config and runs `scoot look sync`
  # at startup (no home-manager activation in the image).
  lookDefault = fileOf "scoot/look-default" null;
  lookData = cfg.xdg.dataFile or {};
in {
  inherit hmConfig;
  inherit lookDefault lookData;
  # Packages the profile installs (launcher script, notification
  # daemon, terminal, etc.): included in the image closure so the
  # absolute store paths in the generated binds resolve. Filtered to
  # keep the image lean: drop home-manager infrastructure (man-db,
  # manpage, session vars, mime/fontconfig dummies) and theming for
  # toolkits with no apps in the image (qt6ct, adwaita-qt: no GTK/Qt
  # apps ship here). xdg-utils (perl) stays out the same way
  # wl-clipboard does: nothing in the container reads it.
  packages = builtins.filter (p: let
    n = p.pname or p.name or "";
  in
    !(lib.elem n [
      "man-db"
      "home-configuration-reference-manpage"
      "hm-session-vars.sh"
      "dummy-xdg-mime-dirs1"
      "dummy-xdg-mime-dirs2"
      "dummy-fc-dir1"
      "dummy-fc-dir2"
      "xdg-utils"
      "xdg-user-dirs"
      "qt6ct"
      "adwaita-qt"
    ]))
  cfg.home.packages;
  # The generated files the image seeds into /defaults.
  scootConfig = fileOf "scoot/config.toml" null;
  barConfig = fileOf "scoot/bar.toml" null;
  footConfig = fileOf "foot/foot.ini" null;
  starshipConfig = fileOf "starship.toml" null;
  btopConfig = fileOf "btop/btop.conf" null;
  btopTheme =
    if btopThemeName == null
    then null
    else fileOf btopThemeName null;
  btopThemeNameBase =
    if btopThemeName == null
    then null
    else baseNameOf btopThemeName;
  launchConfig = fileOf "scoot/launch.toml" null;
  notifyConfig = fileOf "scoot/notify.toml" null;
  # nvim look leaf from the profile (v0.6.1+): the colorscheme link
  # (always with the editor target on) and the plugin select (with
  # targets.editor.nvim.enable). Replaces the hand-written init colors.
  nvimColors = fileOf "nvim/colors/scoot-look.lua" null;
  nvimPlugin = fileOf "nvim/plugin/scoot-look.lua" null;
  # text/plain association via the profile (editor.default): mimeapps
  # list + terminal desktop entry running foot -e <editor>.
  mimeApps = fileOf "mimeapps.list" null;
  editorDesktopEntry = dataFileOf "applications/scoot-editor.desktop" null;
  # Wallpaper file from the look (store path, not generated).
  inherit (look) wallpaperFile wallpaperName;
  # For assertions: no idle/lock packages in the closure.
  hasSwayidle = builtins.elem "swayidle" (map (p: p.pname or p.name or "") cfg.home.packages);
}
