# Launching and toggling the special-workspace windows. keybinds.nix binds
# one toggle per app. waybar.nix reuses the volume toggle for a click on the
# volume module.
{ pkgs, palette }:
let
  gtkTty = import ./gtk-tty.nix { inherit pkgs palette; };
  # uwsm-app asks uwsm's resident app daemon for the launch command, which
  # takes ~30ms. `uwsm app` starts a Python process for every launch and
  # takes ~125ms.
  app = cmd: "${pkgs.uwsm}/bin/uwsm-app -- ${pkgs.runtimeShell} -c ${pkgs.lib.escapeShellArg cmd}";

  # A toggle for the special workspace that holds one app's window. The
  # first press launches the app. Later presses show or hide the workspace.
  # Show the workspace before launching, since a non-silent window rule can
  # reveal it as soon as the window maps. One controller waits up to 10s for
  # that window. Further presses update its intent without launching another
  # copy. Reconcile that intent when the window maps or the wait ends.
  mkSpecialToggle =
    {
      class,
      workspace,
      launchCmd,
    }:
    pkgs.writeShellScript "toggle-special-${workspace}" ''
      hyprctl=${pkgs.hyprland}/bin/hyprctl
      jq=${pkgs.jq}/bin/jq
      flock=${pkgs.util-linux}/bin/flock
      window() {
        local json
        json=$($hyprctl clients -j) || return 2
        printf '%s' "$json" | $jq -er --arg c ${pkgs.lib.escapeShellArg class} '
          if type == "array" and all(.[];
            type == "object" and (.class | type) == "string"
            and (.address | type) == "string" and (.address | test("^0x[0-9A-Fa-f]+$")))
          then first(.[] | select(.class == $c) | .address) // ""
          else error("Invalid client list") end' || return 2
      }
      shown() {
        local json name
        json=$($hyprctl monitors -j) || return 2
        name=$(printf '%s' "$json" | $jq -er '
          if type != "array" then error("Invalid monitor list") else
            [.[] | select(.focused == true)]
            | if length == 1 and (.[0].specialWorkspace.name | type) == "string"
              then .[0].specialWorkspace.name else error("Missing focused monitor") end
          end') || return 2
        [ "$name" = ${pkgs.lib.escapeShellArg "special:${workspace}"} ]
      }
      visibility() {
        if shown; then
          echo show
        else
          case $? in
            1) echo hide ;;
            *) return 2 ;;
          esac
        fi
      }
      set_visibility() {
        local current reply attempt
        for attempt in 1 2 3; do
          current=$(visibility) || return 2
          [ "$current" != "$1" ] || return 0
          reply=$($hyprctl dispatch ${pkgs.lib.escapeShellArg "hl.dsp.workspace.toggle_special(${pkgs.lib.generators.toLua { } workspace})"}) || return 2
          [ "$reply" = ok ] || return 2
        done
        current=$(visibility) || return 2
        [ "$current" = "$1" ]
      }

      state="$XDG_RUNTIME_DIR/special-toggle-${workspace}"
      ${pkgs.coreutils}/bin/mkdir -m 700 -p "$state" || exit 1
      # Serialize intent changes separately from the longer window wait.
      # Never block on the launch lock while holding the intent lock.
      exec 8>"$state/intent.lock"
      $flock 8 || exit 1
      exec 9>"$state/launch.lock"
      leader=
      release() {
        [ -z "$leader" ] || $flock -u 9
        $flock -u 8
      }
      trap release EXIT
      if $flock -E 75 -n 9; then
        leader=1
        intent=$(visibility) || exit 1
      else
        [ "$?" = 75 ] || exit 1
        # A non-silent map can reveal a workspace after a press hid it.
        # Toggle the saved intent instead of that transient visibility.
        read -r intent < "$state/intent" || exit 1
      fi
      case "$intent" in
        show) intent=hide ;;
        hide) intent=show ;;
        *) exit 1 ;;
      esac
      address=$(window) || exit 1
      set_visibility "$intent" || exit 1
      printf '%s\n' "$intent" > "$state/intent" || exit 1
      if [ -z "$leader" ] || [ "$intent" = hide ]; then
        exit 0
      fi
      $flock -u 8 || exit 1

      if [ -z "$address" ]; then
        ( trap - EXIT; ${launchCmd} ) 8>&- 9>&- &
      fi

      for _ in $(${pkgs.coreutils}/bin/seq 100); do
        address=$(window) || exit 1
        [ -n "$address" ] && break
        ${pkgs.coreutils}/bin/sleep 0.1
      done
      $flock 8 || exit 1
      read -r intent < "$state/intent" || exit 1
      case "$intent" in
        hide) set_visibility hide || exit 1 ;;
        show)
          current=$(visibility) || exit 1
          if [ -n "$address" ] && [ "$current" = show ]; then
            reply=$($hyprctl dispatch "hl.dsp.focus({ window = \"address:$address\" })") || exit 1
            [ "$reply" = ok ] || exit 1
          fi
          ;;
        *) exit 1 ;;
      esac
    '';

  # The volume mixer, in the rice's GTK theme. Its Wayland app-id is
  # org.pulseaudio.pavucontrol, the name of the application.
  toggleVolume = mkSpecialToggle {
    class = "org.pulseaudio.pavucontrol";
    workspace = "volume";
    launchCmd = app "${gtkTty.wrap pkgs.pavucontrol "pavucontrol"}/bin/pavucontrol";
  };
in
{
  inherit app mkSpecialToggle toggleVolume;
}
