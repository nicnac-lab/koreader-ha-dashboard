--[[--
Discovers widget modules.

Built-in widgets live in <plugin>/widgets/*.lua. Your own widgets go in
koreader/settings/hadash_widgets/*.lua and override built-ins of the same
name, so you never have to edit the plugin itself to add a card type.
--]]

local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Registry = {}

Registry.user_dir = DataStorage:getSettingsDir() .. "/hadash_widgets"

local function scan(dir, into, origin)
    if lfs.attributes(dir, "mode") ~= "directory" then return end
    for file in lfs.dir(dir) do
        local name = file:match("^([%w_%-]+)%.lua$")
        if name then
            local path = dir .. "/" .. file
            local ok, mod = pcall(dofile, path)
            if ok and type(mod) == "table" and type(mod.render) == "function" then
                mod.type = mod.type or name
                mod._origin = origin
                into[mod.type] = mod
            else
                logger.warn("hadash: failed to load widget", path, mod)
                into[name] = { type = name, _load_error = tostring(mod) }
            end
        end
    end
end

function Registry.load(plugin_path)
    local mods = {}
    scan(plugin_path .. "/widgets", mods, "built-in")
    scan(Registry.user_dir, mods, "user")
    Registry.modules = mods
    return mods
end

function Registry.get(t)
    return Registry.modules and Registry.modules[t]
end

function Registry.list()
    local names = {}
    for k, m in pairs(Registry.modules or {}) do
        names[#names + 1] = k .. (m._origin == "user" and " (user)" or "")
    end
    table.sort(names)
    return names
end

return Registry
