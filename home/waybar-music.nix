# Bottom-bar MPD/rmpc music status module, enabled automatically when rmpc is
# configured.
{
  config,
  lib,
  osConfig,
  pkgs,
  palette,
  ...
}:
let
  scripts = import ./status-scripts.nix { inherit pkgs osConfig palette; };
  inherit (scripts) barHelpers statPath;
  rmpc = "${config.programs.rmpc.package}/bin/rmpc";
  musicStatus = pkgs.writeShellScript "waybar-music" ''
    export PATH=${statPath}
    ${barHelpers}

    clock() {
      awk -v s="$1" 'BEGIN { printf "%d:%02d", s / 60, s % 60 }'
    }

    shorten() {
      jq -rn --arg s "$1" --argjson n "$2" \
        '$s | (if length > $n then .[:$n - 1] + "~" else . end) | gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;")'
    }

    while :; do
      if status=$(${rmpc} status 2>/dev/null) && [ -n "$status" ]; then
        state=$(printf '%s' "$status" | jq -r '.state // ""')
        song=$(${rmpc} song 2>/dev/null)
        artist=$(printf '%s' "$song" | jq -r '.metadata.artist // empty' 2>/dev/null)
        title=$(printf '%s' "$song" | jq -r '.metadata.title // .file // empty' 2>/dev/null)
        album=$(printf '%s' "$song" | jq -r '.metadata.album // empty' 2>/dev/null)
        if [ -z "$title" ] || [ "$state" = Stop ]; then
          emit "Music stopped" "$(row State Stopped)" off
        else
          case "$state" in
            Play) word=Playing class=play note=${palette.nix} ;;
            *) word=Paused class=pause note=${palette.disk} ;;
          esac
          elapsed=$(printf '%s' "$status" | jq -r '.elapsed.secs // 0')
          length=$(printf '%s' "$status" | jq -r '.duration.secs // 0')
          label=$(shorten "$title" 32)
          [ -n "$artist" ] && label="$(shorten "$artist" 20) - $label"
          text="<span color='$note'>♪</span> $label  <span color='${palette.textMuted}'>$(clock "$elapsed")/$(clock "$length")</span>"
          tooltip=$(
            row State "$word"
            row Title "$title"
            [ -n "$artist" ] && row Artist "$artist"
            [ -n "$album" ] && row Album "$album"
            row Time "$(clock "$elapsed") / $(clock "$length")"
            row Volume "$(printf '%s' "$status" | jq -r '.volume')%"
          )
          jq -cn --arg text "$text" --arg tooltip "$tooltip" --arg class "$class" \
            '{text: $text, tooltip: ($tooltip | gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;")), class: $class}'
        fi
      else
        emit "Music off" "$(row State "mpd is not running")" off
      fi
      sleep 2
    done
  '';
in
{
  config = lib.mkIf config.programs.rmpc.enable {
    desktop.bottomBar = {
      modulesCenter = [ "custom/music" ];
      modules."custom/music" = {
        exec = "${musicStatus}";
        return-type = "json";
        on-click = "${rmpc} togglepause";
      };
    };
  };
}
