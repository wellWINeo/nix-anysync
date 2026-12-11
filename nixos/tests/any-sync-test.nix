{
  nixosModules,
  pkgs,
  lib,
  ...
}:

let
  maintainers = import ../../maintainers/maintainer-list.nix;

  networkConfig = {
    id = "6820862ae79bd90018ae22d0";
    networkId = "N4rNdGGdRB2Erg8xfh3ZmbkZyDF6kV2aRSsKUahiHRv1BPPT";
    nodes = [
      {
        # any-sync-node 1
        addresses = [
          "192.168.0.1:1101"
          "quic://192.168.0.1:1111"
          "127.0.0.1:1101"
          "quic://127.0.0.1:1111"
        ];
        peerId = "12D3KooWQFamdVnYhGqda7un21XtQcZu8fPnmU5ARgDvuJiRGgNq";
        types = [ "tree" ];
      }
      {
        # any-sync-node 2
        addresses = [
          "192.168.0.1:1102"
          "quic://192.168.0.1:1112"
          "127.0.0.1:1102"
          "quic://127.0.0.1:1112"
        ];
        peerId = "12D3KooWDRVzZ1zeoHb6gS8Pez33mYUNxdmzVfE6R6mUruXSCB6s";
        types = [ "tree" ];
      }
      {
        # any-sync-node 3
        addresses = [
          "192.168.0.1:1103"
          "quic://192.168.0.1:1113"
          "127.0.0.1:1103"
          "quic://127.0.0.1:1113"
        ];
        peerId = "12D3KooWKhZoPy68FJAcmnm6YjetxvAfndgfcrqgcyq7NCnEJ3Zn";
        types = [ "tree" ];
      }
      {
        # any-sync-coordinator
        addresses = [
          "192.168.0.1:1104"
          "quic://192.168.0.1:1114"
          "127.0.0.1:1104"
          "quic://127.0.0.1:1114"
        ];
        peerId = "12D3KooWQ8nLTT4VTWNwZPJ7p9KCiFMLWriVzivKjMt87g5WwvEP";
        types = [ "coordinator" ];
      }
      {
        # any-sync-filenode
        addresses = [
          "192.168.0.1:1105"
          "quic://192.168.0.1:1115"
          "127.0.0.1:1105"
          "quic://127.0.0.1:1115"
        ];
        peerId = "12D3KooWNLZmGeHbWVJsVMmBCwdrsyEdTBj6HydakagT7sRgDBtH";
        types = [ "file" ];
      }
      {
        # any-sync-consensusnode
        addresses = [
          "192.168.0.1:1106"
          "quic://192.168.0.1:1116"
          "127.0.0.1:1106"
          "quic://127.0.0.1:1116"
        ];
        peerId = "12D3KooWDA4TWKJg2M3sosfTNx2RSaeM7wr4rfcVzpDbtX3sezqP";
        types = [ "consensus" ];
      }
    ];
  };
  getCommonOptions =
    port:
    let
      listenOptions = listenPort: {
        listenAddrs = [ "0.0.0.0:${toString listenPort}" ];
        writeTimeoutSec = 10;
        dialTimeoutSec = 10;
      };
    in
    {
      metric.addr = "";
      log = {
        defaultLevel = "warn";
        namedLevels = { };
        production = false;
      };
      drpc.stream = {
        timeoutMilliseconds = 1000;
        maxMsgSizeMb = 256;
      };
      yamux = listenOptions port;
      quic = listenOptions (port + 10);
    };

  clientNetworkConfig = networkConfig // {
    nodes = map (
      node:
      node
      // {
        addresses = lib.filter (address: !(lib.hasInfix "127.0.0.1" address)) node.addresses;
      }
    ) networkConfig.nodes;
  };
  clientConfigPath = pkgs.writeText "client.yml" (builtins.toJSON clientNetworkConfig);
  unreachableClientConfigPath = pkgs.writeText "unreachable-client.yml" (
    builtins.toJSON {
      inherit (networkConfig) id networkId;
      nodes = [
        {
          addresses = [ "127.0.0.1:1" ];
          peerId = "12D3KooWQ8nLTT4VTWNwZPJ7p9KCiFMLWriVzivKjMt87g5WwvEP";
          types = [ "coordinator" ];
        }
      ];
    }
  );
  mixedResultClientConfigPath = pkgs.writeText "mixed-result-client.yml" (
    builtins.toJSON {
      inherit (networkConfig) id networkId;
      nodes = [
        {
          addresses = [
            "127.0.0.1:1"
            "192.168.0.1:1104"
          ];
          peerId = "12D3KooWQ8nLTT4VTWNwZPJ7p9KCiFMLWriVzivKjMt87g5WwvEP";
          types = [ "coordinator" ];
        }
      ];
    }
  );
  nonCoordinatorClientConfigPath =
    name: address:
    pkgs.writeText name (
      builtins.toJSON {
        inherit (networkConfig) id networkId;
        nodes = [
          {
            addresses = [ address ];
            peerId = "12D3KooWQFamdVnYhGqda7un21XtQcZu8fPnmU5ARgDvuJiRGgNq";
            types = [ "coordinator" ];
          }
        ];
      }
    );
  nonCoordinatorYamuxClientConfigPath = nonCoordinatorClientConfigPath "non-coordinator-yamux-client.yml" "192.168.0.1:1101";
  nonCoordinatorQuicClientConfigPath = nonCoordinatorClientConfigPath "non-coordinator-quic-client.yml" "quic://192.168.0.1:1111";
