# The login screen and lock screen theme. greetd runs ly-lock as the greeter,
# which draws ly's screen from /etc/ly/config.ini. The greeter sits in a bare
# Hyprland that applies the same CRT shader as the desktop (crt.frag). greetd
# starts the session itself once ly-lock exits, so nothing has to hand the
# screen over.
#
# The compositor and ly-lock run as the unprivileged greeter user. The
# compositor has no binds and no windows besides ly-lock.
#
# The launcher starts ly-lock itself. ly-lock creates a marker file when
# greetd accepts the login. Without the marker, the launcher falls back to
# agreety, so a broken compositor still leaves a way to log in. With it, the
# launcher exits 0 and greetd starts the session.
{
  config,
  lib,
  pkgs,
  palette,
  ...
}:
let
  cfg = config.desktop.greeter;
  crt = import ../home/crt-control.nix { inherit pkgs; };

  # The config file ly-lock reads. The greeter and the lock screen draw ly's
  # screen from it. Only the keys ly-lock reads are set. The rest keep
  # ly-lock's defaults.
  lyConfig = (pkgs.formats.iniWithGlobalSection { }).generate "config.ini" {
    globalSection = {
      # ly's own compiled defaults are already white-on-default/bold-red-error;
      # declared explicitly so the palette is documented, not inherited.
      bg = "0x00000000";
      fg = "0x00${lib.toUpper palette.bare.border}";
      border_fg = "0x00${lib.toUpper palette.bare.border}";
      error_bg = "0x00000000";
      error_fg = "0x01${lib.toUpper palette.bare.alert}";
      # The one deliberate exception to this rice's no-animation rule.
      animation = "plankton";
      hide_borders = false;
      blank_box = true;
      # Matches waybar's clock format.
      clock = "%a %d %b  %H:%M";
      tty = 1;
      path = "/run/current-system/sw/bin";
      shutdown_cmd = "/run/current-system/systemd/bin/systemctl poweroff";
      restart_cmd = "/run/current-system/systemd/bin/systemctl reboot";
      waylandsessions = "${config.services.displayManager.sessionData.desktops}/share/wayland-sessions";
      brightness_up_cmd = "${lib.getExe pkgs.brightnessctl} -q -n s +10%";
      brightness_down_cmd = "${lib.getExe pkgs.brightnessctl} -q -n s 10%-";
    };
  };

  sessionData = config.services.displayManager.sessionData;
  # What hyprland-uwsm.desktop runs, behind the same wrapper ly used.
  sessionCmd = "${sessionData.wrapper} ${lib.getExe config.programs.uwsm.package} start -e -D Hyprland hyprland.desktop";

  kiosk = pkgs.writeText "greeter-hyprland.lua" ''
    -- Scale 1, as in the session, so the cell grid keeps the console's size.
    hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })

    hl.config({
      decoration = {
        rounding = 0,
        blur = { enabled = false },
        screen_shader = "${crt.shader}",
      },
      -- The shader's rolling line needs a frame every refresh.
      debug = { vfr = false, damage_tracking = 0 },
      animations = { enabled = false },
      general = { border_size = 0, gaps_in = 0, gaps_out = 0 },
      input = { kb_layout = "us" },
      cursor = { inactive_timeout = 1 },
      misc = { disable_hyprland_logo = true, force_default_wallpaper = 0 },
      -- The greeter's home is /var/empty, so Hyprland cannot remember that
      -- it showed the news.
      ecosystem = { no_update_news = true, no_donation_nag = true },
    })
  '';

  userFlag = lib.optionalString (cfg.user != null) "--user ${lib.escapeShellArg cfg.user} ";

  launcher = pkgs.writeShellScript "greeter-launcher" ''
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.gnugrep
        pkgs.util-linux
        config.programs.ly-lock.package
        config.programs.hyprland.package
      ]
    }
    done="$XDG_RUNTIME_DIR/ly-lock.done"
    rm -f "$done"

    # Its own process group, so the whole compositor can be stopped at once.
    setsid start-hyprland -- -c ${kiosk} &
    compositor=$!

    stop_compositor() {
      kill -TERM -- "-$compositor" 2>/dev/null
      ( sleep 3; kill -KILL -- "-$compositor" 2>/dev/null ) &
      watchdog=$!
      wait "$compositor" 2>/dev/null
      kill "$watchdog" 2>/dev/null
      kill -KILL -- "-$compositor" 2>/dev/null
    }

    socket=
    for _ in $(seq 150); do
      kill -0 "$compositor" 2>/dev/null || break
      socket=$(ls "$XDG_RUNTIME_DIR" | grep -E '^wayland-[0-9]+$' | head -n 1)
      [ -n "$socket" ] && break
      sleep 0.1
    done

    if [ -n "$socket" ] && kill -0 "$compositor" 2>/dev/null; then
      WAYLAND_DISPLAY=$socket ly-lock --greeter ${userFlag}\
        --session-desktop hyprland-uwsm \
        --session-cmd '${sessionCmd}' \
        --done-file "$done"
    fi

    stop_compositor

    [ -e "$done" ] && exit 0
    exec ${pkgs.greetd}/bin/agreety --cmd '${sessionCmd}'
  '';
in
{
  options.desktop.greeter = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable the CRT-shaded ly-lock greetd greeter and lock screen theme.";
    };
    user = lib.mkOption {
      type = lib.types.nullOr lib.types.nonEmptyStr;
      default = null;
      description = "Default login username prefilled by ly-lock.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.displayManager = {
      defaultSession = "hyprland-uwsm";
      sddm.enable = false;
    };

    environment.etc."ly/config.ini".source = lyConfig;

    # Installs ly-lock and its PAM service.
    programs.ly-lock.enable = true;

    services.greetd = {
      enable = true;
      settings.default_session.command = "${launcher}";
    };
  };
}
