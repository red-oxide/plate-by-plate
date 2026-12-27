# SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
# SPDX-License-Identifier: MPL-2.0

# services.plated: the Plate by Plate server.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.services.plated;
  address = if lib.hasInfix ":" cfg.address then "[${cfg.address}]" else cfg.address;
  withMealie = cfg.mealie.url != null;
  # A string rather than a path, so a secret isn't copied into the store.
  secretFile = types.pathWith { inStore = false; };
in
{
  options.services.plated = {
    enable = lib.mkEnableOption "plated, the Plate by Plate food log server";

    package = mkOption {
      type = types.package;
      description = "plated to run.";
    };

    address = mkOption {
      type = types.str;
      default = "127.0.0.1";
      description = ''
        IP address to listen on. It speaks plain HTTP, so put a reverse proxy
        with TLS in front of it.
      '';
    };

    port = mkOption {
      type = types.port;
      default = 8480;
      description = "Port to listen on.";
    };

    tokenFile = mkOption {
      type = secretFile;
      example = "/run/secrets/plated-token";
      description = "File with the token assistants and the app have to send.";
    };

    timeZone = mkOption {
      type = types.nullOr types.str;
      default = config.time.timeZone;
      defaultText = lib.literalExpression "config.time.timeZone";
      example = "America/New_York";
      description = "Your time zone, which decides when a day starts. UTC when null.";
    };

    mealie = {
      url = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "http://127.0.0.1:9000";
        description = "Address of a Mealie server to log recipes from.";
      };
      tokenFile = mkOption {
        type = types.nullOr secretFile;
        default = null;
        example = "/run/secrets/plated-mealie-token";
        description = "File with a Mealie API token (Profile, Manage API Tokens).";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = withMealie == (cfg.mealie.tokenFile != null);
        message = "services.plated.mealie needs both url and tokenFile.";
      }
    ];

    systemd.services.plated = {
      description = "Plate by Plate server";
      after = [ "network.target" ];
      wantedBy = [ "multi-user.target" ];
      environment = {
        PLATED_LISTEN = "${address}:${toString cfg.port}";
        PLATED_TIME_ZONE = if cfg.timeZone == null then "UTC" else cfg.timeZone;
      }
      // lib.optionalAttrs withMealie { PLATED_MEALIE_URL = cfg.mealie.url; };
      serviceConfig = {
        Type = "notify";
        ExecStart = lib.getExe cfg.package;
        LoadCredential = [
          "token:${cfg.tokenFile}"
        ]
        ++ lib.optional withMealie "mealie-token:${cfg.mealie.tokenFile}";
        Restart = "on-failure";
        RestartSec = 5;

        DynamicUser = true;
        StateDirectory = "plated";
        StateDirectoryMode = "0700";
        UMask = "0077";

        CapabilityBoundingSet = "";
        DevicePolicy = "closed";
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        PrivateUsers = true;
        ProcSubset = "pid";
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectProc = "invisible";
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
          "~@resources"
        ];
      };
    };
  };
}
