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

-- Рабочие проекты из /home/satont/Documents/M в редакторах Winc и Zed:
-- динамически перечитываем папки из каталога и вешаем/снимаем тег "work-editor",
-- чтобы скрывать соответствующие окна через no_screen_share во время стрима.
local WORK_EDITOR_TAG = "work-editor"
local WORK_PROJECTS_DIR = "/home/satont/Documents/M"
local WORK_PROJECTS_DIR_BASENAME = WORK_PROJECTS_DIR:match("([^/]+)/*$") or "M"
local workProjects = { [WORK_PROJECTS_DIR_BASENAME] = true }
local windowLastProjectKey = {}

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function shellQuote(s)
    return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function refreshWorkProjects()
    local dir = shellQuote(WORK_PROJECTS_DIR)
    local cmd = string.format(
        "if [ -d %s ]; then printf '__OK__\\n'; for p in %s/*; do if [ -d \"$p\" ]; then printf '%%s\\n' \"${p##*/}\"; fi; done; fi",
        dir, dir
    )
    local handle = io.popen(cmd)
    if not handle then
        return false
    end
    local out = handle:read("*a")
    handle:close()
    if not out or out:sub(1, 7) ~= "__OK__\n" then
        return false
    end

    local nextProjects = {
        [WORK_PROJECTS_DIR_BASENAME] = true,
    }
    for line in out:sub(8):gmatch("[^\r\n]+") do
        local name = trim(line)
        if name ~= "" then
            nextProjects[name] = true
        end
    end
    workProjects = nextProjects
    return true
end

local function getWindowClass(win)
    if not win then
        return ""
    end
    local cls = win.class or ""
    if cls == "" then
        cls = win.initial_class or ""
    end
    return cls
end

local function isZedClass(cls)
    return cls == "dev.zed.Zed" or cls:match("^dev%.zed%.Zed%-") ~= nil
end

local function isWincClass(cls)
    return cls == "winc"
end

local function isWorkEditorWindow(win)
    if not win then
        return false
    end
    local cls = getWindowClass(win)
    return isWincClass(cls) or isZedClass(cls)
end

local function getEffectiveTitle(win)
    local title = win.title or ""
    if title == "" then
        title = win.initial_title or ""
    end
    return title
end

