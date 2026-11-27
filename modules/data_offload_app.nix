# The web app for downloading (and recovering) recordings, on port 3000.
{ lib, pkgs, config, inputs, ... }:

let
  cfg = config.services.data_offload_app;
  # Built (next build) by its own flake; the raw source can't run `npm start`.
  app = inputs.data_offload_app.packages.${pkgs.stdenv.hostPlatform.system}.default;
  # Its script starts with #!/bin/bash, which NixOS doesn't have.
  recover = pkgs.writeShellScript "mcap_recover" ''
    export PATH=${lib.makeBinPath [ pkgs.mcap-cli pkgs.coreutils ]}:$PATH
    exec ${pkgs.bash}/bin/bash ${app}/mcap_recover "$@"
  '';
in
{
  options.services.data_offload_app = {
    enable = lib.mkEnableOption "the recordings offload web app";
    recordingsDir = lib.mkOption { type = lib.types.str; };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.data_offload_app = {
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      environment = {
        BASE_DIR = cfg.recordingsDir;
        SCRIPT_PATH = "${recover}";
        NEXT_TELEMETRY_DISABLED = "1";
      };
      path = [ pkgs.nodejs ];
      serviceConfig = {
        WorkingDirectory = "${app}";
        ExecStart = "${pkgs.nodejs}/bin/npm start";
        Restart = "on-failure";
      };
    };
  };
}
