# Vacation mode (input_boolean.vacation_mode) plus helpers.
# Imported from services/hass/default.nix, dashboard in dashboard-unterwegs.nix.
#
# Toggle by hand, or schedule it: vacation mode switches on at
# input_datetime.vacation_depart and off at input_datetime.vacation_return
# (both missed times are caught up after a restart).
#
# While on:
#   - heating: every climate.* holds ecoTemperature (14 °C).
#     The previous mode + setpoint are kept in input_text.vacation_heating_saved
#     and restored preheatHours (1 h) before input_datetime.vacation_return
#     (or when vacation mode is switched off).
#     The return date only counts if it lies after the moment vacation mode was
#     switched on (input_datetime.vacation_started), so last trip's date is ignored.
#   - start: all lights off, playing media stopped, washing machine
#     notifications disabled (re-enabled at the end).
#   - presence simulation with the bedroom light: on shortly after sunset,
#     off at a random time between 22:45 and 23:45.
#   - phone alerts for windows/doors opening and for climate/window devices
#     going unavailable (> 10 min); both lists are auto-discovered
#     (binary_sensor device_class door/window/opening/garage_door + climate.*).
#   - status push every day at 19:00.
{ ... }:

let
  ecoTemperature = 14; # °C while away
  preheatHours = 1; # normal heating this long before the return
  bedroomLight = "light.kajplats_e27_cws_globe_1055lm";
  # mobile_app device used for the washing machine notifications too
  phoneDeviceId = "edc521e9a69414c0564c3d0bc70dbc42";
  washingAutomation = "automation.bathroom_washing_machine_notify";

  vacationOn = {
    condition = "state";
    entity_id = "input_boolean.vacation_mode";
    state = "on";
  };

  notify = title: message: {
    action = "script.vacation_notify";
    data = { inherit title message; };
  };

  # Jinja list expressions shared by the template sensors
  openingClasses = "['door', 'window', 'opening', 'garage_door']";
  openings = "states.binary_sensor | selectattr('attributes.device_class', 'defined') | selectattr('attributes.device_class', 'in', ${openingClasses})";
  openNow = "${openings} | selectattr('state', 'eq', 'on') | map(attribute='entity_id') | list";
  offlineNow = "(states.climate | list + ${openings} | list) | selectattr('state', 'eq', 'unavailable') | map(attribute='entity_id') | list";

  names = list: "{{ ${list} | map('state_attr', 'friendly_name') | join(', ') }}";
