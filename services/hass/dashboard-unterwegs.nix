# "Unterwegs" dashboard (sidebar): BVG/VBB departures + DHL Packstation,
# YAML mode, generated here.
#
# Entity IDs come from the stop device names (berlin_transport hub stops:
# "<stop name> Departures"); after renaming a stop, check them here.
{ pkgs, ... }:

let
  departures = entity: {
    type = "custom:berlin-transport-card";
    entities = [ entity ];
    show_stop_name = true;
    max_entries = 6;
    show_cancelled = true;
    show_delay = true;
    show_absolute_time = true;
    show_relative_time = true;
    show_warnings = true;
  };

  section = title: cards: {
    type = "grid";
    cards = [
      {
        type = "heading";
        heading = title;
      }
    ]
    ++ cards;
  };

  dashboard = {
    title = "Unterwegs";
    views = [
      {
        title = "Unterwegs";
        path = "unterwegs";
        icon = "mdi:bus-clock";
        type = "sections";
        max_columns = 3;
        sections = [
          (section "Landsberger Allee" [
            (departures "sensor.s_landsberger_allee_berlin_departures")
            (departures "sensor.landsberger_allee_petersburger_str_berlin_departures")
            (departures "sensor.strassmannstr_berlin_departures")
          ])
          (section "Jungfernheide" [
            (departures "sensor.s_u_jungfernheide_bhf_berlin_departures")
            (departures "sensor.goslarer_platz_berlin_departures")
          ])
          (section "Packstation" [
            {
              type = "custom:dhl-packstation-overview-card"; # all configured stations
              show_station_map = false;
              show_package_alarm = true;
            }
          ])
          # vacation mode (services/hass/vacation.nix)
          (section "Urlaub" [
            {
              type = "tile";
              entity = "input_boolean.vacation_mode";
              features = [ { type = "toggle"; } ];
              features_position = "inline";
            }
            {
              type = "entities";
              entities = [
                "input_datetime.vacation_depart"
                "input_datetime.vacation_return"
                "sensor.vacation_preheat_at"
                "sensor.vacation_open_windows"
                "sensor.vacation_offline_devices"
              ];
            }
          ])
        ];
      }
    ];
  };

  dashboardFile = (pkgs.formats.yaml { }).generate "unterwegs.yaml" dashboard;
in
{
  # YAML dashboard read straight from the store (absolute filename)
  services.home-assistant.config.lovelace.dashboards.dashboard-unterwegs = {
    mode = "yaml";
    filename = "${dashboardFile}";
    title = "Unterwegs";
    icon = "mdi:bus-clock";
    show_in_sidebar = true;
  };
}
