# nixnas.apps.envoy — Envoy as the NAS HTTPS reverse proxy (no Traefik).
# Certificates via NixOS security.acme DNS-01 (Cloudflare token from opnix).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixnas.apps.envoy;
  yamlFormat = pkgs.formats.yaml { };
  hosts = cfg.vhosts;
  cname = host: "vhost-" + lib.replaceStrings [ "." ] [ "-" ] host;

  tlsContext = host: {
    "@type" = "type.googleapis.com/envoy.extensions.transport_sockets.tls.v3.DownstreamTlsContext";
    common_tls_context = {
      tls_params = {
        tls_minimum_protocol_version = "TLSv1_3";
        ecdh_curves = [
          "X25519MLKEM768"
          "X25519"
          "P-256"
        ];
      };
      alpn_protocols = [
        "h2"
        "http/1.1"
      ];
      tls_certificates = [
        {
          certificate_chain.filename = "/var/lib/acme/${host}/fullchain.pem";
          private_key.filename = "/var/lib/acme/${host}/key.pem";
        }
      ];
    };
  };

  routerFilter = {
    name = "envoy.filters.http.router";
    typed_config."@type" = "type.googleapis.com/envoy.extensions.filters.http.router.v3.Router";
  };

  hcm = host: {
    "@type" =
      "type.googleapis.com/envoy.extensions.filters.network.http_connection_manager.v3.HttpConnectionManager";
    stat_prefix = "https_${cname host}";
    codec_type = "AUTO";
    route_config = {
      name = "local_route";
      virtual_hosts = [
        {
          name = cname host;
          domains = [ host ];
          routes = [
            {
              match.prefix = "/";
              route.cluster = cname host;
            }
          ];
        }
      ];
    };
    http_filters = [ routerFilter ];
  };

  filterChain = host: {
    filter_chain_match.server_names = [ host ];
    transport_socket = {
      name = "envoy.transport_sockets.tls";
      typed_config = tlsContext host;
    };
    filters = [
      {
        name = "envoy.filters.network.http_connection_manager";
        typed_config = hcm host;
      }
    ];
  };

  cluster = host: vh: {
    name = cname host;
    type = "STATIC";
    connect_timeout = "5s";
    load_assignment = {
      cluster_name = cname host;
      endpoints = [
        {
          lb_endpoints = [
            {
              endpoint.address.socket_address = {
                address = vh.upstreamAddr;
                port_value = vh.upstreamPort;
              };
            }
          ];
        }
      ];
    };
  };

  redirectListener = {
    name = "http";
    address.socket_address = {
      address = "0.0.0.0";
      port_value = 80;
    };
    filter_chains = [
      {
        filters = [
          {
            name = "envoy.filters.network.http_connection_manager";
            typed_config = {
              "@type" =
                "type.googleapis.com/envoy.extensions.filters.network.http_connection_manager.v3.HttpConnectionManager";
              stat_prefix = "http_redirect";
              codec_type = "AUTO";
              route_config = {
                name = "redirect";
                virtual_hosts = [
                  {
                    name = "redirect";
                    domains = [ "*" ];
                    routes = [
                      {
                        match.prefix = "/";
                        redirect.https_redirect = true;
                      }
                    ];
                  }
                ];
              };
              http_filters = [ routerFilter ];
            };
          }
        ];
      }
    ];
  };

  envoyConfig = {
    # The nixpkgs Envoy build does not embed a valid compiled GIT SHA; setting
    # a positive override makes Envoy use this value for server.version instead
    # of failing startup on the revision check.
    stats_server_version_override = 1;
    admin.address.socket_address = {
      address = "127.0.0.1";
      port_value = 9901;
    };
    # Push Envoy stats (as StatsD) to the statsd_exporter container on loopback.
    stats_flush_interval = "5s";
    stats_sinks = [
      {
        name = "envoy.stat_sinks.statsd";
        typed_config = {
          "@type" = "type.googleapis.com/envoy.config.metrics.v3.StatsdSink";
          address.socket_address = {
            address = "127.0.0.1";
            port_value = 9125;
          };
        };
      }
    ];
    static_resources = {
      listeners = [
        {
          name = "https";
          address.socket_address = {
            address = "0.0.0.0";
            port_value = 443;
          };
          listener_filters = [
            {
              name = "envoy.filters.listener.tls_inspector";
              typed_config."@type" =
                "type.googleapis.com/envoy.extensions.filters.listener.tls_inspector.v3.TlsInspector";
            }
          ];
          filter_chains = map filterChain (lib.attrNames hosts);
        }
        redirectListener
      ];
      clusters = lib.mapAttrsToList cluster hosts;
    };
  };
in
{
  options.nixnas.apps.envoy = {
    enable = lib.mkEnableOption "Envoy HTTPS reverse proxy (ACME DNS-01)";

    acmeEmail = lib.mkOption {
      type = lib.types.str;
      default = "andrew@goyangi.io";
    };

    vhosts = lib.mkOption {
      default = {
        "bao.goyangi.io" = {
          upstreamAddr = "127.0.0.1";
          upstreamPort = 8200;
        };
      };
      description = "Hostname -> local upstream (host:port). Each host gets its own ACME cert via Cloudflare DNS-01.";
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            upstreamAddr = lib.mkOption {
              type = lib.types.str;
              default = "127.0.0.1";
            };
            upstreamPort = lib.mkOption { type = lib.types.port; };
          };
        }
      );
    };
  };

  config = lib.mkIf cfg.enable {
    users.groups.envoy = { };
    users.users.envoy = {
      isSystemUser = true;
      group = "envoy";
    };

    environment.etc."nixnas/envoy.yaml".source = yamlFormat.generate "envoy.yaml" envoyConfig;

    systemd.services.envoy = {
      description = "Envoy reverse proxy (nixnas)";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      restartTriggers = [ config.environment.etc."nixnas/envoy.yaml".source ];
      serviceConfig = {
        ExecStart = "${pkgs.envoy}/bin/envoy -c /etc/nixnas/envoy.yaml --log-level info";
        User = "envoy";
        Group = "envoy";
        Restart = "on-failure";
        AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
        CapabilityBoundingSet = [ "CAP_NET_BIND_SERVICE" ];
      };
    };

    security.acme = {
      acceptTerms = true;
      defaults.email = cfg.acmeEmail;
      certs = lib.genAttrs (lib.attrNames cfg.vhosts) (host: {
        dnsProvider = "cloudflare";
        # The LAN resolver returns an internal CNAME for goyangi.io, which
        # breaks lego's SOA-based zone discovery; use a public resolver here.
        dnsResolver = "1.1.1.1:53";
        environmentFile = "/run/nixnas/acme.env";
        group = "envoy";
        reloadServices = [ "envoy.service" ];
      });
    };

    networking.firewall.allowedTCPPorts = [
      80
      443
    ];
  };
}
