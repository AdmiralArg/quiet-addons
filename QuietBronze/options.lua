local _, ns = ...

-- The settings, once, for QuietKit (QuietKit.lua): Options > AddOns > Quiet, and Improved Forever's Quiet tab.

ns.MACRO = { name = "Quiet Bronze", icon = "Trade_Mining", body = "/qbronze", account = true }

QuietKit.Register({
    key = "quietbronze",
    saved = "QuietBronzeDB",
    title = "Quiet Bronze",
    icon = "Interface\\Icons\\Trade_Mining",
    about = "The bronze round in big buttons, for playing from your phone: buy copper and tin, smelt bronze, post it "
        .. "all, take the gold from the mail, again. With a calculator of what it costs and earns.",
    how = 'Put the "Quiet Bronze" macro on your bar (below) and press it to show the buttons; again to hide them.',
    command = "/qbronze",
    db = function() return ns.DB() end,
    items = {
        {
            section = "Showing it",
            label = "Show or hide the buttons",
            tip = 'Press the "Quiet Bronze" macro on your bar (drag its icon there, or "Put on my bar"). It\'s hidden '
                .. "again at every login, and nothing happens while it's hidden.",
            macro = ns.MACRO,
            use = function() ns.Toggle() end,
        },
        {
            label = "Shown now",
            tip = "The same as the macro.",
            get = function() return ns.Shown() end,
            set = function(on) ns.Toggle(on) end,
        },
        {
            section = "Its size",
            label = "Size",
            tip = "How big the panel and its buttons are. Or drag the grip in its bottom-right corner; drag its top "
                .. "strip to move it.",
            min = 50, max = 300, step = 10,
            get = function() return math.floor(ns.Scale() * 100 + 0.5) end,
            set = function(v) ns.SetScale(v / 100) end,
            format = function(v) return v .. "%" end,
        },
        {
            section = "What it has earned",
            label = "Start counting again",
            tip = "The calculator's today and in all, back to nothing (this character's).",
            text = "Start again",
            confirm = true,
            run = function()
                local me = ns.Me()
                me.ledger, me.days = { spent = 0, earned = 0, since = time() }, {}
                ns.Update()
            end,
        },
    },
})
