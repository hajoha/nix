--!nonstrict
-- Pure helpers shared by every entry: nmcli terse-output parsing, glyph
-- choice and small formatting. No noctalia.* calls in here, so it can be
-- unit-tested with a plain `luau` binary.

local M = {}

-- ── nmcli terse parsing ──────────────────────────────────────────────────
-- `nmcli -t` separates fields with ':' and escapes ':' and '\' inside
-- values as '\:' and '\\'. `maxFields` stops splitting after that many
-- fields, so the last field keeps any further (unescaped) colons.
function M.splitTerse(line: string, maxFields: number?): { string }
  local fields = {}
  local cur = {}
  local i = 1
  local n = #line
  while i <= n do
    local c = string.sub(line, i, i)
    if c == "\\" and i < n then
      table.insert(cur, string.sub(line, i + 1, i + 1))
      i += 2
    elseif c == ":" and (maxFields == nil or #fields < maxFields - 1) then
      table.insert(fields, table.concat(cur))
      cur = {}
      i += 1
    else
      table.insert(cur, c)
      i += 1
    end
  end
  table.insert(fields, table.concat(cur))
  return fields
end

local function lines(text: string?): { string }
  local out = {}
  if text == nil then
    return out
  end
  for line in string.gmatch(text, "[^\n]*") do
    local l = string.gsub(line, "\r$", "")
    if l ~= "" then
      table.insert(out, l)
    end
  end
  return out
end
M.lines = lines

-- `nmcli -t -f STATE,CONNECTIVITY,WIFI-HW,WIFI,NETWORKING general status`
-- NETWORKING is not a general-status field on every NM, so it is optional.
function M.parseGeneral(text: string?)
  local l = lines(text)[1]
  if l == nil then
    return nil
  end
  local f = M.splitTerse(l)
  return {
    state = f[1] or "",
    connectivity = f[2] or "",
    wifiHw = f[3] ~= "disabled" and f[3] ~= "missing",
    wifiEnabled = f[4] == "enabled",
  }
end

-- `nmcli -t -f DEVICE,TYPE,STATE,CONNECTION device status`
local IGNORED_DEVICE_TYPES = { loopback = true, ["wifi-p2p"] = true, bridge = false }
function M.parseDevices(text: string?)
  local out = {}
  for _, l in ipairs(lines(text)) do
    local f = M.splitTerse(l, 4)
    local dtype = f[2] or ""
    if not IGNORED_DEVICE_TYPES[dtype] then
      local state = f[3] or ""
      table.insert(out, {
        name = f[1] or "",
        type = dtype,
        state = state,
        connected = string.sub(state, 1, 9) == "connected",
        connecting = string.find(state, "connecting", 1, true) ~= nil,
        connection = f[4] or "",
      })
    end
  end
  return out
end

-- Map NM's connection.type values to the kinds the UI groups by.
local KIND = {
  ["802-3-ethernet"] = "ethernet",
  ethernet = "ethernet",
  ["802-11-wireless"] = "wifi",
  wifi = "wifi",
  vpn = "vpn",
  wireguard = "vpn",
  gsm = "cellular",
  cdma = "cellular",
}
function M.kindOf(nmType: string): string
  return KIND[nmType] or "other"
end

-- `nmcli -t -f NAME,UUID,TYPE,DEVICE,ACTIVE,AUTOCONNECT,TIMESTAMP connection show`
function M.parseConnections(text: string?)
  local out = {}
  for _, l in ipairs(lines(text)) do
    local f = M.splitTerse(l, 7)
    local nmType = f[3] or ""
    table.insert(out, {
      name = f[1] or "",
      uuid = f[2] or "",
      nmType = nmType,
      kind = M.kindOf(nmType),
      device = f[4] or "",
      active = f[5] == "yes",
      autoconnect = f[6] == "yes",
      timestamp = tonumber(f[7] or "") or 0,
    })
  end
  return out
end

-- `nmcli -t -f UUID,STATE connection show --active`  -> { [uuid] = state }
function M.parseActiveStates(text: string?)
  local out = {}
  for _, l in ipairs(lines(text)) do
    local f = M.splitTerse(l, 2)
    if f[1] and f[1] ~= "" then
      out[f[1]] = f[2] or ""
    end
  end
  return out
end

-- `nmcli -t -f IN-USE,SSID,BSSID,SIGNAL,SECURITY,FREQ device wifi list --rescan no`
-- One row per SSID (strongest BSSID wins; in-use wins over everything).
-- Hidden networks (empty SSID) are skipped.
function M.parseAccessPoints(text: string?)
  local bySsid = {}
  local order = {}
  for _, l in ipairs(lines(text)) do
    local f = M.splitTerse(l, 6)
    local ssid = f[2] or ""
    if ssid ~= "" then
      local ap = {
        ssid = ssid,
        bssid = f[3] or "",
        signal = tonumber(f[4] or "") or 0,
        security = f[5] or "",
        secured = (f[5] or "") ~= "" and f[5] ~= "--",
        inUse = f[1] == "*",
        freqMhz = tonumber(string.match(f[6] or "", "^(%d+)") or "") or 0,
      }
      local prev = bySsid[ssid]
      if prev == nil then
        bySsid[ssid] = ap
        table.insert(order, ssid)
      elseif ap.inUse or (not prev.inUse and ap.signal > prev.signal) then
        bySsid[ssid] = ap
      end
    end
  end
  local out = {}
  for _, ssid in ipairs(order) do
    table.insert(out, bySsid[ssid])
  end
  table.sort(out, function(a, b)
    if a.inUse ~= b.inUse then
      return a.inUse
    end
    if a.signal ~= b.signal then
      return a.signal > b.signal
    end
    return a.ssid < b.ssid
  end)
  return out
end

-- Multi-record `key:value` output (`nmcli -t -f a,b device show` or
-- `connection show uuid X uuid Y`). A new record starts whenever `startKey`
-- appears. Indexed keys (`IP4.ADDRESS[2]`) are collected into arrays under
-- the bare key; every other key keeps its last value.
function M.parseRecords(text: string?, startKey: string)
  local out = {}
  local cur = nil
  for _, l in ipairs(lines(text)) do
    local f = M.splitTerse(l, 2)
    local key = f[1] or ""
    local value = f[2] or ""
    local bare, idx = string.match(key, "^(.-)%[(%d+)%]$")
    if (bare or key) == startKey then
      cur = {}
      table.insert(out, cur)
    end
    if cur ~= nil then
      if bare ~= nil then
        local list = cur[bare]
        if type(list) ~= "table" then
          list = {}
          cur[bare] = list
        end
        if value ~= "" then
          table.insert(list, value)
        end
      else
        cur[key] = value
      end
    end
  end
  return out
end

-- `nmcli -t -f GENERAL.DEVICE,GENERAL.HWADDR,CAPABILITIES.SPEED,IP4.ADDRESS,
--  IP4.GATEWAY,IP4.DNS,IP6.ADDRESS,IP6.GATEWAY device show`
function M.parseDeviceDetails(text: string?)
  local out = {}
  for _, r in ipairs(M.parseRecords(text, "GENERAL.DEVICE")) do
    local function list(k)
      local v = r[k]
      if type(v) == "table" then
        return v
      end
      if type(v) == "string" and v ~= "" and v ~= "--" then
        return { v }
      end
      return {}
    end
    local function scalar(k)
      local v = r[k]
      if type(v) ~= "string" or v == "" or v == "--" then
        return ""
      end
      return v
    end
    local speed = scalar("CAPABILITIES.SPEED")
    if speed == "unknown" then
      speed = ""
    end
    local name = scalar("GENERAL.DEVICE")
    if name ~= "" then
      out[name] = {
        mac = scalar("GENERAL.HWADDR"),
        speed = speed,
        ip4 = list("IP4.ADDRESS"),
        gateway4 = scalar("IP4.GATEWAY"),
        dns = list("IP4.DNS"),
        ip6 = list("IP6.ADDRESS"),
        gateway6 = scalar("IP6.GATEWAY"),
      }
    end
  end
  return out
end

-- `nmcli -t -f connection.uuid,connection.interface-name,ipv4.method,
--  ipv4.addresses connection show uuid A uuid B`  -> { [uuid] = {...} }
function M.parseProfileExtras(text: string?)
  local out = {}
  for _, r in ipairs(M.parseRecords(text, "connection.uuid")) do
    local uuid = r["connection.uuid"]
    if type(uuid) == "string" and uuid ~= "" then
      local addrs = r["ipv4.addresses"]
      if type(addrs) == "table" then
        addrs = table.concat(addrs, ", ")
      end
      local iface = r["connection.interface-name"]
      out[uuid] = {
        interfaceName = (type(iface) == "string" and iface ~= "--") and iface or "",
        ipv4Method = type(r["ipv4.method"]) == "string" and r["ipv4.method"] or "",
        ipv4Addresses = (type(addrs) == "string" and addrs ~= "--") and addrs or "",
        ssid = type(r["802-11-wireless.ssid"]) == "string" and r["802-11-wireless.ssid"] or "",
      }
    end
  end
  return out
end

-- ── presentation helpers ────────────────────────────────────────────────
function M.wifiGlyph(signal: number): string
  if signal >= 75 then
    return "wifi"
  elseif signal >= 50 then
    return "wifi-2"
  elseif signal >= 25 then
    return "wifi-1"
  end
  return "wifi-0"
end

function M.band(freqMhz: number): string
  if freqMhz >= 57000 then
    return "60 GHz"
  elseif freqMhz >= 5925 then
    return "6 GHz"
  elseif freqMhz >= 4900 then
    return "5 GHz"
  elseif freqMhz >= 2400 then
    return "2.4 GHz"
  end
  return ""
end

function M.methodLabel(method: string, addresses: string): string
  if method == "manual" then
    return addresses ~= "" and ("Static · " .. addresses) or "Static"
  elseif method == "auto" then
    return "DHCP"
  elseif method == "link-local" then
    return "Link-local"
  elseif method == "shared" then
    return "Shared to other computers"
  elseif method == "disabled" then
    return "IPv4 off"
  end
  return method
end

-- Summarise a published snapshot into what the bar shows.
function M.summary(net)
  if net == nil then
    return { glyph = "loader", title = "Network", subtitle = "Loading…", vpn = false }
  end
  local vpnNames = {}
  for _, c in ipairs(net.connections or {}) do
    if c.kind == "vpn" and c.active then
      table.insert(vpnNames, c.name)
    end
  end
  local vpn = #vpnNames > 0
  local p = net.primary
  if p ~= nil and p.kind == "ethernet" then
    return {
      glyph = "ethernet",
      title = p.connection,
      subtitle = "Ethernet · " .. p.device,
      vpn = vpn,
      vpnNames = vpnNames,
    }
  elseif p ~= nil and p.kind == "wifi" then
    return {
      glyph = M.wifiGlyph(p.signal or 0),
      title = p.connection,
      subtitle = `Wi-Fi · {p.signal or 0}%`,
      vpn = vpn,
      vpnNames = vpnNames,
    }
  elseif p ~= nil and p.kind == "connecting" then
    return { glyph = "loader", title = "Connecting…", subtitle = p.connection, vpn = vpn, vpnNames = vpnNames }
  end
  if net.general ~= nil and not net.general.wifiEnabled and net.hasWifi and not net.hasEthernet then
    return { glyph = "wifi-off", title = "Wi-Fi off", subtitle = "Disconnected", vpn = vpn, vpnNames = vpnNames }
  end
  return { glyph = "network-off", title = "Disconnected", subtitle = "No active connection", vpn = vpn, vpnNames = vpnNames }
end

function M.trim(s: string?): string
  if s == nil then
    return ""
  end
  return (string.gsub(string.gsub(s, "^%s+", ""), "%s+$", ""))
end

-- nmcli prefixes its errors with "Error: "; keep the useful part short.
function M.errorText(result): string
  local msg = M.trim(result.stderr)
  if msg == "" then
    msg = M.trim(result.stdout)
  end
  msg = string.gsub(msg, "^Error:%s*", "")
  if result.timedOut then
    msg = "Timed out. " .. msg
  end
  if msg == "" then
    msg = `nmcli exited with {result.exitCode}`
  end
  if #msg > 300 then
    msg = string.sub(msg, 1, 300) .. "…"
  end
  return msg
end

return M
