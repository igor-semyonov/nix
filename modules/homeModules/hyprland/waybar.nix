{...}: {
  flake.homeModules.waybar = {...}: {
    # The stylesheet below is the whole theme.
    stylix.targets.waybar.enable = false;

    programs.waybar = {
      enable = true;
      settings = {
        mainBar = {
          layer = "top";
          position = "left";
          exclusive = true;
          passthrough = false;
          fixed-center = true;
          ipc = true;
          margin-top = 3;
          margin-left = 4;
          margin-right = 4;
          spacing = 30;

          modules-left = [
            "hyprland/workspaces"
            "cpu"
            "temperature"
            "memory"
          ];

          modules-center = [
            "clock"
            "custom/notification"
          ];

          modules-right = [
            "privacy"
            "tray"
            "network"
            "bluetooth"
            "pulseaudio"
            "pulseaudio#microphone"
            "custom/power"
            # "battery"
          ];

          # backlight = {
          #   interval = 2;
          #   align = 0;
          #   rotate = 0;
          #   format = "{icon} {percent}%";
          #   format-icons = ["󰃞" "󰃟" "󰃝" "󰃠"];
          #   icon-size = 20;
          #   on-scroll-up = "brightnessctl set +5%";
          #   on-scroll-down = "brightnessctl set 5%-";
          #   smooth-scrolling-threshold = 1;
          # };

          # battery = {
          #   interval = 60;
          #   align = 0;
          #   rotate = 0;
          #   full-at = 100;
          #   design-capacity = false;
          #   states = {
          #     good = 95;
          #     warning = 30;
          #     critical = 20;
          #   };
          #   format = "<big>{icon}</big>  {capacity}%";
          #   format-charging = " {capacity}%";
          #   format-plugged = " {capacity}%";
          #   format-full = "{icon} Full";
          #   format-alt = "{icon} {time}";
          #   format-icons = [
          #     ""
          #     ""
          #     ""
          #     ""
          #     ""
          #   ];
          #   format-time = "{H}h {M}min";
          #   tooltip = true;
          #   tooltip-format = "{timeTo} {power}w";
          # };

          bluetooth = {
            format = "";
            format-connected = " {num_connections}";
            tooltip-format = " {device_alias}";
            tooltip-format-connected = "{device_enumerate}";
            tooltip-format-enumerate-connected = "Name: {device_alias}\nBattery: {device_battery_percentage}%";
            on-click = "blueman-manager";
          };

          clock = {
            rotate = 90;
            format = "{:%b %d \n %H:%M}";
            format-alt = " {:%H:%M   %Y, %d %B, %A}";
            tooltip-format = "<tt><small>{calendar}</small></tt>";
            calendar = {
              mode = "year";
              mode-mon-col = 3;
              weeks-pos = "right";
              on-scroll = 1;
              format = {
                months = "<span color='#f5a97f'><b>{}</b></span>";
                days = "<span color='#a5adce'><b>{}</b></span>";
                weeks = "<span color='#8087a2'><b>W{}</b></span>";
                weekdays = "<span color='#b7bdf8'><b>{}</b></span>";
                today = "<span color='#ed8796'><b><u>{}</u></b></span>";
              };
            };
          };

          cpu = {
            format = "󰍛 {usage}%";
            interval = 1;
          };

          "hyprland/workspaces" = {
            all-outputs = true;
            format = "{name}";
            on-click = "activate";
            show-special = false;
            sort-by-number = true;
          };

          memory = {
            interval = 2;
            format = "󰾆 {used:0.1f}G";
            format-alt = "󰾆 {percentage}%";
            format-alt-click = "click";
            tooltip = true;
            tooltip-format = "{used:0.1f}GB/{total:0.1f}G";
            # on-click-right = "foot --title btop sh -c 'btop'";
          };

          privacy = {
            icon-size = 28;
            modules = [
              {
                type = "screenshare";
                tooltip = true;
              }
            ];
          };

          pulseaudio = {
            format = "{icon} {volume}%";
            format-muted = "";
            format-icons = {
              default = [
                ""
                ""
                " "
              ];
            };
            on-click = "pavucontrol";
            on-scroll-up = "pamixer -i 5";
            on-scroll-down = "pamixer -d 5";
            scroll-step = 5;
            on-click-right = "pamixer -t";
            smooth-scrolling-threshold = 1;
            ignored-sinks = ["Easy Effects Sink"];
          };

          "pulseaudio#microphone" = {
            format = "{format_source}";
            format-source = " {volume}%";
            format-source-muted = "";
            on-click = "pavucontrol";
            on-click-right = "pamixer --default-source -t";
            on-scroll-up = "pamixer --default-source -i 5";
            on-scroll-down = "pamixer --default-source -d 5";
          };

          temperature = {
            interval = 10;
            tooltip = false;
            # k10temp (AMD Tctl) by PCI address: hwmonN numbering varies between boots,
            # and hwmon1 here is an NVMe drive.
            hwmon-path-abs = "/sys/devices/pci0000:00/0000:00:18.3/hwmon";
            input-filename = "temp1_input";
            critical-threshold = 82;
            format-critical = "{icon} {temperatureC}°C";
            format = "󰈸 {temperatureC}°C";
          };

          tray = {
            spacing = 20;
          };

          network = {
            format-wifi = "󰤨 {signalStrength}%";
            format-ethernet = "󰈀";
            format-disconnected = "󰤭";
            tooltip-format = "{ifname} {ipaddr}/{cidr}\n {bandwidthDownBytes}  {bandwidthUpBytes}";
            tooltip-format-wifi = "{essid} {signalStrength}%\n{ipaddr}/{cidr}\n {bandwidthDownBytes}  {bandwidthUpBytes}";
            on-click = "nm-connection-editor";
            interval = 2;
          };

          "custom/power" = {
            format = "⏻";
            tooltip = false;
            on-click = "power-menu";
          };

          "custom/notification" = {
            tooltip = false;
            format = "{icon}";
            format-icons = {
              notification = "<span foreground='red'><sup></sup></span>";
              none = "";
              dnd-notification = "<span foreground='red'><sup></sup></span>";
              dnd-none = "";
              inhibited-notification = "<span foreground='red'><sup></sup></span>";
              inhibited-none = "";
              dnd-inhibited-notification = "<span foreground='red'><sup></sup></span>";
              dnd-inhibited-none = "";
            };
            return-type = "json";
            exec-if = "which swaync-client";
            exec = "swaync-client -swb";
            on-click = "swaync-client -t -sw";
            on-click-right = "swaync-client -d -sw";
            escape = true;
          };
        };
      };
      style = ''
        @define-color orange #e8590c;
        @define-color ember #a63a00;
        @define-color cream #fff1e0;
        @define-color purple #7b2cbf;
        @define-color violet #c77dff;
        @define-color night #240046;

        * {
          font-family: "JetBrainsMono Nerd Font";
          font-weight: bold;
          min-height: 0;
          font-size: 100%;
          font-feature-settings: '"zero", "ss01", "ss02", "ss03", "ss04", "ss05", "cv31"';
          padding: 0px;
          margin-top: 1px;
          margin-bottom: 1px;
        }

        window#waybar {
          background: transparent;
        }

        .modules-left,
        .modules-center,
        .modules-right {
          background: linear-gradient(180deg, @orange, @ember);
          border: 3px solid @purple;
          border-radius: 14px;
          padding: 6px 0px;
          box-shadow: 0px 0px 8px 2px alpha(@violet, 0.6);
        }

        tooltip {
          background: @night;
          border: 2px solid @orange;
          border-radius: 10px;
        }

        tooltip label {
          color: @cream;
          margin: 0px 5px;
        }

        #backlight,
        #battery,
        #bluetooth,
        #clock,
        #cpu,
        #custom-notification,
        #custom-power,
        #memory,
        #network,
        #privacy,
        #pulseaudio,
        #temperature,
        #tray,
        #workspaces {
          color: @cream;
          padding: 2px 10px;
          border-radius: 8px;
        }

        #bluetooth:hover,
        #clock:hover,
        #custom-notification:hover,
        #network:hover,
        #pulseaudio:hover {
          background: alpha(@night, 0.35);
        }

        #workspaces button {
          padding: 2px;
          margin: 2px 4px;
          color: alpha(@cream, 0.6);
          border-radius: 8px;
        }

        #workspaces button.active {
          color: @cream;
          background: @purple;
          box-shadow: inset 0px 0px 0px 2px @violet;
        }

        #workspaces button.urgent {
          color: @night;
          background: @violet;
        }

        #workspaces button:hover {
          color: @night;
          background: @violet;
        }

        #custom-power {
          color: @violet;
          font-size: 130%;
        }

        #custom-power:hover {
          color: @cream;
          background: @purple;
        }

        #pulseaudio.muted,
        #pulseaudio.source-muted,
        #network.disconnected,
        #bluetooth.off {
          color: alpha(@cream, 0.45);
        }

        @keyframes blink {
          to {
            background: @violet;
            color: @night;
          }
        }

        #temperature.critical,
        #battery.critical:not(.charging) {
          background: @purple;
          animation-name: blink;
          animation-duration: 0.5s;
          animation-timing-function: linear;
          animation-iteration-count: infinite;
          animation-direction: alternate;
        }

        #privacy {
          color: @violet;
        }

        #tray > .needs-attention {
          background: @purple;
        }
      '';
    };
  };
}
