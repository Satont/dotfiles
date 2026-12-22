-- Ardia игнорирует --class и хардкодит Wayland app_id ("ardia", "ardia-little",
-- "ardia-settings", "ardia-import"; ранее "dev.ardia.browser"), поэтому отличаем
-- рабочий инстанс по /proc/<pid>/cmdline и /proc/<pid>/environ (без привязки к class)
-- и вешаем на окно тег "ardia-work".
local ARDIA_WORK_TAG = "ardia-work"

local function hasTag(win, target)
    local tags = win.tags
    if type(tags) == "table" then
        for _, t in ipairs(tags) do
            if t == target or t == (target .. "*") then
                return true
            end
        end
    end
    return false
end

local function readProcFile(pid, name)
    local f = io.open("/proc/" .. tostring(pid) .. "/" .. name, "rb")
    if not f then
        return nil
    end
    local data = f:read("*a")
    f:close()
    if not data or data == "" then
        return nil
    end
    return data
end

local function isArdiaWorkWindow(win)
    if not win then
        return false
    end
    local pid = win.pid
    if not pid or pid <= 0 then
        return false
    end
    local cmdline = readProcFile(pid, "cmdline")
    if not cmdline then
        return false
    end
    if cmdline:find("%-%-class=ardia%-work", 1) ~= nil
        or cmdline:find("%-%-class%zardia%-work", 1) ~= nil
        or cmdline:find("%-%-user%-data%-dir=[^%z]*/ardia%-work", 1) ~= nil
        or cmdline:find("%-%-user%-data%-dir%z[^%z]*/ardia%-work", 1) ~= nil
        or cmdline:find("%-%-data%-dir=[^%z]*/ardia%-work", 1) ~= nil
        or cmdline:find("%-%-data%-dir%z[^%z]*/ardia%-work", 1) ~= nil
    then
        return true
    end
    local argv0 = cmdline:match("^[^%z]+") or ""
    if argv0:lower():find("ardia", 1, true) ~= nil then
        local env = readProcFile(pid, "environ")
        if env and ("\0" .. env):find("%zARDIA_DATA_DIR=[^%z]*/ardia%-work", 1) ~= nil then
            return true
        end
    end
    return false
end

local function tagArdiaWorkWindow(win)
    if not win or hasTag(win, ARDIA_WORK_TAG) then
        return
    end
    if isArdiaWorkWindow(win) then
        hl.dispatch(hl.dsp.window.tag({ tag = "+" .. ARDIA_WORK_TAG, window = win }))
    end
end

local function tagAllArdiaWorkWindows()
    for _, win in ipairs(hl.get_windows()) do
        tagArdiaWorkWindow(win)
    end
end

-- 1. Создаём named rules, но ВЫКЛЮЧЕННЫЕ по умолчанию
local hideSensitive = hl.window_rule({
    name = "hide_sensitive_apps",
    no_screen_share = true,
    match = { 
    	class = "^(zen-work|ardia-work)$",
   	}
})
hideSensitive:set_enabled(false)

local hideArdiaWork = hl.window_rule({
    name = "hide_ardia_work",
    no_screen_share = true,
    match = {
        tag = ARDIA_WORK_TAG,
    }
})
hideArdiaWork:set_enabled(false)

local hideGmail = hl.window_rule({
    name = "hide_sensitive_gmail",
    no_screen_share = true,
    match = { 
    	title = "(^|.* - )Gmail($| (—|-) .*)"
   	}
})
hideGmail:set_enabled(false)

-- Telegram (64Gram): скрываем все окна, кроме окна с чатом «Satont.»
local hideTelegram = hl.window_rule({
    name = "hide_telegram",
    no_screen_share = true,
    match = {
        class = "^(org.telegram.desktop|io.github.tdesktop_x64.TDesktop)$",
        title = "negative:.*Satont\\..*",
    }
})
hideTelegram:set_enabled(false)

local hideDiscord = hl.window_rule({
    name = "hide_discord",
    no_screen_share = true,
    match = {
        class = "^discord$",
		title = "negative:.*(?i:twir ?app).*"
    }
})
hideDiscord:set_enabled(false)

local hideWorkStuff = hl.window_rule({
	name = "hide_work_stuff",
	no_screen_share = true,
	match = {
		title = ".*(Documents/M).*"
	}
})

hideWorkStuff:set_enabled(false)

local hideEnv = hl.window_rule({
    name = "hide_env_edit",
    no_screen_share = true,
    match = {
        class = "^(dev.zed.Zed|com.mitchellh.ghostty)$",
        title = ".*\\.env.*"
    }
})
hideEnv:set_enabled(false)

-- T3 Code: fail-safe — скрываем всё, кроме публичных профилей без открытых приватных тредов
local hideT3CodePrivate = hl.window_rule({
    name = "hide_t3code_private",
    no_screen_share = true,
    match = {
        class = "^com\\.t3tools\\.T3Code$",
        title = "negative:.*\\[t3-stream:ok\\]$",
    }
})
hideT3CodePrivate:set_enabled(false)

-- 2. Функция переключения
local function setPrivacy(enabled)
    tagAllArdiaWorkWindows()
    hideSensitive:set_enabled(enabled)
    hideArdiaWork:set_enabled(enabled)
    hideEnv:set_enabled(enabled)
    hideT3CodePrivate:set_enabled(enabled)
    hideWorkStuff:set_enabled(enabled)
    hideDiscord:set_enabled(enabled)
    hideTelegram:set_enabled(enabled)
    hideGmail:set_enabled(enabled)
    
    if enabled then
        hl.notification.create({ 
            text = "🔒 Privacy ON — OBS запущен", 
            timeout = 2000 
        })
    else
        hl.notification.create({ 
            text = "🔓 Privacy OFF — OBS закрыт", 
            timeout = 2000 
        })
    end
end

-- 3. Таймер: проверяем каждые 2 секунды, запущен ли OBS
local privacyTimer = hl.timer(function()
    local handle = io.popen("pgrep -x obs")
    local result = handle:read("*a")
    handle:close()
    
    local obsRunning = result ~= "" and result ~= nil
    local currentlyEnabled = hideSensitive:is_enabled()
    
    if obsRunning and not currentlyEnabled then
        setPrivacy(true)
    elseif not obsRunning and currentlyEnabled then
        setPrivacy(false)
    end
end, { 
    timeout = 2000,  -- проверка каждые 2 сек
    type = "repeat" 
})

privacyTimer:set_enabled(true)

-- 4. Тегируем уже открытые и новые окна Ardia Work
tagAllArdiaWorkWindows()
hl.on("window.open_early", tagArdiaWorkWindow)
hl.on("window.open", tagArdiaWorkWindow)
hl.on("window.class", tagArdiaWorkWindow)

-- 5. При старте Hyprland тоже проверим (на случай если OBS уже был запущен)
hl.on("hyprland.start", function()
    tagAllArdiaWorkWindows()
    local handle = io.popen("pgrep -x obs")
    local result = handle:read("*a")
    handle:close()
    if result ~= "" and result ~= nil then
        setPrivacy(true)
    end
end)
