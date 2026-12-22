--[==[ template — any text you can write as a Home Assistant Jinja template.
     The most flexible card: anything HA knows, formatted however you like.

    { type = "template", title = "Home", template = [[
        {{ states('sensor.outdoor_temperature') }}° outside
        {{ states.light | selectattr('state','eq','on') | list | count }} lights on
    ]] }
    { type = "template", template = "...", font = "serif", max_size = 40, align = "center" }

]==]
local lib = require("hadash_lib")

return {
    type = "template",
    default_title = false,

    update = function(cfg, state, ctx)
        if not ctx.online or not cfg.template then return end
        local every = cfg.refresh_seconds or 0
        if state.time and os.time() - state.time < every then return end
        local text, err = ctx.api:template(cfg.template)
        if text then
            state.text = text:gsub("^%s+", ""):gsub("%s+$", ""):gsub("\n%s+", "\n")
            state.time = os.time()
            state.err = nil
        else
            state.err = err
        end
    end,

    render = function(cfg, state, ctx, w, h)
        local text = state.text or (state.err and ("Waiting for Home Assistant\n(" .. state.err .. ")")) or "…"
        local tb = lib.fitTextBox(text, w, h, {
            font = cfg.font or "sans", max = cfg.max_size or 36, min = cfg.min_size or 12,
            align = cfg.align or "center", bold = cfg.bold,
        })
        return lib.box(tb, w, h, cfg.align or "center")
    end,
}
