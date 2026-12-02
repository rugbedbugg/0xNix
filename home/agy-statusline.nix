# Custom status line for Antigravity CLI (`agy`), styled with the 0xNix TTY
# palette. Enable it inside `agy` with: `/statusline agy-statusline`.
{
  config,
  lib,
  pkgs,
  palette,
  ...
}:
let
  fg = role: "\${esc}[38;2;${palette.rgb.${role}}m";
  bg = role: "\${esc}[48;2;${palette.rgb.${role}}m";

  agyStatusline = pkgs.writeShellApplication {
    name = "agy-statusline";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
      pkgs.jq
    ];
    text = ''
      esc=$'\033'
      reset="''${esc}[0m"
      payload=$(cat)

      # Extract telemetry fields in one jq pass. Stay resilient if stdin is
      # empty or if a field is omitted in a given CLI release.
      parsed=$(
        printf '%s' "$payload" | jq -r '
          if type != "object" then empty else
            [
              ((.agent_state // .state // "") | tostring),
              ((if (.model | type) == "object"
                then (.model.display_name // .model.name // .model.id // "")
                else (.model // "") end) | tostring),
              ((.context_window.used_percentage // .context.used_percentage // "") | tostring),
              ((.workspace.current_dir // .cwd // "") | tostring),
              ((.vcs.branch // "") | tostring),
              ((if (.vcs | type) == "object" and (.vcs | has("dirty"))
                then (.vcs.dirty | tostring)
                else "" end)),
              ((.cycle_mode // .agent_mode // .agentMode // .permission_mode // .mode // "") | tostring),
              ((.terminal_width // "") | tostring)
            ] | join("\u001f")
          end
        ' 2>/dev/null || true
      )

      state="" model="" pct_raw="" cwd="" branch="" dirty="" mode="" term_width=""
      if [ -n "$parsed" ]; then
        IFS=$'\x1f' read -r state model pct_raw cwd branch dirty mode term_width <<<"$parsed"
      fi

      # Reverse-video state badge, matching Neovim's StatusMode* blocks.
      badge_text="AGY"
      badge_bg="${bg "border"}"
      case "''${state,,}" in
        "")
          badge_text="AGY"
          badge_bg="${bg "border"}"
          ;;
        idle | ready)
          badge_text="IDLE"
          badge_bg="${bg "border"}"
          ;;
        thinking | planning | reasoning)
          badge_text="THINK"
          badge_bg="${bg "memory"}"
          ;;
        running | working | tool_call | executing)
          badge_text="RUN"
          badge_bg="${bg "gpu"}"
          ;;
        waiting | approval | paused)
          badge_text="WAIT"
          badge_bg="${bg "disk"}"
          ;;
        error | failed)
          badge_text="ERR"
          badge_bg="${bg "alert"}"
          ;;
        *)
          badge_text="''${state^^}"
          badge_bg="${bg "cpu"}"
          ;;
      esac

      left="${fg "surface"}''${badge_bg} ''${badge_text} ''${reset}"
      left_plain=" ''${badge_text} "
      sep=" ${fg "outlineVariant"}│''${reset} "
      sep_plain=" │ "

      if [ -n "$model" ]; then
        left+=" ${fg "cpu"}''${model}''${reset}"
        left_plain+=" ''${model}"
      fi

      # Context window bar (8 VGA-safe ASCII cells) + percentage.
      if [[ $pct_raw =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
        pct_int=$((10#''${pct_raw%%.*}))
        if ((pct_int > 100)); then
          pct_int=100
        fi
        filled=$(((pct_int * 8 + 50) / 100))
        if ((filled > 8)); then
          filled=8
        fi
        empty=$((8 - filled))
        bar=""
        for ((i = 0; i < filled; i++)); do bar+="#"; done
        for ((i = 0; i < empty; i++)); do bar+="."; done

        ctx_color="${fg "gpu"}"
        if ((pct_int >= 80)); then
          ctx_color="${fg "alert"}"
        elif ((pct_int >= 60)); then
          ctx_color="${fg "disk"}"
        fi
        left+="''${sep}${fg "textDim"}CTX''${reset} ''${ctx_color}[''${bar}] ''${pct_int}%''${reset}"
        left_plain+="''${sep_plain}CTX [''${bar}] ''${pct_int}%"
      fi

      # Workspace directory + Git branch/dirty fallback via non-locking git.
      if [ -n "$cwd" ]; then
        if [ "$cwd" = "$HOME" ]; then
          ws="~"
        else
          ws=$(basename -- "$cwd")
        fi

        if [ -z "$branch" ] && [ -d "$cwd" ]; then
          branch=$(git --no-optional-locks -C "$cwd" symbolic-ref --quiet --short HEAD 2>/dev/null \
            || git --no-optional-locks -C "$cwd" rev-parse --short HEAD 2>/dev/null \
            || true)
        fi

        if [ -n "$branch" ] && [ -z "$dirty" ] && [ -d "$cwd" ]; then
          if [ -n "$(git --no-optional-locks -C "$cwd" status --porcelain --untracked-files=normal 2>/dev/null | head -n 1)" ]; then
            dirty="true"
          else
            dirty="false"
          fi
        fi

        left+="''${sep}${fg "nix"}''${ws}''${reset}"
        left_plain+="''${sep_plain}''${ws}"
        if [ -n "$branch" ]; then
          mark=""
          mark_plain=""
          if [ "$dirty" = "true" ]; then
            mark="${fg "disk"}*''${reset}"
            mark_plain="*"
          fi
          left+=" ${fg "memory"}(''${branch}''${mark}${fg "memory"})''${reset}"
          left_plain+=" (''${branch}''${mark_plain})"
        fi
      fi

      # Extreme-right agent execution mode badge (cycle_mode).
      right=""
      right_plain=""
      if [ -n "$mode" ]; then
        mode_fg="${fg "surface"}"
        case "''${mode,,}" in
          default | review)
            mode_text="DEFAULT"
            mode_fg="${fg "text"}"
            mode_bg="${bg "outlineVariant"}"
            ;;
          auto)
            mode_text="AUTO"
            mode_bg="${bg "gpu"}"
            ;;
          accept-edits | accept_edits | edits)
            mode_text="ACCEPT-EDITS"
            mode_bg="${bg "disk"}"
            ;;
          plan)
            mode_text="PLAN"
            mode_bg="${bg "memory"}"
            ;;
          turbo | yolo)
            mode_text="''${mode^^}"
            mode_bg="${bg "alert"}"
            ;;
          *)
            mode_text="''${mode^^}"
            mode_bg="${bg "cpu"}"
            ;;
        esac
        right="${fg "textDim"}MODE ''${reset}''${mode_fg}''${mode_bg} ''${mode_text} ''${reset}"
        right_plain="MODE  ''${mode_text} "
      fi

      if [ -z "$right" ]; then
        printf '%s\n' "$left"
        exit 0
      fi

      # Right-align to terminal_width (leaving 2 cols margin against TUI wrap),
      # or fall back to an inline separator when narrow or width is omitted.
      if [[ $term_width =~ ^[0-9]+$ ]]; then
        avail=$((10#$term_width - 2))
        gap=$((avail - ''${#left_plain} - ''${#right_plain}))
        if ((gap >= 2)); then
          printf '%s%*s%s\n' "$left" "$gap" "" "$right"
          exit 0
        fi
      fi

      printf '%s%s%s\n' "$left" "$sep" "$right"
    '';
  };
in
{
  config = lib.mkIf config.desktop.applicationThemes.agy.enable {
    home.packages = [ agyStatusline ];
  };
}
