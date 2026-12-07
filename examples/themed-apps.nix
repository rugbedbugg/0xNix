{
  services.tailscale.enable = true;
  home-manager.users.example.desktop = {
    wallpaper.enable = true;
    applicationThemes = {
      agy.enable = true;
      zapfast.enable = true;
    };
  };
  home-manager.users.example.programs = {
    vim.enable = true;
    neovim.enable = true;
    lf.enable = true;
    fastfetch.enable = true;
    btop.enable = true;
    zathura.enable = true;
    tmux.enable = true;
    mpv.enable = true;
    rmpc.enable = true;
  };
}
