# The session look's data, read live from the scoot flake input.
#
# try-scoot shows scoot's default look: `afterglow` since scoot v0.8.0
# (which retired ginger-night and the other four original looks). This is
# the single place the image names it and reads it from: the shipped look
# in `looks/afterglow/look.toml` (palette, shape, opacity, the
# `[apps.scootbar]` bar tokens and the wallpaper store path, via
# `nix/lib/look-shipped.nix` plus the manifest itself for the keys that
# helper does not carry), the example `bar.toml` for the bar's geometry
# and icons, the example `scoot.toml` for layout and animation, the fuzzel
# CLI theme function, and the shared cursor. Bumping the `scoot` flake input
# moves all of these together; nothing here hand-copies a color.
#
# Takes `lib` (nixpkgs lib) and the scoot flake (`scootFlake.outPath` is its
# source tree). Returns the look plus small derivations of it. The nvim
# colors below are only the L0/L1 fallback (no look): the look image seeds
# the profile's `nvim/colors/scoot-look.lua` + `nvim/plugin/scoot-look.lua`
# instead (see nix/desktop-profile.nix).
{lib}: {scootFlake}: let
  name = "afterglow";
  scootSrc = scootFlake.outPath;
  lookShipped = import "${scootSrc}/nix/lib/look-shipped.nix" {inherit lib;};
  look = lookShipped.looks.${name};
  # The raw manifest, for what `look-shipped.nix` does not carry (shape,
  # opacity, the bar's `[apps.scootbar]` tokens, terminal colors).
  manifest = builtins.fromTOML (builtins.readFile "${scootSrc}/looks/${name}/look.toml");
  barExample = builtins.fromTOML (builtins.readFile "${scootSrc}/docs/examples/${name}/bar.toml");
  scootExample = builtins.fromTOML (builtins.readFile "${scootSrc}/docs/examples/${name}/scoot.toml");
  fuzzelThemeFn = import "${scootSrc}/nix/modules/fuzzel-theme.nix" {inherit lib;};
  wallpaperCredits = builtins.fromJSON (builtins.readFile "${scootSrc}/looks/${name}/credits.json");
in {
  inherit name look manifest barExample scootExample;
  cursor = lookShipped.cursor;
  fuzzelFlags = fuzzelThemeFn look;
  # The session wallpaper: the look's own file (`looks/afterglow/
  # wallpaper.webp`). It is third-party art, not MIT like the rest of the
  # look: ESO/M. Kornmesser, "Artist's impression of the planet orbiting
  # Proxima Centauri", CC BY 4.0, cropped, mirrored and resized by scoot
  # (https://www.eso.org/public/images/eso1629a/). Referenced, not vendored,
  # so a scoot bump moves it; the `look-no-third-party` check pins
  # name+sha256 so any other image fails.
  wallpaperFile = look.wallpaper.image;
  # CC BY 4.0 attribution travels with the images: the look's credit line
  # and license link as text, and scoot's full record of the artwork.
  wallpaperCreditsFile = "${scootSrc}/looks/${name}/credits.json";
  wallpaperCreditText = ''
    ${lib.concatStringsSep "\n" manifest.credits}
    License: ${wallpaperCredits.licenseUrl}
    Details: credits.json, beside this file.
  '';
  wallpaperName = baseNameOf look.wallpaper.image;
  # Starship prompt and btop setup, read live from the look's own files so a
  # scoot bump moves them with the palette (registry paths, not copies).
  starshipText = builtins.readFile look.appFiles.starship;
  btopConfText = builtins.readFile look.appFiles.btopConf;
  btopThemeText = builtins.readFile look.appFiles.btopTheme;
  # The file name the look's btop.conf `color_theme` resolves to.
  btopThemeName = baseNameOf look.appFiles.btopTheme;
  # Neovim fallback for the L0/L1 diet steps (no look): generated from the
  # look's palette so the lean images still carry the look's hues. The look
  # image does NOT use this: it seeds the profile's nvim leaf (colorscheme +
  # plugin select) instead.
  nvimInit = ''
    " try-scoot nvim defaults (MIT): ${name} palette, no plugins.
    set termguicolors
    set background=dark
    syntax on
    set number
    set cursorline
    set showmatch
    hi Normal guibg=${look.barColors.background} guifg=${look.barColors.foreground}
    hi Comment guifg=${look.barColors.dim}
    hi LineNr guifg=${look.barColors.dim}
    hi CursorLineNr guifg=${look.barColors.hover or look.barColors.accent}
    hi CursorLine guibg=${builtins.head manifest.terminal.colors}
    hi StatusLine guibg=${look.barColors.accent} guifg=${look.barColors.background}
    hi StatusLineNC guibg=${look.barColors.dim} guifg=${look.barColors.background}
    hi Visual guibg=${look.barColors.hover or look.barColors.accent} guifg=${look.barColors.background}
    hi Search guibg=${look.barColors.hover or look.barColors.accent} guifg=${look.barColors.background}
    hi ErrorMsg guifg=${look.barColors.urgent}
  '';
}
