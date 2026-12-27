# SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
# SPDX-License-Identifier: MPL-2.0

# The server (its tests run in the build), its NixOS module in a VM, and the
# licenses. Clippy is in packages.nix.
{ self, ... }:
{
  perSystem =
    {
      pkgs,
      lib,
      config,
      ...
    }:
    {
      checks = {
        inherit (config.packages) plated;

        # Every file has an SPDX license and copyright (https://reuse.software).
        reuse = pkgs.runCommand "plate-by-plate-reuse-lint" { nativeBuildInputs = [ pkgs.reuse ]; } ''
          cd ${self}
          reuse lint
          touch $out
        '';
      }
      // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
        module = pkgs.testers.runNixOSTest {
          name = "plated";
          nodes.machine = {
            imports = [ self.nixosModules.default ];
            time.timeZone = "America/New_York";
            environment.etc = {
              plated-token.text = "test-token";
              mealie-token.text = "mealie-token";
            };
            # Stands in for Mealie, with one recipe for whoever has the token.
            services.nginx = {
              enable = true;
              virtualHosts.localhost.locations."/api/recipes/toast".extraConfig = ''
                default_type application/json;
                if ($http_authorization != "Bearer mealie-token") { return 401; }
                return 200 '{"slug": "toast", "name": "Toast", "nutrition": {"calories": "80 kcal"}}';
              '';
            };
            services.plated = {
              enable = true;
              tokenFile = "/etc/plated-token";
              mealie = {
                url = "http://localhost";
                tokenFile = "/etc/mealie-token";
              };
            };
          };
          testScript = ''
            import json
            import shlex

            def call(tool, arguments):
                body = json.dumps({
                    "jsonrpc": "2.0", "id": 1, "method": "tools/call",
                    "params": {"name": tool, "arguments": arguments},
                })
                answer = json.loads(machine.succeed(
                    "curl -sf localhost:8480/mcp -H 'Authorization: Bearer test-token'"
                    " -H 'Content-Type: application/json'"
                    " -H 'Accept: application/json, text/event-stream'"
                    f" -d {shlex.quote(body)}"
                ))
                assert not answer["result"].get("isError"), answer
                return json.loads(answer["result"]["content"][0]["text"])

            # Type=notify: it's up once it listens.
            machine.wait_for_unit("nginx.service")
            machine.wait_for_unit("plated.service")
            machine.succeed("curl -sf localhost:8480/health")
            machine.fail("curl -sf localhost:8480/api/v1/changes")

            logged = call("log_food", {"recipe": "toast", "eaten_at": "2026-12-27T23:30"})
            assert logged["day"]["date"] == "2026-12-27", logged

            # The log survives a restart.
            machine.succeed("systemctl restart plated.service")
            days = call("list_log", {"date": "2026-12-27"})["days"]
            assert days[0]["total"] == {"calories": 80}, days
          '';
        };
      };
    };
}
