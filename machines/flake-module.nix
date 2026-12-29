{
  inputs,
  self,
  config,
  ...
}: let
  inherit (config.settings) username;
  storagebox = directory: {
    repo = "u441859-sub1@u441859-sub1.your-storagebox.de:/./${directory}";
    rsh = "ssh -p 23 -oStrictHostKeyChecking=accept-new -i /run/secrets/vars/borgbackup/borgbackup.ssh";
  };
in {
  flake.clan = {
    meta = {
      name = "elotoja";
      domain = "elotoja";
      description = "EloToJa's clan";
    };

    specialArgs = {
      inherit inputs;
      outputs = self;
    };

    inventory = {
      machines = {
        laptop = {
          deploy.targetHost = "${username}@100.84.67.19";
          tags = ["desktop"];
        };
        thinker = {
          deploy.targetHost = "${username}@100.122.133.42";
          tags = ["desktop"];
        };
        desktop = {
          deploy.targetHost = "${username}@100.112.233.120";
          tags = ["desktop"];
        };
        vm = {
          deploy.targetHost = "${username}@vm";
          tags = ["desktop"];
        };
        server = {
          deploy.targetHost = "${username}@100.120.221.4";
          tags = ["server"];
        };
        worker = {
          deploy.targetHost = "${username}@100.71.230.21";
          tags = ["server"];
        };
        hbox = {
          deploy.targetHost = "${username}@2.31.31.198";
          tags = ["server"];
        };
        miro = {
          deploy.targetHost = "${username}@100.97.22.118";
          tags = ["server"];
        };
        wsl = {
          deploy.targetHost = "${username}@100.65.253.30";
          tags = ["server"];
        };
      };

      instances = {
        borgbackup = {
          module = {
            name = "borgbackup";
            input = "clan-core";
          };
          roles.client = {
            extraModules = [./borgbackup.nix];
            machines = {
              server.settings = {
                destinations.storagebox = storagebox "borgbackup";
                startAt = "*-*-* 03:00:00";
              };
              worker.settings = {
                destinations.storagebox = storagebox "borgbackup-worker";
                startAt = "*-*-* 03:30:00";
              };
            };
          };
        };

        emergency-access = {
          module.name = "emergency-access";
          module.input = "clan-core";
          roles.default.tags.nixos = {};
        };

        internet = {
          module.name = "internet";
          module.input = "clan-core";
        };

        wifi = {
          module.name = "wifi";
          module.input = "clan-core";
          roles.default = {
            machines = {
              laptop.settings.networks = {
                home = {};
              };
              thinker.settings.networks = {
                home = {};
              };
            };
          };
        };

        users-root = {
          module.name = "users";
          module.input = "clan-core";
          roles.default.tags.nixos = {};
          roles.default.settings = {
            user = "root";
            prompt = false;
          };
        };
      };
    };
  };
}
