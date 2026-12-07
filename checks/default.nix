{
  pkgs,
  host,
  home,
  minimal,
  themed,
}:
let
  plain = minimal.config.home-manager.users.example;
  applications = themed.config.home-manager.users.example;
  scripts = import ../home/status-scripts.nix {
    inherit pkgs;
    osConfig = host.config;
    palette = import ../palette.nix;
  };
in
{
  rice-scope =
    assert !plain.programs.git.enable;
    assert !plain.programs.direnv.enable;
    assert !plain.programs.neovim.enable;
    assert !plain.programs.vim.enable;
    assert !plain.programs.lf.enable;
    assert !plain.programs.zathura.enable;
    assert !plain.programs.tmux.enable;
    assert !plain.programs.rmpc.enable;
    assert !plain.programs.fastfetch.enable;
    assert !plain.programs.btop.enable;
    assert !plain.programs.mpv.enable;
    assert !plain.services.mpd.enable;
    assert !(plain.xdg.configFile ? "nvim/colors/0xNix.lua");
    assert !(plain.home.file ? ".vim/colors/0xNix.vim");
    assert !(plain.xdg.configFile ? "lf/colors");
    assert !(plain.xdg.configFile ? "mpv/mpv.conf");
    assert !(plain.xdg.configFile ? "zapfast/themes/0xNix.json");
    assert !(builtins.any (p: (p.name or "") == "agy-statusline") plain.home.packages);
    assert !(plain.desktop.bottomBar.modules ? "custom/music");
    assert !(plain.desktop.bottomBar.modules ? "custom/vpn");
    assert !plain.desktop.wallpaper.enable;
    assert !(plain.systemd.user.services ? wallpaper);
    assert applications.desktop.wallpaper.enable;
    assert applications.systemd.user.services ? wallpaper;
    assert host.config.services.greetd.enable;
    assert host.config.programs.ly-lock.enable;
    assert host.config.environment.etc ? "ly/config.ini";
    assert host.config.console.font == "default8x16";
    assert plain.services.hypridle.enable;
    assert builtins.length applications.desktop.liveWallpapers == 6;
    pkgs.writeText "rice-scope" "Desktop rice without general applications\n";
  example-home = home.home.activationPackage;
  themed-applications = applications.home.activationPackage;
  neovim-theme = pkgs.runCommand "neovim-theme-check" { } ''
    export HOME="$TMPDIR/home"
    export XDG_CONFIG_HOME="$HOME/.config"
    export XDG_DATA_HOME="$HOME/.local/share"
    export XDG_STATE_HOME="$HOME/.local/state"
    export XDG_CACHE_HOME="$HOME/.cache"
    mkdir -p "$XDG_CONFIG_HOME/nvim/colors"
    ln -s ${applications.xdg.configFile."nvim/init.lua".source} "$XDG_CONFIG_HOME/nvim/init.lua"
    ln -s ${
      applications.xdg.configFile."nvim/colors/0xNix.lua".source
    } "$XDG_CONFIG_HOME/nvim/colors/0xNix.lua"
    cat > "$TMPDIR/gutter.lua" <<'LUA'
    assert(vim.v.errmsg == "", vim.v.errmsg)
    assert(vim.g.colors_name == "0xNix")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "first", "second" })
    vim.wo.signcolumn = "yes"
    local ns = vim.api.nvim_create_namespace("gutter-check")
    vim.diagnostic.set(ns, 0, {
      { lnum = 0, col = 0, message = "error", severity = vim.diagnostic.severity.ERROR },
      { lnum = 1, col = 0, message = "warning", severity = vim.diagnostic.severity.WARN },
    })
    for row, sign in ipairs({ "E", "W" }) do
      local gutter = vim.api.nvim_eval_statusline(vim.o.statuscolumn, {
        winid = vim.api.nvim_get_current_win(),
        use_statuscol_lnum = row,
      }).str
      local marker = assert(gutter:find(sign, 1, true), gutter)
      local divider = assert(gutter:find("│", 1, true), gutter)
      assert(marker < divider, gutter)
    end
    vim.wo.number = false
    vim.wo.relativenumber = false
    local gutter = vim.api.nvim_eval_statusline(vim.o.statuscolumn, {
      use_statuscol_lnum = 1,
    }).str
    assert(not gutter:find("│", 1, true), gutter)
    LUA
    ${applications.programs.neovim.finalPackage}/bin/nvim --headless \
      -c "lua local ok, err = pcall(dofile, '$TMPDIR/gutter.lua'); if not ok then print(err); vim.cmd.cquit() end" \
      -c 'qa!'
    touch "$out"
  '';
  qt-theme = import ./qt-theme.nix {
    inherit pkgs home;
    system = host.config.system.build.toplevel;
  };
  special-toggle = import ./special-toggle.nix {
    inherit pkgs;
    palette = import ../palette.nix;
  };
  microphone =
    pkgs.runCommand "microphone-status-check"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.jq
        ];
      }
      ''
        export fixtures="$TMPDIR/fixtures.json"
        cat > "$fixtures" <<'JSON'
        {
          "sources": [{"index": 1, "name": "mic"}, {"index": 2, "name": "speaker.monitor"}],
          "clients": [
            {"index": 3, "properties": {"application.name": "Native recorder"}},
            {"index": 4, "properties": {"application.process.binary": "fallback-recorder"}}
          ],
          "idle": [
            {"source": 1, "properties": {"node.virtual": "true", "node.group": "echo-cancel-1-1"}},
            {"source": 2, "properties": {"application.name": "Monitor reader"}},
            {"source": 1, "properties": {"media.name": "Peak detect"}}
          ],
          "recording": [
            {"source": 1, "properties": {"node.virtual": true, "node.group": "echo-cancel-1-1"}},
            {"source": 1, "properties": {"application.name": "Browser"}},
            {"source": 1, "properties": {"application.name": "Browser"}},
            {"source": 1, "client": null, "properties": {"client.id": "3"}},
            {"source": 1, "client": 4, "properties": {"application.name": ""}},
            {"source": 1, "properties": {}},
            {"source": 1, "corked": true, "properties": {"application.name": "Paused recorder"}},
            {"source": 1, "properties": {"application.name": 123, "media.name": "Audio capture"}}
          ]
        }
        JSON
        cat > "$TMPDIR/mic-functions" <<'MIC'
        ${scripts.micListeners}
        MIC
        ${pkgs.bash}/bin/bash <<'SH'
        source "$TMPDIR/mic-functions"
        pactl() {
          case "$4" in
            source-outputs) jq -c --arg name "$case_name" '.[$name]' "$fixtures" ;;
            *) jq -c --arg name "$4" '.[$name]' "$fixtures" ;;
          esac
        }
        case_name=idle
        test -z "$(listeners)" || exit 1
        case_name=recording
        expected=$(printf '%s\n' "Audio capture" Browser "Native recorder" "Paused recorder" "Unidentified audio client" fallback-recorder)
        actual=$(listeners) || exit 1
        test "$actual" = "$expected" || {
          printf 'Unexpected microphone listeners:\n%s\n' "$actual" >&2
          exit 1
        }
        SH
        touch "$out"
      '';
  python-scripts =
    pkgs.runCommand "python-scripts-check"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.ruff
        ];
      }
      ''
        files="${../home/minimap.py} ${../home/wallpaper-switcher.py}"
        export PYTHONPYCACHEPREFIX="$TMPDIR/pycache"
        python -m py_compile $files
        ruff check --no-cache $files
        touch "$out"
      '';
  desktop-config =
    pkgs.runCommand "desktop-config-check"
      {
        nativeBuildInputs = [
          pkgs.lua5_5
          pkgs.python3
          pkgs.hyprland
        ];
      }
      ''
        luac -p ${home.xdg.configFile."hypr/hyprland.lua".source}
        python -m json.tool ${home.xdg.configFile."waybar/config".source} >/dev/null
        python - ${pkgs.lib.escapeShellArg home.systemd.user.services.waybar-bottom.Service.ExecStart} <<'PY'
        import json
        import shlex
        import sys

        command = shlex.split(sys.argv[1])
        with open(command[command.index("-c") + 1]) as source:
            bar = json.load(source)
        assert "custom/screenshare" in bar["modules-left"]
        assert isinstance(bar["custom/screenshare"], dict)
        assert "power-profiles-daemon" in bar["modules-right"]
        assert isinstance(bar["power-profiles-daemon"], dict)
        PY
        export XDG_RUNTIME_DIR="$TMPDIR/runtime"
        export XDG_CACHE_HOME="$TMPDIR/cache"
        export XDG_CONFIG_HOME="$TMPDIR/config"
        mkdir -p "$XDG_RUNTIME_DIR" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME"
        chmod 700 "$XDG_RUNTIME_DIR"
        Hyprland --verify-config --config ${home.xdg.configFile."hypr/hyprland.lua".source}
        touch "$out"
      '';
}
