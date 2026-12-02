# Session lock (hypridle) and animated live wallpapers driven by ly-lock.
# Active whenever the host enables programs.ly-lock (via nixosModules.default).
{
  config,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  enabled = osConfig.programs.ly-lock.enable or false;
  lyLock = osConfig.programs.ly-lock.package;
  liveScenes = [
    "colormix"
    "doom"
    "gameoflife"
    "matrix"
    "plankton"
    "tokyo"
  ];
  lyLockPreviews = pkgs.runCommand "ly-lock-previews" { nativeBuildInputs = [ lyLock ]; } ''
    mkdir -p "$out"
    ${lib.concatMapStringsSep "\n" (scene: ''
      ly-lock --no-user-config --animation ${scene} --bare --screenshot "$out/${scene}.png"
    '') liveScenes}
  '';
  lyLockSync = pkgs.writeShellScript "ly-lock-sync" ''
    live="${config.xdg.stateHome}/wallpaper/live"
    [ -s "$live" ] || exit 0
    scene=$(${pkgs.coreutils}/bin/cat "$live")
    cfg="${config.xdg.configHome}/ly-lock/config.ini"
    ${pkgs.coreutils}/bin/mkdir -p "$(${pkgs.coreutils}/bin/dirname "$cfg")"
    tmp=$(${pkgs.coreutils}/bin/mktemp "$cfg.XXXXXX")
    printf 'animation = %s\n' "$scene" > "$tmp"
    ${pkgs.coreutils}/bin/mv -f "$tmp" "$cfg"
  '';
in
{
  config = lib.mkIf enabled {
    desktop = {
      liveWallpapers = map (scene: {
        name = scene;
        preview = "${lyLockPreviews}/${scene}.png";
        command = "${lyLock}/bin/ly-lock --wallpaper --animation ${scene}";
      }) liveScenes;
      wallpaperHooks = [ lyLockSync ];
    };

    services.hypridle = {
      enable = true;
      settings = {
        general = {
          lock_cmd = "${lyLock}/bin/ly-lock";
          before_sleep_cmd = "${pkgs.systemd}/bin/loginctl lock-session";
        };
        listener = [
          {
            timeout = 600;
            on-timeout = "${pkgs.systemd}/bin/loginctl lock-session";
          }
        ];
      };
    };

    wayland.windowManager.hyprland.settings.config.misc.allow_session_lock_restore = true;
  };
}
