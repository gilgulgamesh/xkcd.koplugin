--[[
Random XKCD Plugin for KOReader
Fetches a random XKCD comic via the XKCD JSON API and opens it.
Tries the _2x high-resolution image first, falls back to standard.
--]]

local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local json = require("json")
local ltn12 = require("ltn12")
local _ = require("gettext")

local https = require("ssl.https")

local XKCD = WidgetContainer:extend{
    name = "xkcd",
    is_doc_only = false,
}

function XKCD:init()
    self.ui.menu:registerToMainMenu(self)
end

function XKCD:addToMainMenu(menu_items)
    menu_items.xkcd = {
        text = _("Random XKCD comic"),
        sorting_hint = "more_tools",
        callback = function()
            NetworkMgr:runWhenOnline(function()
                self:fetchAndOpenRandom()
            end)
        end,
    }
end

local function showMsg(text)
    UIManager:show(InfoMessage:new{ text = text, timeout = 3 })
end

-- HTTPS GET; returns body string or nil
local function httpsGet(url)
    local body = {}
    local ok, code = https.request{
        url = url,
        sink = ltn12.sink.table(body),
    }
    if ok and code == 200 then
        return table.concat(body)
    end
    logger.err("XKCD plugin: HTTP", code, url)
    return nil
end

-- Escape HTML special characters
local function esc(s)
    return (s or ""):gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;"):gsub('"',"&quot;")
end

function XKCD:fetchAndOpenRandom()
    showMsg(_("Fetching XKCD..."))

    -- 1. Get latest comic number
    local info_body = httpsGet("https://xkcd.com/info.0.json")
    if not info_body then
        showMsg(_("Error: Could not reach xkcd.com. Check your WiFi."))
        return
    end

    local ok, info = pcall(json.decode, info_body)
    if not ok or not info or not info.num then
        showMsg(_("Error: Could not parse XKCD response."))
        return
    end

    -- 2. Pick a random number, skipping #404 (intentional 404)
    local max_num = info.num
    local comic_num
    repeat
        math.randomseed(os.time())
        comic_num = math.random(1, max_num)
    until comic_num ~= 404

    -- 3. Fetch comic metadata
    local comic_body = httpsGet(string.format("https://xkcd.com/%d/info.0.json", comic_num))
    if not comic_body then
        showMsg(_("Error: Could not fetch comic metadata."))
        return
    end

    local ok2, comic = pcall(json.decode, comic_body)
    if not ok2 or not comic or not comic.img then
        showMsg(_("Error: Could not parse comic metadata."))
        return
    end

    -- 4. Download image — try _2x first, fall back to standard
    local img_url = comic.img:gsub("^http://", "https://")
    local img_url_2x = img_url:gsub("(%.[^%.]+)$", "_2x%1")

    local save_dir = DataStorage:getDataDir() .. "/xkcd/"
    os.execute("mkdir -p " .. save_dir)

    local img_data = httpsGet(img_url_2x)
    local img_filename
    if img_data then
        img_filename = img_url_2x:match("/([^/]+)$") or ("xkcd_" .. comic_num .. "_2x.png")
    else
        img_data = httpsGet(img_url)
        img_filename = img_url:match("/([^/]+)$") or ("xkcd_" .. comic_num .. ".png")
    end

    if not img_data then
        showMsg(_("Error: Could not download comic image."))
        return
    end

    local img_file = io.open(save_dir .. img_filename, "wb")
    if not img_file then
        showMsg(_("Error: Could not save image to disk."))
        return
    end
    img_file:write(img_data)
    img_file:close()

    -- 5. Build HTML with full-width image and alt text
    local title = comic.title or ""
    local alt   = comic.alt or ""

    local html = string.format([[<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8"/>
<title>xkcd %d: %s</title>
<style>
  body  { margin: 0; padding: 0; font-family: serif; }
  h2    { font-size: 1.1em; margin: 0.3em 0; }
  img   { width: 100%%; max-height: 75vh; display: block; }
  p.alt { font-style: italic; margin-top: 0.8em; font-size: 0.9em; }
  p.num { color: #666; font-size: 0.8em; margin: 0; }
</style>
</head>
<body>
<p class="num">xkcd #%d</p>
<h2>%s</h2>
<img src="%s" alt="%s"/>
<p class="alt">%s</p>
</body>
</html>]], comic_num, esc(title), comic_num, esc(title), esc(img_filename), esc(alt), esc(alt))

    local html_path = string.format("%sxkcd_%d.html", save_dir, comic_num)
    local html_file = io.open(html_path, "w")
    if not html_file then
        showMsg(_("Error: Could not write HTML file."))
        return
    end
    html_file:write(html)
    html_file:close()

    -- 6. Open it
    UIManager:show(InfoMessage:new{
        text = string.format("#%d: %s", comic_num, title),
        timeout = 2,
    })

    UIManager:scheduleIn(0.5, function()
        local ReaderUI = require("apps/reader/readerui")
        ReaderUI:showReader(html_path)
    end)
end

return XKCD