in
pkgs.testers.nixosTest {

  name = "any-sync-test";

  meta = {
    maintainers = [ maintainers.wellWINeo ];
  };

  nodes = {
    server = { pkgs, lib, ... }: {
      virtualisation.diskSize = 2 * 1024;

      imports = with nixosModules; [
        any-sync-consensus
        any-sync-coordinator
        any-sync-filenode
        any-sync-node
      ];

      networking = {
        useDHCP = false;
        firewall.allowedTCPPorts = [
          1101
          1102
          1103
          1104
          1105
          1106
        ];
        firewall.allowedUDPPorts = [
          1111
          1112
          1113
          1114
          1115
          1116
        ];
        interfaces.eth1.ipv4.addresses = [
          {
            address = "192.168.0.1";
            prefixLength = 24;
          }
        ];
      };

      services.mongodb = {
        enable = true;
        package = pkgs.mongodb-ce;
        quiet = true;
        replSetName = "rs0";
        initialScript = pkgs.writeText "mongod-init-rs.js" ''
          rs.initiate({_id: "rs0", members: [{_id: 0, host: "127.0.0.1:27017"}]});
        '';
      };
      systemd.services.mongodb.wantedBy = lib.mkForce [ ];

      # Needs to load bloom filter module
      services.redis.package = pkgs.valkey.overrideAttrs (oldAttrs: {
        doCheck = false;
        nativeBuildInputs = oldAttrs.nativeBuildInputs or [ ] ++ [ pkgs.makeWrapper ];
        postInstall = ''
          wrapProgram $out/bin/valkey-server \
            --add-flags "--loadmodule ${pkgs.valkey-bloom}/lib/libvalkey_bloom.so"
        '';
      });
      services.redis.servers.anysync-files = {
        enable = true;
        port = 6379;
        settings.dir = "/var/lib/redis-anysync-files";
      };
      systemd.services.redis-anysync-files.serviceConfig = {
        Type = lib.mkForce "simple";
        WorkingDirectory = "/var/lib/redis-anysync-files";
      };
      systemd.services.redis-anysync-files.wantedBy = lib.mkForce [ ];

      services.garage = {
        enable = true;
        package = pkgs.garage_2;
        extraEnvironment = {
          GARAGE_DEFAULT_ACCESS_KEY = "garageTestAccessKey";
          GARAGE_DEFAULT_SECRET_KEY = "garage-test-secret-key-for-tests";
          GARAGE_DEFAULT_BUCKET = "any-sync-test-bucket";
        };
        settings = {
          replication_factor = 1;
          consistency_mode = "consistent";
          rpc_bind_addr = "[::]:3901";
          rpc_public_addr = "[::1]:3901";
          rpc_secret = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
          s3_api = {
            s3_region = "us-east-1";
            api_bind_addr = "[::]:9000";
            root_domain = ".s3.garage";
          };
        };
      };
      systemd.services.garage.wantedBy = lib.mkForce [ ];
      systemd.services.garage.serviceConfig.ExecStart =
        lib.mkForce "${pkgs.garage_2}/bin/garage server --single-node --default-bucket";
      systemd.services.any-sync-filenode = {
        wants = [ "garage.service" ];
        after = [ "garage.service" ];
      };

      services.any-sync-consensus = {
        enable = true;
        config = {
          network = networkConfig;
        }
        // {
          account = {
            peerId = "12D3KooWDA4TWKJg2M3sosfTNx2RSaeM7wr4rfcVzpDbtX3sezqP";
            peerKey = "yqZlxIagQGpW1pt67uda/aTyuw1lbV+cE4eJqMONvsgxnqasNtJhXrAEVKwGe87kladaCYHVrYf/9383fDmJIg==";
            signingKey = "sg2O8EAvfsPI36RT4uqevZLD1XLG7b3k6O6g7mQMc9Ig8N4vZuiM/8xkhk852dZebLGx7VqEwgCrl4aMCi/whw==";
          };
          mongo = {
            connect = "mongodb://127.0.0.1:27017/?replicaSet=rs0";
            database = "consensus";
            logCollection = "log";
          };
          networkStorePath = ".";
        }
        // getCommonOptions 1106;
      };

      services.any-sync-coordinator = {
        enable = true;
        config = {
          network = networkConfig;
        }
        // {
          account = {
            peerId = "12D3KooWQ8nLTT4VTWNwZPJ7p9KCiFMLWriVzivKjMt87g5WwvEP";
            peerKey = "y6gg83SYkymzrIV1h4fE724rzB0TdHKRCEdbHtJvYo3Uu2XTpkH/Y97IXS1bKleYKe5Hoh/QjMWKIagMr8nY/A==";
            signingKey = "sg2O8EAvfsPI36RT4uqevZLD1XLG7b3k6O6g7mQMc9Ig8N4vZuiM/8xkhk852dZebLGx7VqEwgCrl4aMCi/whw==";
          };
          mongo = {
            connect = "mongodb://127.0.0.1:27017/?replicaSet=rs0";
            database = "coordinator";
            log = "log";
            spaces = "spaces";
          };
          spaceStatus = {
            runSeconds = 5;
            deletionPeriodDays = 0;
          };
          defaultLimits = {
            spaceMembersRead = 1000;
            spaceMembersWrite = 1000;
            sharedSpacesLimit = 1000;
          };
          networkStorePath = ".";
        }
        // getCommonOptions 1104;
      };

      services.any-sync-filenode = {
        enable = true;
        config = {
          network = networkConfig;
        }
        // {
          account = {
            peerId = "12D3KooWNLZmGeHbWVJsVMmBCwdrsyEdTBj6HydakagT7sRgDBtH";
            peerKey = "unpzbfaBBAY+HcxyQBCg0AVtGoMyqR4bsMOm1fU/GCa6CMc4xsqWoIydrk1T9OqiEU5UHr4IIXqN95O4X2iA1g==";
            signingKey = "unpzbfaBBAY+HcxyQBCg0AVtGoMyqR4bsMOm1fU/GCa6CMc4xsqWoIydrk1T9OqiEU5UHr4IIXqN95O4X2iA1g==";
          };

          s3Store = {
            bucket = "any-sync-test-bucket";
            indexBucket = "any-sync-test-bucket";
            maxThreads = 16;
            profile = "default";
            region = "us-east-1";
            endpoint = "http://127.0.0.1:9000";
            forcePathStyle = true;
            credentials = {
              accessKey = "garageTestAccessKey";
              secretKey = "garage-test-secret-key-for-tests";
            };
          };

          redis = {
            isCluster = false;
            url = "redis://127.0.0.1:6379?dial_timeout=3&read_timeout=6s";
          };

          networkStorePath = ".";
        }
        // getCommonOptions 1105;
      };

      services.any-sync-node = {
        enable = true;
        replicas =
          lib.imap1
            (i: opts: {
              config = {
                network = networkConfig;
              }
              // {
                account = {
                  peerId = opts.peerId;
                  peerKey = opts.peerKey;
                  signingKey = opts.signingKey;
                };
                apiServer.listenAddr = "0.0.0.0:808${toString i}";
                space = {
                  gcTTL = 60;
                  syncPeriod = 600;
                };
                nodeSync = {
                  periodicSyncHours = 2;
                  syncOnStart = true;
                };

                networkStorePath = ".";
              }
              // getCommonOptions opts.port
              // (opts.extraConfig or { });
            })
            [
              {
                peerId = "12D3KooWQFamdVnYhGqda7un21XtQcZu8fPnmU5ARgDvuJiRGgNq";
                peerKey = "MOSek7QTbMbS0D56judvhLM1C8IWASbobszsX+AEKmDWeWK/N9PXEn+SOdFtMvSkkq3Ivg2AeXQgqJp1DEJDJg==";
                signingKey = "MOSek7QTbMbS0D56judvhLM1C8IWASbobszsX+AEKmDWeWK/N9PXEn+SOdFtMvSkkq3Ivg2AeXQgqJp1DEJDJg==";
                port = 1101;
              }
              {
                peerId = "12D3KooWDRVzZ1zeoHb6gS8Pez33mYUNxdmzVfE6R6mUruXSCB6s";
                peerKey = "NlqXQj7RyEd/SlW3q3V9mfwYnrMHadxGIfbvf7UtdEo1kzxtMUAMfP/wWxP/4gqiwCNrVdgii5sUku5GbwWyRA==";
                signingKey = "NlqXQj7RyEd/SlW3q3V9mfwYnrMHadxGIfbvf7UtdEo1kzxtMUAMfP/wWxP/4gqiwCNrVdgii5sUku5GbwWyRA==";
                port = 1102;
                extraConfig.storage.path = "/var/lib/any-sync/node-2/custom-storage";
              }
              {
                peerId = "12D3KooWKhZoPy68FJAcmnm6YjetxvAfndgfcrqgcyq7NCnEJ3Zn";
                peerKey = "pgOqz9EL+eVvKn/V54Bg7xfcUkRF0D3HgM3eJEL7kw2S1vS0GtqMWlp/zYd6YIq+Do6EWGBapzGy68VQUd3EjQ==";
                signingKey = "pgOqz9EL+eVvKn/V54Bg7xfcUkRF0D3HgM3eJEL7kw2S1vS0GtqMWlp/zYd6YIq+Do6EWGBapzGy68VQUd3EjQ==";
                port = 1103;
                extraConfig.storage.anyStorePath = "/var/lib/any-sync/node-3/custom-anyStorage";
              }
            ];
      };

      environment.systemPackages = [
        pkgs.mongosh
        pkgs.valkey
        pkgs.awscli2
        pkgs.strace
        pkgs.curl
        pkgs.netcat-openbsd
      ];
    };

    client = { pkgs, lib, ... }: {
      imports = [
        nixosModules.any-sync-consensus
        nixosModules.any-sync-coordinator
        nixosModules.any-sync-filenode
      ];
      users.groups.any-sync-test = { };
      users.groups.any-sync-mixed = { };
      users.users.any-sync-default-group-test = {
        isNormalUser = true;
        group = "any-sync";
      };
      users.users.any-sync-test = {
        isNormalUser = true;
        group = "any-sync-test";
      };
      services.any-sync-consensus = {
        enable = true;
        user = "any-sync-test";
        group = "any-sync-test";
        config = { };
      };
      services.any-sync-coordinator = {
        enable = true;
        group = "any-sync-mixed";
        config = { };
      };
      services.any-sync-filenode = {
        enable = true;
        user = "any-sync-default-group-test";
        config = { };
      };
      systemd.services.any-sync-consensus.wantedBy = lib.mkForce [ ];
      systemd.services.any-sync-coordinator.wantedBy = lib.mkForce [ ];
      systemd.services.any-sync-filenode.wantedBy = lib.mkForce [ ];

      networking = {
        useDHCP = false;
        interfaces.eth1.ipv4.addresses = [
          {
            address = "192.168.0.2";
            prefixLength = 24;
          }
        ];
      };

      environment.systemPackages = [ pkgs.any-sync-tools ];
    };
  };

  testScript = ''
    import re
    from test_driver.errors import RequestedAssertionFailed

    def assert_unit_relation(property_name, unit, dependency):
        relations = server.succeed(
            f"systemctl show --property={property_name} --value {unit}"
        ).split()
        assert dependency in relations, (
            f"{dependency} missing from {property_name} for {unit}: {relations}"
        )

    start_all()

    multi_user_wants = server.succeed(
        "systemctl show --property=Wants --value multi-user.target"
    ).split()
    for backend in (
        "mongodb.service",
        "redis-anysync-files.service",
        "garage.service",
    ):
        assert backend not in multi_user_wants, (
            f"{backend} unexpectedly wanted directly by multi-user.target"
        )

    # Wait for MongoDB to be ready with replica set
    server.wait_for_unit("mongodb.service");
    server.wait_for_open_port(27017);

    # Wait for replica set to be initialized (change streams need replica set)
    server.succeed("for i in $(seq 1 30); do (mongosh --host 127.0.0.1:27017 --quiet --eval 'quit(rs.status().myState == 1 ? 0 : 1)' 2>/dev/null || mongo --host 127.0.0.1:27017 --quiet --eval 'quit(rs.status().myState == 1 ? 0 : 1)' 2>/dev/null) && exit 0; sleep 1; done; exit 1")
    server.succeed("mongosh --host 127.0.0.1:27017 --quiet --eval 'quit(rs.conf()._id == \"rs0\" ? 0 : 1)' 2>/dev/null || mongo --host 127.0.0.1:27017 --quiet --eval 'quit(rs.conf()._id == \"rs0\" ? 0 : 1)'")
    server.wait_for_unit("redis-anysync-files.service")
    server.wait_for_open_port(6379)
    server.succeed("valkey-cli -p 6379 PING | grep -qx PONG")
    server.succeed("valkey-cli -p 6379 BF.ADD anysync-test-bloom probe | grep -qx 1")
    server.succeed("valkey-cli -p 6379 BF.EXISTS anysync-test-bloom probe | grep -qx 1")
    aws_env = "AWS_ACCESS_KEY_ID=garageTestAccessKey AWS_SECRET_ACCESS_KEY=garage-test-secret-key-for-tests AWS_DEFAULT_REGION=us-east-1 AWS_MAX_ATTEMPTS=1 NO_PROXY=127.0.0.1,localhost no_proxy=127.0.0.1,localhost"
    aws = "timeout --foreground --signal=KILL 45s aws --cli-error-format legacy --cli-connect-timeout 5 --cli-read-timeout 5 --endpoint-url http://127.0.0.1:9000"
    def wait_for_garage(command, http_diagnostic=False):
        try:
            server.wait_until_succeeds(f"( {command} ) > /dev/null 2>&1", timeout=120)
        except RequestedAssertionFailed as error:
            try:
                if http_diagnostic and str(error).startswith("action timed out after "):
                    http = "curl -q --noproxy '*' --silent --head --max-time 5 --output /dev/null --write-out '\\n[HTTP status=%{http_code}]\\n' http://127.0.0.1:9000/any-sync-test-bucket 2>/dev/null"
                    _, output = server.execute(f"set +e; {{ ( {http} ); rc=$?; printf '\\n[probe exit=%s]\\n' \"$rc\"; }} 2>/dev/null | {{ head -c 8192; cat >/dev/null; }} 2>/dev/null", timeout=20)
                    match = re.fullmatch(r"\s*\[HTTP status=([0-9]{3})\]\s*\[probe exit=([0-9]+)\]\s*", output)
                    if match:
                        log.info(f"Garage HTTP diagnostic: HTTP status={match.group(1)}, probe exit={match.group(2)}")
                    else:
                        log.info("Garage HTTP diagnostic output unavailable")
            except Exception:
                pass
            try:
                if http_diagnostic and str(error).startswith("action timed out after "):
                    _, output = server.execute(
                        f"exec 2>/dev/null; export {aws_env}; " + """
                        set +e
                        for name in HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy; do
                          if printenv "$name" >/dev/null; then
                            echo "$name=present"
                          else
                            echo "$name=absent"
                          fi
                        done
                        memory_counters() {
                          echo "[memory pressure]"
                          head -c 4096 /proc/pressure/memory
                          echo "[OOM counters]"
                          grep -E '^(oom_kill|pgscan_kswapd|pgscan_direct) ' /proc/vmstat
                          cg=$(awk -F: '$1 == "0" {print $3}' /proc/self/cgroup)
                          for file in memory.events memory.pressure; do
                            echo "[cgroup $file]"
                            head -c 4096 "/sys/fs/cgroup$cg/$file"
                          done
                        }
                        memory_counters
                        echo "[trace probe]"
                        (ulimit -f 2048; timeout --foreground --signal=KILL 50s \\
                          strace --kill-on-exit -f -tt -T -o /run/garage-aws.strace \\
                            -e trace=execve,execveat,connect,poll,ppoll,select,pselect6,epoll_wait,epoll_pwait,futex,wait4,waitid,nanosleep,clock_nanosleep \\
                            """ + aws + """ s3api head-bucket --bucket any-sync-test-bucket >/dev/null 2>&1)
                        echo "[trace probe exit=$?]"
                        memory_counters
                        if [ -s /run/garage-aws.strace ]; then
                          echo "[trace, first 16384 bytes]"
                          head -c 16384 /run/garage-aws.strace
                          echo "[trace, last 8192 bytes]"
                          tail -c 8192 /run/garage-aws.strace
                        else
                          echo "[strace trace unavailable/empty; stderr suppressed]"
                        fi
                        """, timeout=60
                    )
                    log.info(f"Garage AWS trace diagnostic:\n{output}")
            except Exception:
                try:
                    log.info("Garage AWS trace diagnostic failed or timed out; preserving original failure")
                except Exception:
                    pass
            try:
                if str(error).startswith("action timed out after "):
                    if http_diagnostic:
                        _, output = server.execute(f"set +e; {{ ( {command} ) >/dev/null 2>&1; rc=$?; printf '\\n[probe exit=%s]\\n' \"$rc\"; }} 2>/dev/null", timeout=55)
                        match = re.fullmatch(r"\s*\[probe exit=([0-9]+)\]\s*", output)
                        if match:
                            log.info(f"Garage readiness diagnostic: probe exit={match.group(1)}")
                        else:
                            log.info("Garage readiness diagnostic output unavailable")
                    else:
                        _, output = server.execute(f"set +e; {{ ( {command} ) >/dev/null 2>&1; rc=$?; printf '\\n[probe exit=%s]\\n' \"$rc\"; }} 2>/dev/null", timeout=20)
                        match = re.fullmatch(r"\s*\[probe exit=([0-9]+)\]\s*", output)
                        if match:
                            log.info(f"Garage readiness diagnostic: probe exit={match.group(1)}")
                        else:
                            log.info("Garage readiness diagnostic output unavailable")
            except Exception:
                pass
            raise

    wait_for_garage("systemctl is-active garage.service")
    wait_for_garage("timeout --foreground --signal=KILL 5s nc -z -v -w 2 127.0.0.1 9000")
    wait_for_garage(f"export {aws_env}; {aws} s3api head-bucket --bucket any-sync-test-bucket", http_diagnostic=True)
    server.succeed(f"export {aws_env}; printf any-sync-test > /tmp/probe && {aws} s3api put-object --bucket any-sync-test-bucket --key probe --body /tmp/probe && {aws} s3api get-object --bucket any-sync-test-bucket --key probe /tmp/probe-downloaded && cmp -s /tmp/probe /tmp/probe-downloaded")
    status, output = server.execute(f"export {aws_env}; export AWS_SECRET_ACCESS_KEY=wrong-secret-key-for-tests; {aws} s3api get-object --bucket any-sync-test-bucket --key probe /tmp/probe-downloaded 2>&1")
    assert status != 0, output
    assert re.fullmatch(r"(aws: \[ERROR\]: )?An error occurred \(AccessDenied\) when calling the GetObject operation( \(reached max retries: 0\))?: Forbidden: Invalid signature", output.strip()), output

    client.copy_from_host("${clientConfigPath}", "/tmp/any-sync-client.yml")
    client.copy_from_host("${unreachableClientConfigPath}", "/tmp/unreachable-client.yml")
    client.copy_from_host("${mixedResultClientConfigPath}", "/tmp/mixed-result-client.yml")
    client.copy_from_host("${nonCoordinatorYamuxClientConfigPath}", "/tmp/non-coordinator-yamux-client.yml")
    client.copy_from_host("${nonCoordinatorQuicClientConfigPath}", "/tmp/non-coordinator-quic-client.yml")
    client.succeed("getent passwd any-sync-test | grep -q '/home/any-sync-test'")
    client.succeed("systemctl show --property=User --value any-sync-consensus.service | grep -qx any-sync-test")
    client.succeed("systemctl show --property=Group --value any-sync-consensus.service | grep -qx any-sync-test")
    client.succeed("id -gn any-sync | grep -qx any-sync-mixed")
    client.succeed("systemctl show --property=User --value any-sync-coordinator.service | grep -qx any-sync")
    client.succeed("systemctl show --property=Group --value any-sync-coordinator.service | grep -qx any-sync-mixed")
    client.succeed("id -gn any-sync-default-group-test | grep -qx any-sync")
    client.succeed("systemctl show --property=User --value any-sync-filenode.service | grep -qx any-sync-default-group-test")
    client.succeed("systemctl show --property=Group --value any-sync-filenode.service | grep -qx any-sync")

    for property_name in ("Wants", "After"):
        relations = client.succeed(f"systemctl show --property={property_name} --value any-sync-filenode.service").split()
        for provider in ("minio.service", "garage.service"):
            assert provider not in relations, (property_name, provider, relations)

    # Wait for services to be up
    server.wait_for_unit("any-sync-consensus.service");
    server.wait_for_unit("any-sync-coordinator.service");
    server.wait_for_unit("any-sync-filenode.service");
    server.wait_for_unit("any-sync-node-1.service");
    server.wait_for_unit("any-sync-node-2.service");
    server.wait_for_unit("any-sync-node-3.service");

    # node-1
    server.wait_for_open_port(1101);  # tcp yamux
    server.wait_until_succeeds("ss -unl | grep -q :1111");  # quic
    # node-2
    server.wait_for_open_port(1102);  # tcp yamux
    server.wait_until_succeeds("ss -unl | grep -q :1112");  # quic
    # node-3
    server.wait_for_open_port(1103);  # tcp yamux
    server.wait_until_succeeds("ss -unl | grep -q :1113");  # quic
    # coordinator
    server.wait_for_open_port(1104);  # tcp yamux
    server.wait_until_succeeds("ss -unl | grep -q :1114")  # quic
    # filenode
    server.wait_for_open_port(1105);  # tcp yamux
    server.wait_until_succeeds("ss -unl | grep -q :1115");  # quic
    # consesus
    server.wait_for_open_port(1106);  # tcp yamux
    server.wait_until_succeeds("ss -unl | grep -q :1116")  # quic

    # Every daemon schema nests node configuration below `network`; otherwise its
    # secure service has no configured peer types and sends SkipVerify credentials.
    server.succeed("for service in any-sync-consensus any-sync-coordinator any-sync-filenode any-sync-node-{1,2,3}; do config=$(systemctl show --property=ExecStart --value $service.service | sed -n 's|.* -c \\([^ ;]*\\).*|\\1|p'); test -n \"$config\"; grep -q '\"network\":{\"id\":\"6820862ae79bd90018ae22d0\"' \"$config\"; done")

    server.succeed(
        """
        check_storage() {
          service=\"$1\"
          expected_path=\"$2\"
          expected_any_store_path=\"$3\"
          config=$(systemctl show --property=ExecStart --value \"$service\" | sed -n 's|.* -c \\([^ ;]*\\).*|\\1|p')
          test -n \"$config\"
          grep -Fq '\"path\":\"'\"$expected_path\"'\"' \"$config\"
          grep -Fq '\"anyStorePath\":\"'\"$expected_any_store_path\"'\"' \"$config\"
        }

        check_storage any-sync-node-1.service \\
          /var/lib/any-sync/node-1/storage \\
          /var/lib/any-sync/node-1/anyStorage
        check_storage any-sync-node-2.service \\
          /var/lib/any-sync/node-2/custom-storage \\
          /var/lib/any-sync/node-2/anyStorage
        check_storage any-sync-node-3.service \\
          /var/lib/any-sync/node-3/storage \\
          /var/lib/any-sync/node-3/custom-anyStorage
        """
    )

    dependency_edges = [
        ("any-sync-consensus.service", "mongodb.service"),
        ("any-sync-coordinator.service", "mongodb.service"),
        ("any-sync-coordinator.service", "any-sync-consensus.service"),
        ("any-sync-filenode.service", "redis-anysync-files.service"),
        ("any-sync-filenode.service", "garage.service"),
        ("any-sync-filenode.service", "any-sync-consensus.service"),
        ("any-sync-filenode.service", "any-sync-coordinator.service"),
    ]
    for replica in range(1, 4):
        for dependency in (
            "any-sync-filenode.service",
            "any-sync-consensus.service",
            "any-sync-coordinator.service",
        ):
            dependency_edges.append((f"any-sync-node-{replica}.service", dependency))

    for unit, dependency in dependency_edges:
        assert_unit_relation("After", unit, dependency)
        assert_unit_relation("Wants", unit, dependency)
    server.succeed("for dir in consensus coordinator file-node node-1 node-2 node-3; do su -s /bin/sh any-sync -c \"test -w /var/lib/any-sync/$dir\"; done")
    client.fail("any-sync-netcheck -c /tmp/unreachable-client.yml")
    mixed_status, mixed_output = client.execute(
        "any-sync-netcheck -c /tmp/mixed-result-client.yml 2>&1"
    )
    assert mixed_status == 1, mixed_output
    assert "success" in mixed_output, mixed_output
    assert '"addr": "192.168.0.1:1104"' in mixed_output, mixed_output

    for config_path, expected_address in (
        ("/tmp/non-coordinator-yamux-client.yml", "192.168.0.1:1101"),
        ("/tmp/non-coordinator-quic-client.yml", "192.168.0.1:1111"),
    ):
        status, output = client.execute(
            f"timeout 20s any-sync-netcheck -c {config_path} 2>&1"
        )
        assert status == 1, output
        assert "configuration request error" in output, output
        assert f'"addr": "{expected_address}"' in output, output

    client.succeed("any-sync-netcheck -c /tmp/any-sync-client.yml");
  '';
}