in
{
  services.home-assistant.config = {
    input_boolean.vacation_mode = {
      name = "Vacation mode";
      icon = "mdi:palm-tree";
    };

    input_datetime = {
      vacation_depart = {
        name = "Vacation depart";
        has_date = true;
        has_time = true;
        icon = "mdi:airplane-takeoff";
      };
      vacation_return = {
        name = "Vacation return";
        has_date = true;
        has_time = true;
        icon = "mdi:home-import-outline";
      };
      vacation_started = {
        name = "Vacation started";
        has_date = true;
        has_time = true;
      };
    };

    # JSON list of [object_id (no "climate."), hvac_mode, temperature];
    # empty = nothing saved. 255 chars max, hence the short ids.
    input_text.vacation_heating_saved = {
      name = "Vacation heating saved";
      max = 255;
    };

    template = [
      {
        sensor = [
          {
            name = "Vacation preheat at";
            unique_id = "vacation_preheat_at";
            device_class = "timestamp";
            icon = "mdi:radiator";
            availability = ''
              {% set r = state_attr('input_datetime.vacation_return', 'timestamp') %}
              {% set s = state_attr('input_datetime.vacation_started', 'timestamp') %}
              {{ is_number(r) and is_number(s) and r > s }}
            '';
            state = ''
              {{ (state_attr('input_datetime.vacation_return', 'timestamp')
                  - ${toString (preheatHours * 3600)})
                 | as_datetime | as_local }}
            '';
          }
          {
            name = "Vacation open windows";
            unique_id = "vacation_open_windows";
            icon = "mdi:window-open-variant";
            state = "{{ ${openNow} | count }}";
            attributes.entities = "{{ ${openNow} }}";
          }
          {
            name = "Vacation offline devices";
            unique_id = "vacation_offline_devices";
            icon = "mdi:lan-disconnect";
            state = "{{ ${offlineNow} | count }}";
            attributes.entities = "{{ ${offlineNow} }}";
          }
        ];
      }
    ];

    "script manual" = {
      vacation_notify = {
        alias = "Vacation: Notify";
        description = "Push to the phone (mobile_app device ${phoneDeviceId}).";
        mode = "queued";
        fields = {
          title.selector.text = { };
          message.selector.text.multiline = true;
        };
        sequence = [
          {
            action = "notify.mobile_app_{{ device_attr('${phoneDeviceId}', 'name') | slugify }}";
            data = {
              title = "{{ title }}";
              message = "{{ message }}";
              data = {
                tag = "vacation";
                priority = "high"; # Android
                ttl = 0;
                push.interruption-level = "time-sensitive"; # iOS
              };
            };
          }
        ];
      };
    };

    "automation manual" = [
      {
        id = "vacation_start";
        alias = "Vacation: Start";
        description = "Vacation mode on: lights off, media stopped, washing machine notifications off. Re-disables the washing automation after a restart (initial_state turns it back on).";
        mode = "queued";
        initial_state = true;
        triggers = [
          {
            trigger = "state";
            entity_id = "input_boolean.vacation_mode";
            from = "off";
            to = "on";
            id = "on";
          }
          {
            trigger = "homeassistant";
            event = "start";
            id = "restart";
          }
        ];
        conditions = [ vacationOn ];
        actions = [
          {
            action = "automation.turn_off";
            target.entity_id = washingAutomation;
            data.stop_actions = true;
          }
          {
            "if" = [
              {
                condition = "trigger";
                id = "on";
              }
            ];
            "then" = [
              {
                action = "input_datetime.set_datetime";
                target.entity_id = "input_datetime.vacation_started";
                data.timestamp = "{{ now().timestamp() }}";
              }
              {
                action = "light.turn_off";
                target.entity_id = "all";
              }
              {
                variables.playing = "{{ states.media_player | selectattr('state', 'eq', 'playing') | map(attribute='entity_id') | list }}";
              }
              {
                "if" = [
                  {
                    condition = "template";
                    value_template = "{{ playing | count > 0 }}";
                  }
                ];
                "then" = [
                  {
                    action = "media_player.media_stop";
                    target.entity_id = "{{ playing }}";
                    continue_on_error = true;
                  }
                ];
              }
              (notify "Vacation mode on" ''
                {% set r = state_attr('input_datetime.vacation_return', 'timestamp') %}
                {% set h = ${toString preheatHours} %}
                Heating at ${toString ecoTemperature} °C.
                {% if is_number(r) and r > now().timestamp() -%}
                Back to normal {{ (r - h * 3600) | timestamp_custom('%a %d.%m. %H:%M') }} (return {{ r | timestamp_custom('%a %d.%m. %H:%M') }}).
                {%- else -%}
                No return date set: heating stays at eco until vacation mode is switched off.
                {%- endif %}
              '')
            ];
          }
        ];
      }

      {
        id = "vacation_end";
        alias = "Vacation: End";
        description = "Vacation mode off: washing machine notifications back on (heating is restored by Vacation: Heating).";
        mode = "queued";
        initial_state = true;
        triggers = [
          {
            trigger = "state";
            entity_id = "input_boolean.vacation_mode";
            from = "on";
            to = "off";
          }
        ];
        actions = [
          {
            action = "automation.turn_on";
            target.entity_id = washingAutomation;
          }
          (notify "Vacation mode off" "Welcome home. Heating restored.")
        ];
      }

      # Scheduled vacations. A restart catches up a missed depart (up to 7 days
      # old, not yet started for this trip) or a missed return.
      {
        id = "vacation_schedule";
        alias = "Vacation: Schedule";
        description = "Vacation mode on at input_datetime.vacation_depart, off at input_datetime.vacation_return.";
        mode = "queued";
        initial_state = true;
        triggers = [
          {
            trigger = "time";
            at = "input_datetime.vacation_depart";
            id = "depart";
          }
          {
            trigger = "time";
            at = "input_datetime.vacation_return";
            id = "return";
          }
          {
            trigger = "homeassistant";
            event = "start";
            id = "start";
          }
        ];
        variables = {
          n = "{{ now().timestamp() }}";
          d = "{{ state_attr('input_datetime.vacation_depart', 'timestamp') | float(0) }}";
          r = "{{ state_attr('input_datetime.vacation_return', 'timestamp') | float(0) }}";
          s = "{{ state_attr('input_datetime.vacation_started', 'timestamp') | float(0) }}";
        };
        actions = [
          {
            choose = [
              {
                conditions = [
                  {
                    condition = "state";
                    entity_id = "input_boolean.vacation_mode";
                    state = "off";
                  }
                  {
                    condition = "template";
                    value_template = ''
                      {{ trigger.id == 'depart'
                         or (trigger.id == 'start' and n - 7 * 86400 < d <= n and s < d
                             and not (r > d and n >= r)) }}
                    '';
                  }
                ];
                sequence = [
                  {
                    action = "input_boolean.turn_on";
                    target.entity_id = "input_boolean.vacation_mode";
                  }
                ];
              }
              {
                conditions = [
                  vacationOn
                  {
                    condition = "template";
                    value_template = "{{ trigger.id in ['return', 'start'] and n >= r and s < r }}";
                  }
                ];
                sequence = [
                  {
                    action = "input_boolean.turn_off";
                    target.entity_id = "input_boolean.vacation_mode";
                  }
                ];
              }
            ];
          }
        ];
      }

      # Reconciles the heating with what it should be right now, so it is
      # correct after any change (toggle, return date, restart).
      {
        id = "vacation_heating";
        alias = "Vacation: Heating";
        description = "Eco setpoint on every thermostat while on vacation; saved mode/setpoint (input_text.vacation_heating_saved) restored at sensor.vacation_preheat_at or when vacation mode goes off.";
        mode = "queued";
        initial_state = true;
        triggers = [
          {
            trigger = "state";
            entity_id = [
              "input_boolean.vacation_mode"
              "sensor.vacation_preheat_at"
            ];
          }
          {
            trigger = "time";
            at = "sensor.vacation_preheat_at";
          }
          {
            trigger = "homeassistant";
            event = "start";
          }
        ];
        actions = [
          {
            variables = {
              saved = "{{ states('input_text.vacation_heating_saved') }}";
              have_saved = "{{ saved not in ['', 'unknown', 'unavailable'] }}";
              # Computed here, not from sensor.vacation_preheat_at: when vacation
              # mode is switched on, this runs before Vacation: Start has updated
              # vacation_started, so the sensor still shows last trip's (past)
              # preheat time and eco would be skipped.
              want_eco = ''
                {% set n = now().timestamp() %}
                {% set turned_on = trigger.platform == 'state'
                   and trigger.entity_id == 'input_boolean.vacation_mode'
                   and trigger.to_state.state == 'on' %}
                {% set s = n if turned_on else state_attr('input_datetime.vacation_started', 'timestamp') | float(0) %}
                {% set r = state_attr('input_datetime.vacation_return', 'timestamp') | float(0) %}
                {{ is_state('input_boolean.vacation_mode', 'on')
                   and not (r > s and n >= r - ${toString (preheatHours * 3600)}) }}
              '';
              eco = ecoTemperature;
              # entity_ids only: script variables cannot hold state objects
              # (they render to a string, which broke the loops below)
              climates = "{{ states.climate | rejectattr('state', 'in', ['unavailable', 'unknown']) | map(attribute='entity_id') | list }}";
            };
          }
          {
            choose = [
              {
                conditions = [
                  {
                    condition = "template";
                    value_template = "{{ want_eco }}";
                  }
                ];
                sequence = [
                  {
                    "if" = [
                      {
                        condition = "template";
                        value_template = "{{ not have_saved }}";
                      }
                    ];
                    "then" = [
                      {
                        action = "input_text.set_value";
                        target.entity_id = "input_text.vacation_heating_saved";
                        data.value = ''
                          {% set ns = namespace(l=[]) %}
                          {% for c in climates %}{% set ns.l = ns.l + [[c[8:], states(c), state_attr(c, 'temperature')]] %}{% endfor %}
                          {{ ns.l | to_json }}
                        '';
                      }
                    ];
                  }
                  {
                    repeat = {
                      for_each = "{{ climates }}";
                      sequence = [
                        {
                          "if" = [
                            {
                              condition = "template";
                              value_template = "{{ is_state(repeat.item, 'off') and 'heat' in state_attr(repeat.item, 'hvac_modes') }}";
                            }
                          ];
                          "then" = [
                            {
                              action = "climate.set_hvac_mode";
                              target.entity_id = "{{ repeat.item }}";
                              data.hvac_mode = "heat";
                              continue_on_error = true;
                            }
                          ];
                        }
                        {
                          action = "climate.set_temperature";
                          target.entity_id = "{{ repeat.item }}";
                          data.temperature = "{{ eco }}";
                          continue_on_error = true;
                        }
                      ];
                    };
                  }
                ];
              }
              {
                conditions = [
                  {
                    condition = "template";
                    value_template = "{{ not want_eco and have_saved }}";
                  }
                ];
                sequence = [
                  {
                    repeat = {
                      for_each = "{{ saved | from_json }}";
                      sequence = [
                        {
                          "if" = [
                            {
                              condition = "template";
                              value_template = "{{ repeat.item[1] != 'off' and repeat.item[2] is number }}";
                            }
                          ];
                          "then" = [
                            {
                              action = "climate.set_temperature";
                              target.entity_id = "climate.{{ repeat.item[0] | replace('climate.', '', 1) }}";
                              data = {
                                hvac_mode = "{{ repeat.item[1] }}";
                                temperature = "{{ repeat.item[2] }}";
                              };
                              continue_on_error = true;
                            }
                          ];
                          "else" = [
                            {
                              action = "climate.set_hvac_mode";
                              target.entity_id = "climate.{{ repeat.item[0] | replace('climate.', '', 1) }}";
                              data.hvac_mode = "{{ repeat.item[1] }}";
                              continue_on_error = true;
                            }
                          ];
                        }
                      ];
                    };
                  }
                  {
                    action = "input_text.set_value";
                    target.entity_id = "input_text.vacation_heating_saved";
                    data.value = "";
                  }
                  {
                    "if" = [ vacationOn ];
                    "then" = [ (notify "Pre-heating" "Heating is back to normal for your return.") ];
                  }
                ];
              }
            ];
          }
        ];
      }

      {
        id = "vacation_light_simulation";
        alias = "Vacation: Light Simulation";
        description = "Bedroom light on 0-40 min after sunset, off at a random time between 22:45 and 23:45. Safety off at 23:59 (e.g. after a restart mid-run).";
        mode = "parallel";
        initial_state = true;
        triggers = [
          {
            trigger = "sun";
            event = "sunset";
            id = "sunset";
          }
          {
            trigger = "time";
            at = "23:59:00";
            id = "late";
          }
        ];
        conditions = [ vacationOn ];
        actions = [
          {
            choose = [
              {
                conditions = [
                  {
                    condition = "trigger";
                    id = "sunset";
                  }
                ];
                sequence = [
                  { delay.minutes = "{{ range(0, 41) | random }}"; }
                  { condition = "state"; entity_id = "input_boolean.vacation_mode"; state = "on"; }
                  {
                    action = "light.turn_on";
                    target.entity_id = bedroomLight;
                  }
                  {
                    delay.seconds = "{{ [(today_at('22:45') + timedelta(minutes=range(0, 61) | random) - now()).total_seconds() | int, 0] | max }}";
                  }
                  { condition = "state"; entity_id = "input_boolean.vacation_mode"; state = "on"; }
                  {
                    action = "light.turn_off";
                    target.entity_id = bedroomLight;
                  }
                ];
              }
            ];
            default = [
              {
                action = "light.turn_off";
                target.entity_id = bedroomLight;
              }
            ];
          }
        ];
      }

      {
        id = "vacation_window_alert";
        alias = "Vacation: Window Alert";
        description = "Push when a window/door sensor opens while on vacation (list from sensor.vacation_open_windows).";
        mode = "queued";
        initial_state = true;
        triggers = [
          {
            trigger = "state";
            entity_id = "sensor.vacation_open_windows";
            attribute = "entities";
          }
        ];
        conditions = [
          vacationOn
          {
            condition = "template";
            value_template = "{{ new | count > 0 }}";
          }
        ];
        variables.new = "{% set f = trigger.from_state.attributes.entities if trigger.from_state and trigger.from_state.attributes.entities is defined else none %}{{ [] if f is none else trigger.to_state.attributes.entities | default([]) | reject('in', f) | list }}";
        actions = [ (notify "Window/door opened" (names "new")) ];
      }

      {
        id = "vacation_offline_alert";
        alias = "Vacation: Offline Alert";
        description = "Push when a thermostat or window/door sensor is unavailable for 10 min while on vacation (list from sensor.vacation_offline_devices).";
        mode = "parallel";
        initial_state = true;
        triggers = [
          {
            trigger = "state";
            entity_id = "sensor.vacation_offline_devices";
            attribute = "entities";
          }
        ];
        conditions = [
          vacationOn
          {
            condition = "template";
            value_template = "{{ new | count > 0 }}";
          }
        ];
        variables.new = "{% set f = trigger.from_state.attributes.entities if trigger.from_state and trigger.from_state.attributes.entities is defined else none %}{{ [] if f is none else trigger.to_state.attributes.entities | default([]) | reject('in', f) | list }}";
        actions = [
          { delay.minutes = 10; }
          { variables.still = "{{ new | select('in', state_attr('sensor.vacation_offline_devices', 'entities') | default([])) | list }}"; }
          {
            condition = "template";
            value_template = "{{ still | count > 0 and is_state('input_boolean.vacation_mode', 'on') }}";
          }
          (notify "Device offline" "Unavailable for 10 min: ${names "still"}")
        ];
      }

      {
        id = "vacation_daily_status";
        alias = "Vacation: Daily Status";
        description = "Status push at 19:00 while on vacation.";
        mode = "single";
        initial_state = true;
        triggers = [
          {
            trigger = "time";
            at = "19:00:00";
          }
        ];
        conditions = [ vacationOn ];
        actions = [
          (notify "Vacation status" ''
            {% for c in states.climate | rejectattr('state', 'in', ['unavailable', 'unknown']) -%}
            {{ c.name }}: {{ c.attributes.current_temperature }} °C (set {{ c.attributes.temperature }} °C)
            {% endfor -%}
            {% set open = state_attr('sensor.vacation_open_windows', 'entities') or [] -%}
            {% set off = state_attr('sensor.vacation_offline_devices', 'entities') or [] -%}
            Open: {{ open | map('state_attr', 'friendly_name') | join(', ') if open else 'none' }}
            Offline: {{ off | map('state_attr', 'friendly_name') | join(', ') if off else 'none' }}
            {% set p = states('sensor.vacation_preheat_at') -%}
            Heating back to normal: {{ as_timestamp(p) | timestamp_custom('%a %d.%m. %H:%M') if p not in ['unknown', 'unavailable'] else 'when vacation mode is switched off' }}
          '')
        ];
      }
    ];
  };
}
