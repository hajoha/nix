---
name: fli-flights
description: Fast Google Flights prices and schedules through the `fli` command line tool (no browser). Use for flight searches, cheapest travel dates, round trips, multi-city trips, airport codes. Triggers include "flights from X to Y", "cheapest flight", "when is it cheapest to fly", "Flug nach", "Flugpreise", "nonstop". Prefer this over the browser-based google-flights skill; compare with the kiwi MCP tools.
allowed-tools: Bash(fli:*), Bash(jq:*)
---

# Google Flights via fli

`fli` talks to Google Flights' internal API: quick, no browser. Unofficial,
so if it errors out, fall back to the google-flights skill (browser).
Always pass `--currency EUR --format json` and filter with `jq`.

## Airport codes

```bash
fli airports berlin    # English city or airport name, IATA or ICAO code
```

Its city list is incomplete (e.g. "marrakech" finds nothing, "RAK" or
"menara" does): use the IATA codes you know, check them with `fli airports
<CODE>`. One origin and one destination per search; search nearby airports
(e.g. RAK and AGA) separately.

## Flights on a date

```bash
fli flights BER RAK 2027-03-14 --currency EUR --format json \
  | jq -c '.flights[] | {price, stops, duration_min: .duration,
      legs: [.legs[] | {from: .departure_airport.code, dep: .departure_time,
        to: .arrival_airport.code, arr: .arrival_time,
        flight: (.airline.code + .flight_number)}],
      layovers: [.layovers[]? | {at: .airport.code, min: .duration}],
      booking_url}'
```

Options: `--return 2027-03-21` (round trip; `--top-n 8` for more airline
variety, slower), `--stops NON_STOP|ONE_STOP`, `--time 6-20` (departure
window), `--class ECONOMY|PREMIUM_ECONOMY|BUSINESS|FIRST`, `--passengers 2`,
`--children 1`, `--infants-on-lap 1`, `--airlines FR,U2`,
`--exclude-airlines W6`, `--max-layover 240`, `--sort CHEAPEST|DURATION`.

Times are local to each airport. Prices are per search, for all passengers
given, in the requested currency.

## Cheapest dates

```bash
fli dates BER RAK --from 2027-03-01 --to 2027-03-31 --round -d 7 --currency EUR --format json \
  | jq -c '.dates | sort_by(.price) | .[0:10][] | {departure_date, return_date, price}'
```

`-d` = trip length in days (with `--round`), weekday filters like
`--friday --saturday`, plus the filters above.

## Multi-city

```bash
fli multi -l BER,RAK,2027-03-14 -l AGA,BER,2027-03-21
```

Text table only (no `--format json`/`--currency`; prices in the default
currency). For open-jaw trips, two one-way searches with JSON are often
easier to compare.

## Reporting

Give the cheapest few and a good nonstop/short option, with times, stops,
price and the `booking_url`, plus when you searched. Prices change; nothing
is booked.
