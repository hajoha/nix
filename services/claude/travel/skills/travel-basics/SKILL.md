---
name: travel-basics
description: Public transport journeys and departures (trains, S-Bahn, U-Bahn, buses, trams across Europe, Deutsche Bahn included), weather forecasts and typical climate for a destination, and currency conversion, all via free APIs with curl. Use for "how do I get from X to Y", "train to the airport", "ÖPNV", "Zugverbindung", "Abfahrten", "weather in", "how warm is it in March", "what is 100 EUR in MAD", or when a trip plan needs ground transport, weather or prices in another currency.
allowed-tools: Bash(curl:*), Bash(jq:*)
---

# Travel basics: transit, weather, currency

Free APIs, no keys. Always send a User-Agent (Transitous asks for one):
`UA='homelab-travel-assistant (claude@hackler.io)'`, `curl -s -A "$UA" ...`.
Pipe through `jq` and keep only what you need; responses are large.

## Public transport: Transitous (MOTIS, https://transitous.org)

Community-run routing over open timetable data for most of Europe: long
distance rail (DB, ÖBB, SBB, ...), regional, S-Bahn, U-Bahn, tram, bus,
some ferries. Timetables are scheduled; `realTime: true` legs carry live
delays where the feed has them. Prices are not included: for DB fares point
the user to bahn.de or use the browser tools.

1. Find coordinates or a stop id:

   ```bash
   curl -s -A "$UA" 'https://api.transitous.org/api/v1/geocode?text=Berlin%20Hbf' \
     | jq -c '.[0:5][] | {id, name, type, lat, lon}'
   ```

   `type` is STOP (has an `id` usable as stopId), ADDRESS or PLACE.

2. Plan a journey (places as `lat,lon` or a stop id; `time` in UTC ISO 8601;
   add `arriveBy=true` to make `time` the arrival):

   ```bash
   curl -s -A "$UA" 'https://api.transitous.org/api/v5/plan?fromPlace=52.5251,13.3694&toPlace=48.1402,11.5600&time=2026-12-22T08:00:00Z' \
     | jq -c '.itineraries[] | {startTime, endTime, duration, transfers,
         legs: [.legs[] | select(.mode != "WALK")
           | {mode, line: (.displayName // .routeShortName), headsign,
              from: .from.name, dep: .startTime, to: .to.name, arr: .endTime,
              track: .from.track, realTime, agency: .agencyName}]}'
   ```

   Times in the response are UTC: convert to local time for the user.
   `pageCursor` from `nextPageCursor` gives later connections.

3. Departures at a stop:

   ```bash
   curl -s -A "$UA" 'https://api.transitous.org/api/v5/stoptimes?stopId=<id>&n=10' \
     | jq -c '.stopTimes[] | {line: .displayName, headsign, dep: .place.departure, track: .place.track, realTime, cancelled}'
   ```

Airport transfers: plan from the airport's coordinates to the hotel's.

## Weather: Open-Meteo (https://open-meteo.com)

Coordinates (also good for the transit API):

```bash
curl -s 'https://geocoding-api.open-meteo.com/v1/search?name=Marrakesch&count=3&language=de' \
  | jq -c '.results[] | {name, country, latitude, longitude}'
```

Forecast, up to 16 days ahead:

```bash
curl -s 'https://api.open-meteo.com/v1/forecast?latitude=31.63&longitude=-8.0&daily=temperature_2m_max,temperature_2m_min,precipitation_sum,precipitation_probability_max,sunshine_duration&timezone=auto&forecast_days=16' | jq -c .daily
```

Further ahead (typical weather for a travel month): last years' actuals for
the same dates from the archive, e.g. the same week over the last 3 years:

```bash
curl -s 'https://archive-api.open-meteo.com/v1/archive?latitude=31.63&longitude=-8.0&start_date=2025-03-10&end_date=2025-03-17&daily=temperature_2m_max,temperature_2m_min,precipitation_sum&timezone=auto' | jq -c .daily
```

Sea temperature (beach destinations):

```bash
curl -s 'https://marine-api.open-meteo.com/v1/marine?latitude=27.26&longitude=33.83&daily=sea_surface_temperature_max&timezone=auto' | jq -c .daily
```

Say which it is: forecast, or "typical, from previous years".

## Currency: open.er-api.com (ExchangeRate-API, daily rates)

```bash
curl -s 'https://open.er-api.com/v6/latest/EUR' | jq -c '{date: .time_last_update_utc, MAD: .rates.MAD, EGP: .rates.EGP, USD: .rates.USD}'
```

Covers all common currencies (also MAD, EGP, TRY, THB). Rates are daily
reference rates, not card or exchange-office rates: give EUR amounts
rounded and say so.
