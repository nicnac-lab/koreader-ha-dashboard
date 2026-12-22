--[[--
Minimal Home Assistant REST client.

All calls are blocking (KOReader's networking is synchronous), so keep
timeouts short. Every method returns result or nil, error_string.
--]]

local lib = require("hadash_lib")
local logger = require("logger")

local API = {}
API.__index = API

function API.new(cfg)
    cfg = cfg or {}
    local self = setmetatable({}, API)
    self.base = (cfg.url or ""):gsub("/+$", "")
    self.token = cfg.token or ""
    self.timeout = cfg.timeout or 5
    return self
end

function API:configured()
    return self.base ~= "" and self.token ~= "" and not self.token:find("PASTE")
end

function API:request(method, path, body, raw)
    if not self:configured() then return nil, "Home Assistant URL/token not set" end
    if self.down then return nil, self.down end -- HA already failed this cycle; don't stack timeouts
    local encoded = body and lib.json.encode(body) or nil
    local resp, code_or_err, err_body = lib.http{
        url = self.base .. path,
        method = method,
        body = encoded,
        timeout = self.timeout,
        total_timeout = self.timeout * 3,
        headers = {
            ["Authorization"] = "Bearer " .. self.token,
            ["Content-Type"] = "application/json",
        },
    }
    if not resp then
        logger.warn("hadash: HA request failed", method, path, code_or_err, err_body)
        return nil, code_or_err
    end
    if raw then return resp end
    if resp == "" then return true end
    return lib.json.decode(resp)
end

--- GET /api/ -> {message="API running."}
function API:ping()
    return self:request("GET", "/api/")
end

function API:getState(entity_id)
    return self:request("GET", "/api/states/" .. entity_id)
end

--- All states as a map entity_id -> state object.
function API:getAllStates()
    local list, err = self:request("GET", "/api/states")
    if not list then return nil, err end
    local map = {}
    for _, st in ipairs(list) do map[st.entity_id] = st end
    return map
end

--- Fetch a set of entities. Uses one bulk call when many are needed.
function API:getStates(ids, bulk_threshold)
    local out, n = {}, 0
    for _ in pairs(ids) do n = n + 1 end
    if n == 0 then return out end
    if n > (bulk_threshold or 6) then
        local all, err = self:getAllStates()
        if not all then return nil, err end
        for id in pairs(ids) do out[id] = all[id] end
        return out
    end
    local last_err
    local got = false
    for id in pairs(ids) do
        local st, err = self:getState(id)
        if st then
            out[id] = st
            got = true
        else
            last_err = err
            -- Connection-level failure (not an HTTP 404 for one entity): stop here.
            if not tostring(err):match("^HTTP") then break end
        end
    end
    if not got and last_err and not tostring(last_err):match("^HTTP") then return nil, last_err end
    return out, last_err
end

--- POST /api/services/<domain>/<service>
-- `service` may be "light.toggle" or the pair (domain, service).
function API:callService(domain, service, data, return_response)
    if not service or type(service) == "table" then
        data, return_response = service, data
        domain, service = tostring(domain):match("^([^.]+)%.(.+)$")
    end
    if not domain then return nil, "service must look like domain.service" end
    local path = string.format("/api/services/%s/%s%s", domain, service,
        return_response and "?return_response" or "")
    return self:request("POST", path, data or {})
end

--- Render a Jinja template server-side. Returns plain text.
function API:template(tpl)
    return self:request("POST", "/api/template", { template = tpl }, true)
end

--- Current still image (JPEG/PNG bytes) of a camera entity.
function API:cameraImage(entity_id)
    return self:request("GET", "/api/camera_proxy/" .. entity_id, nil, true)
end

--- History for entity ids over the last `hours`. Returns {entity_id = {{t=epoch, v=number}, ...}}
function API:history(ids, hours)
    local start = lib.isoUTC(os.time() - (hours or 24) * 3600)
    local path = string.format("/api/history/period/%s?filter_entity_id=%s&minimal_response&no_attributes",
        lib.urlencode(start), lib.urlencode(table.concat(ids, ",")))
    local data, err = self:request("GET", path)
    if not data then return nil, err end
    local out = {}
    for _, series in ipairs(data) do
        local id = series[1] and series[1].entity_id
        if id then
            local pts = {}
            for _, p in ipairs(series) do
                local v = tonumber(p.state)
                local t = lib.parseISO(p.last_changed or p.last_updated)
                if v and t then pts[#pts + 1] = { t = t, v = v } end
            end
            out[id] = pts
        end
    end
    return out
end

--- Calendar events between now and now + days.
function API:calendar(entity_id, days)
    local now = os.time()
    local path = string.format("/api/calendars/%s?start=%s&end=%s", entity_id,
        lib.urlencode(lib.isoUTC(now - 3600)), lib.urlencode(lib.isoUTC(now + (days or 7) * 86400)))
    return self:request("GET", path)
end

--- Daily/hourly forecast via weather.get_forecasts (HA 2024.x+).
function API:forecast(entity_id, kind)
    local res, err = self:callService("weather", "get_forecasts",
        { entity_id = entity_id, type = kind or "daily" }, true)
    if not res then return nil, err end
    local sr = res.service_response and res.service_response[entity_id]
    return sr and sr.forecast or nil
end

return API
