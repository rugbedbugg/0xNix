# Bottom-bar Tailscale VPN status module, enabled automatically when the host
# enables services.tailscale.
{
  lib,
  osConfig,
  pkgs,
  palette,
  ...
}:
let
  enabled = osConfig.services.tailscale.enable or false;
  scripts = import ./status-scripts.nix { inherit pkgs osConfig palette; };
  inherit (scripts) barHelpers statPath;
  tailscale = "${osConfig.services.tailscale.package}/bin/tailscale";
  vpnStatus = pkgs.writeShellScript "waybar-vpn" ''
    export PATH=${statPath}
    ${barHelpers}

    while :; do
      if json=$(${tailscale} status --json 2>/dev/null) && [ -n "$json" ]; then
        state=$(printf '%s' "$json" | jq -r '.BackendState // "Unknown"')
        if [ "$state" = Running ]; then
          peers=$(printf '%s' "$json" | jq '[.Peer[]? | select(.Online)] | length')
          exit_node=$(printf '%s' "$json" | jq -r '.ExitNodeStatus.ID // empty')
          tooltip=$(
            row State Connected
            row Host "$(printf '%s' "$json" | jq -r '.Self.HostName')"
            row Address "$(printf '%s' "$json" | jq -r '.Self.TailscaleIPs[0]')"
            row Peers "$peers online"
            [ -n "$exit_node" ] && row Exit "in use"
          )
          emit "VPN ON" "$tooltip"
        else
          emit "VPN OFF" "$(row State "$state")" off
        fi
      else
        emit "VPN OFF" "$(row State "tailscaled is not running")" off
      fi
      sleep 5
    done
  '';
in
{
  config = lib.mkIf enabled {
    desktop.bottomBar = {
      modulesRight = [ "custom/vpn" ];
      modules."custom/vpn" = {
        exec = "${vpnStatus}";
        return-type = "json";
      };
      style = ''
        #custom-vpn { padding: 0 10px; color: ${palette.disk}; }
        #custom-vpn.off { color: ${palette.outline}; }
      '';
    };
  };
}