local function addSplitCandidates(str, out)
    for part in str:gmatch("[^,]+") do
        local name = trim(part)
        if name ~= "" then
            out[#out + 1] = name
            local stripped = trim((name:gsub("%s*%(%+%d+%)$", "")))
            if stripped ~= "" and stripped ~= name then
                out[#out + 1] = stripped
            end
        end
    end
end

local function splitByLiteral(str, sep)
    local parts = {}
    local start = 1
    while true do
        local i, j = str:find(sep, start, true)
        if not i then
            parts[#parts + 1] = str:sub(start)
            break
        end
        parts[#parts + 1] = str:sub(start, i - 1)
        start = j + 1
    end
    return parts
end

local function extractEditorProjectCandidates(cls, title)
    local candidates = {}
    local trimmed = trim(title)
    if trimmed == "" then
        return candidates, ""
    end

    if isZedClass(cls) then
        -- Zed: "<project>[, <project2>][ — <active_file>]"
        local sepStart = trimmed:find(" \226\128\148 ", 1, true)
        local projectPart = sepStart and trim(trimmed:sub(1, sepStart - 1)) or trimmed
        addSplitCandidates(projectPart, candidates)
        return candidates, projectPart
    end

    -- Winc: "<project>" (плюс разбор возможных разделителей)
    addSplitCandidates(trimmed, candidates)
    local segments = { trimmed }
    for _, sep in ipairs({ " \226\128\148 ", " \226\128\147 ", " - ", " \194\183 " }) do
        local nextSegments = {}
        for _, seg in ipairs(segments) do
            for _, p in ipairs(splitByLiteral(seg, sep)) do
                nextSegments[#nextSegments + 1] = p
            end
        end
        segments = nextSegments
    end
    if #segments > 1 then
        for _, seg in ipairs(segments) do
            addSplitCandidates(seg, candidates)
        end
    end
    return candidates, segments[1] or trimmed
end

local function isWorkEditorProjectTitle(cls, title)
    if title == "" then
        return false, ""
    end
    if title:find(WORK_PROJECTS_DIR, 1, true) ~= nil
        or title:find("Documents/M", 1, true) ~= nil
    then
        return true, title
    end

    local candidates, projectKey = extractEditorProjectCandidates(cls, title)
    for _, name in ipairs(candidates) do
        if workProjects[name] then
            return true, projectKey
        end
    end
    return false, projectKey
end

local function syncWorkEditorWindow(win, forceRefresh)
    if not isWorkEditorWindow(win) then
        return
    end
    local cls = getWindowClass(win)
    local title = getEffectiveTitle(win)

    if forceRefresh then
        refreshWorkProjects()
    end

    local matched, projectKey = isWorkEditorProjectTitle(cls, title)
    local addr = win.address
    local prevKey = addr and windowLastProjectKey[addr] or nil

    if not matched and not forceRefresh and projectKey ~= "" and projectKey ~= prevKey then
        refreshWorkProjects()
        matched = isWorkEditorProjectTitle(cls, title)
    end

    if addr then
        windowLastProjectKey[addr] = projectKey
    end

    local tagged = hasTag(win, WORK_EDITOR_TAG)
    if matched and not tagged then
        hl.dispatch(hl.dsp.window.tag({ tag = "+" .. WORK_EDITOR_TAG, window = win }))
    elseif not matched and tagged then
        hl.dispatch(hl.dsp.window.tag({ tag = "-" .. WORK_EDITOR_TAG, window = win }))
    end
end

local function syncAllWorkEditorWindows(forceRefresh)
    if forceRefresh then
        refreshWorkProjects()
    end
    for _, win in ipairs(hl.get_windows()) do
        syncWorkEditorWindow(win, false)
    end
end

local function forgetWorkEditorWindow(win)
    if win and win.address then
        windowLastProjectKey[win.address] = nil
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

local hideWorkEditors = hl.window_rule({
    name = "hide_work_editors",
    no_screen_share = true,
    match = {
        tag = WORK_EDITOR_TAG,
    }
})
hideWorkEditors:set_enabled(false)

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
    syncAllWorkEditorWindows(true)
    hideSensitive:set_enabled(enabled)
    hideArdiaWork:set_enabled(enabled)
    hideWorkEditors:set_enabled(enabled)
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

local function isObsRunning()
    local handle = io.popen("pgrep -x obs")
    if not handle then
        return false
    end
    local result = handle:read("*a")
    handle:close()
    return result ~= "" and result ~= nil
end

-- 3. Таймер: каждые 2 секунды проверяем OBS и перечитываем проекты из Documents/M
local privacyTimer = hl.timer(function()
    syncAllWorkEditorWindows(true)

    local obsRunning = isObsRunning()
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

-- 4. Тегируем уже открытые и новые окна Ardia Work и редакторов (Winc / Zed)
tagAllArdiaWorkWindows()
syncAllWorkEditorWindows(true)
if isObsRunning() then
    setPrivacy(true)
end

hl.on("window.open_early", function(win)
    tagArdiaWorkWindow(win)
    syncWorkEditorWindow(win, true)
end)
hl.on("window.open", function(win)
    tagArdiaWorkWindow(win)
    syncWorkEditorWindow(win, true)
end)
hl.on("window.class", function(win)
    tagArdiaWorkWindow(win)
    syncWorkEditorWindow(win, false)
end)
hl.on("window.title", function(win)
    syncWorkEditorWindow(win, false)
end)
hl.on("window.close", forgetWorkEditorWindow)
hl.on("window.destroy", forgetWorkEditorWindow)

-- 5. При старте Hyprland тоже проверим (на случай если OBS уже был запущен)
hl.on("hyprland.start", function()
    tagAllArdiaWorkWindows()
    syncAllWorkEditorWindows(true)
    if isObsRunning() and not hideSensitive:is_enabled() then
        setPrivacy(true)
    end
end)
