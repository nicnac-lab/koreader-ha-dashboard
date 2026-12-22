local _ = require("gettext")
return {
    fullname = _("HA Dashboard"),
    description = _([[Turns the device into a Home Assistant dashboard while it is docked/charging, and gives it back as an e-reader when unplugged. Dashboard cards are modular Lua widgets.]]),
    version = "0.2.0",
}
