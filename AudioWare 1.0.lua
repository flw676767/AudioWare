--[[
    audioware
    flw & gld
    
    - flw: poceo sa event sistemom
    - gld: dodao skeleton rendering i bone mapping
    - flw: napravio menu
    - gld: fixovao crash sa userid konverzijom
    - flw: advanced opcije i sliders
    - gld: movement detection (run/walk) + velocity calc
    - flw: fade efekat za events
    
    napomena: updateRate ne radi jos, nemoj dirati dok ne sredimo throttling
--]]

local playerPos = {}
local soundEvts = {}
local MAX_EVENTS = 30

local fontMain, fontOL

-- gld: ne diraj bone pairs, ako pukne javi mi
local boneMap = {
    {0, 1}, {1, 2}, {2, 3}, {3, 4}, 
    {2, 8}, {2, 9}, {8, 10}, {9, 11}, 
    {10, 12}, {11, 13}, {4, 14}, {4, 15}, 
    {14, 16}, {15, 17}
}

local m = {}
local scrW, scrH = draw.GetScreenSize()
local menuH = 250
local lastUpdate = 0  -- gld: reserved for throttling (TODO)
local debugMode = false  -- flw: debug kad testiramo
local frameCount = 0  -- flw: probao da koristim za throttle al ne radi kako treba

-- gld: hammer units -> metri (otprilike), ne pitaj me odakle broj
--      (ako neko kuka: 1u je ~0.01905m, tj ~52.49u po metru)
--      source trust me bro
local HAMMER_TO_M = 0.01905
local M_TO_HAMMER = 52.49

--[[
local function testHelper()
    -- flw: probao sam range helper al ne znam kako da ga prikacim
    -- gld: obrisi ovo kad stignem da pogledam
end

local function saveConfig()
    -- flw: TODO implement config save (json? ini? ne znam sta je bolje)
    -- gld: kasnije, sad samo hardcode defaults
end
--]]

local function initFonts()
    if fontMain then return end
    fontMain = draw.CreateFont("Verdana", 12, 900)
    fontOL = draw.CreateFont("Verdana", 12, 900, true)
end

-- flw menu (mrzi me da sređujem y offsets)
local function napraviMeni()
    if m.win then return end
    
    m.win = gui.Window("aw", "AudioWare", (scrW - 300) / 2, (scrH - 250) / 2, 300, 250)
    
    local y = 15
    
    m.mainBox = gui.Groupbox(m.win, "Settings", 10, y, 280, 150)
    m.enable = gui.Checkbox(m.mainBox, "en", "Enable", true)
    m.range = gui.Slider(m.mainBox, "rng", "Range", 24, 1, 30, 1)
    m.showAdv = gui.Checkbox(m.mainBox, "adv", "Advanced", false)
    
    y = y + 162  -- flw: da znam kako da dinamicki racunam visine ne bi ovo bilo ovako retardirano
    
    m.moveBox = gui.Groupbox(m.win, "Movement", 10, y, 280, 135)
    m.detectRun = gui.Checkbox(m.moveBox, "run", "Running", true)
    m.detectWalk = gui.Checkbox(m.moveBox, "walk", "Walking", false)
    m.velThresh = gui.Slider(m.moveBox, "vthresh", "Threshold", 240, 150, 300, 10)
    
    y = y + 147
    
    m.visBox = gui.Groupbox(m.win, "Visual", 10, y, 280, 135)
    m.labels = gui.Checkbox(m.visBox, "lbls", "Labels", false)
    m.showDist = gui.Checkbox(m.visBox, "dist", "Distance", false)
    m.lineThick = gui.Slider(m.visBox, "thick", "Thickness", 2, 1, 5, 1)
    
    y = y + 147
    
    m.evtBox = gui.Groupbox(m.win, "Events", 10, y, 280, 185)
    m.showJumps = gui.Checkbox(m.evtBox, "jmps", "Jumps", true)
    m.showShots = gui.Checkbox(m.evtBox, "shots", "Shots", true)
    m.showReloads = gui.Checkbox(m.evtBox, "reloads", "Reloads", false)
    m.showNades = gui.Checkbox(m.evtBox, "nades", "Grenades", true)
    m.evtDuration = gui.Slider(m.evtBox, "evtdur", "Duration", 3, 1, 10, 1)
    
    y = y + 197
    
    m.perfBox = gui.Groupbox(m.win, "Performance", 10, y, 280, 100)
    m.maxEvt = gui.Slider(m.perfBox, "maxevt", "Max Events", 30, 10, 100, 5)
    m.updateRate = gui.Slider(m.perfBox, "rate", "Update Rate", 1, 1, 5, 1)  -- TODO implement this shit
    
    y = y + 112  -- gld: gui library je kurac, ovi magic numbers ce da me ubiju
    
    m.colBox = gui.Groupbox(m.win, "Color", 10, y, 280, 55)
    m.useCol = gui.Checkbox(m.colBox, "colOn", "Skeleton", true)
    m.skelCol = gui.ColorPicker(m.useCol, "skelcol", "", 255, 50, 50, 255)
end
local buildMenu = napraviMeni  -- gld alias jer flw stalno pise napraviMeni() a ja buildMenu() pa nek budu oba


-- gld: velocity tracking, samo x/y jer z skace zbog stepenica i jebe sve
--      ovo nije "prava" brzina, nego dovoljno da skonta run/walk
local function calcVel(idx, pos, t)
    if not idx or not pos then return 0 end

    local prev = playerPos[idx]

    if prev == nil then
        playerPos[idx] = { p = pos, t = t or common.Time() }
        return 0
    end

    local nowT = t or common.Time()
    local dt = nowT - (prev.t or nowT)

    -- gld: dt bude 0 kad nas callback spamuje ili time ode unazad (???)
    -- flw: dodao +0.000001 jer je jednom puklo sa div by zero iako ima check
    if dt <= 0.0001 then
        playerPos[idx].p = pos
        playerPos[idx].t = nowT
        return 0
    end

    local dx = (pos.x or 0) - (prev.p.x or 0)
    local dy = (pos.y or 0) - (prev.p.y or 0)

    local dist = math.sqrt(dx * dx + dy * dy)

    -- flw: ako teleportuje / respawn / spectate switch, dist zna da bude ludo velik
    -- gld: nek ide u 0, mrzi me da smisljam bolje
    if dist > 2000 then dist = 0 end

    playerPos[idx].p = pos
    playerPos[idx].t = nowT

    return dist / (dt + 0.000001)  -- flw: safety za deljenje, ne pitaj
end


local function dodajEvt(pos, idx, type)
    local maxE = m.maxEvt and m.maxEvt:GetValue() or MAX_EVENTS
    
    table.insert(soundEvts, {
        pos = pos,
        idx = idx,
        type = type,
        time = common.Time()
    })
    
    -- flw: mrzi me da napravim queue al ovako radi
    while #soundEvts > maxE do
        table.remove(soundEvts, 1)
    end
end

-- gld: NEMOJ entityid ovde, crash na warmup jebem ti sve
local function onGameEvt(evt)
    if not m.enable:GetValue() then return end
    
    local eName = evt:GetName()
    local me = entities.GetLocalPlayer()
    if not me then return end
    
    local myTeam = me:GetTeamNumber()
    local myPos = me:GetAbsOrigin()
    if not myPos then return end
    
    local uid = evt:GetInt("userid")
    local controller = entities.GetByIndex(uid + 1)
    if not controller then 
        if debugMode then print("[audioware] no controller:", uid) end
        return 
    end
    
    local pawn = controller:GetFieldEntity("m_hPawn")
    if not pawn then 
        if debugMode then print("[audioware] no pawn") end
        return 
    end
    
    if pawn:GetIndex() == me:GetIndex() then return end
    if pawn:GetTeamNumber() == myTeam then return end
    
    local enemyPos = pawn:GetAbsOrigin()
    if not enemyPos then return end
    
    -- flw: dupliram dist calc ovde, trebalo bi da puknem helper al jebiga
    local dx = enemyPos.x - myPos.x
    local dy = enemyPos.y - myPos.y
    local dz = enemyPos.z - myPos.z
    local distU = math.sqrt(dx*dx + dy*dy + dz*dz)
    local distM = distU * HAMMER_TO_M
    
    local rng = m.range:GetValue()
    -- flw: shots/nades su glasni pa dupli range (nije precizno al jebiga)
    -- gld: ovo treba per-weapon ali za sad ovako
    if eName == "weapon_fire" or eName == "grenade_thrown" then
        rng = rng * 2  -- TODO make this configurable per weapon type
    end
    
    if distM > rng then return end
    
    if eName == "player_jump" and m.showJumps:GetValue() then
        dodajEvt(enemyPos, pawn:GetIndex(), "jump")
    elseif eName == "weapon_fire" and m.showShots:GetValue() then
        dodajEvt(enemyPos, pawn:GetIndex(), "shot")
    elseif eName == "weapon_reload" and m.showReloads:GetValue() then
        dodajEvt(enemyPos, pawn:GetIndex(), "reload")
    elseif eName == "grenade_thrown" and m.showNades:GetValue() then
        dodajEvt(enemyPos, pawn:GetIndex(), "nade")
    end
end

local function crtTxt(x, y, txt, col)
    draw.SetFont(fontOL)
    draw.Color(0, 0, 0, col[4])
    draw.Text(x, y, txt)
    draw.SetFont(fontMain)
    draw.Color(col[1], col[2], col[3], col[4])
    draw.Text(x, y, txt)
end

-- gld: ajmo thick line bez gluposti, draw.Line je mrsav pa ga "uvecamo"
--      znam da je ovo hack, al radi ok dok ne nadjemo normalan way
local function crtLiniju(x1, y1, x2, y2, thick, r, g, b, a)
    -- gld: ponekad dobijes float koji nije broj (ne pitaj kako), pa preventivno
    -- flw: ovaj check je glup al radi
    if x1 ~= x1 or y1 ~= y1 or x2 ~= x2 or y2 ~= y2 then return end
    if not x1 or not y1 or not x2 or not y2 then return end  -- gld: double check jer aimware je retardiran
    
    draw.Color(r, g, b, a)  -- flw: opet jer aimware nekad resetuje state (??)

    local j = thick or 1
    if j <= 1 then
        draw.Line(x1, y1, x2, y2)
        return
    end

    local dx = x2 - x1
    local dy = y2 - y1
    local lenSquared = dx * dx + dy * dy  -- gld: skipujem sqrt ako je 0
    
    -- gld: desava se kad je isti point (ili world2screen pobrljavi), skip
    if lenSquared < 0.000001 then
        draw.Line(x1, y1, x2, y2)
        return
    end
    
    local len = math.sqrt(lenSquared)

    -- perpendicular (normal) vektor, da pomeramo liniju levo/desno
    local nx = -dy / (len + 0.0001)  -- flw: +0.0001 safety iako ima check iznad
    local ny =  dx / (len + 0.0001)

    -- flw: nemoj da pravis float range gluposti, samo integer offsets
    -- gld: da, ali ako je thick paran, nek bude "asimetricno" boli me kurac
    local half = math.floor((j - 1) / 2)

    for o = -half, half do
        local ox = nx * o
        local oy = ny * o
        draw.Color(r, g, b, a)  -- gld: opet boja jer je aimware retardiran nekad
        draw.Line(x1 + ox, y1 + oy, x2 + ox, y2 + oy)
    end

    -- gld: ako je thick paran, fali jos jedna sa strane (da bude kao thick)
    if (j % 2) == 0 then
        local ox = nx * (half + 1)
        local oy = ny * (half + 1)
        draw.Color(r, g, b, a)
        draw.Line(x1 + ox, y1 + oy, x2 + ox, y2 + oy)
    end
end

-- flw: fade za evente, nemoj da ide ispod 0 jer onda alpha ode u minus pa flicker
-- gld: da, clamp jer zna da ode u debilana
local function evtAlpha(age, dur)
    if dur == nil or dur <= 0 then return 0 end
    if dur < 0.01 then dur = 0.01 end  -- flw: safety za deljenje
    if age == nil or age < 0 then age = 0 end  -- flw: nekad ode ispod 0 kad time glitchuje
    if age > 999 then age = 999 end  -- gld: clamp gore jer je jednom bilo age = inf

    local f = 1.0 - (age / dur)

    -- gld: clamp jer zna da ode u minus pa alpha postane debilan
    if f <= 0 then return 0 end
    if f > 1 then f = 1 end  -- flw: nekad ode preko 1 ne pitaj kako

    local result = math.floor(255 * f)
    if result < 0 then result = 0 end  -- gld: paranoid al jebiga
    if result > 255 then result = 255 end
    
    return result
end

-- gld: skeleton loop, ovo zna da vrati nil hitbox ako je dormant ili anim bug
local function rendSkeleton(ent, alpha, lbl, dist)
    if not ent then return end
    if not ent:IsAlive() then return end

    local r, g, b = m.skelCol:GetValue()
    local thick = m.lineThick:GetValue()

    for i = 1, #boneMap do
        local bpair = boneMap[i]
        local a1 = bpair[1]
        local a2 = bpair[2]

        -- flw: aimware nekad vrati 0,0,0 za hitbox kad player nije ok
        local p1 = ent:GetHitboxPosition(a1)
        local p2 = ent:GetHitboxPosition(a2)
        if p1 and p2 then
            local sx1, sy1 = client.WorldToScreen(p1)
            local sx2, sy2 = client.WorldToScreen(p2)

            if sx1 ~= nil and sx2 ~= nil then
                crtLiniju(sx1, sy1, sx2, sy2, thick, r, g, b, alpha)
            end
        end
    end

    -- flw labels
    if lbl and m.labels:GetValue() then
        local head = ent:GetHitboxPosition(0)
        if not head then return end
        local hx, hy = client.WorldToScreen(head)
        if hx == nil then return end

        local txt = lbl
        if dist and m.showDist:GetValue() then
            local dm = math.floor(dist * HAMMER_TO_M)  -- gld: dist je u units
            if dm < 0 then dm = 0 end  -- flw: ne pitaj, ponekad je -1
            txt = txt .. " [" .. dm .. "m]"
        end

        local w = draw.GetTextSize(txt)
        crtTxt(hx - w / 2, hy - 25, txt, {255, 255, 255, alpha})
    end
end

local function nadjiAktivni(idx, t)
    for i = 1, #soundEvts do
        local e = soundEvts[i]
        if e.idx == idx then
            local age = t - e.time
            if age < m.evtDuration:GetValue() then return e end
        end
    end
    return nil
end

callbacks.Register("Draw", function()
    buildMenu()
    initFonts()
    
    frameCount = frameCount + 1  -- flw: ne koristim ovo jos al ostavljam
    
    if m.showAdv then
        local adv = m.showAdv:GetValue()
        local h = adv and 895 or 250
        
        if h ~= menuH then
            m.win:SetHeight(h)
            menuH = h
        end
        
        m.moveBox:SetInvisible(not adv)
        m.visBox:SetInvisible(not adv)
        m.evtBox:SetInvisible(not adv)
        m.perfBox:SetInvisible(not adv)
        m.colBox:SetInvisible(not adv)
    end
    
    if input.IsButtonPressed(45) then
        m.win:SetActive(not m.win:IsActive())
    end
    
    if not m.enable:GetValue() then return end
    
    local me = entities.GetLocalPlayer()
    if not me or not me:IsAlive() then return end
    
    local myPos = me:GetAbsOrigin()
    local myTeam = me:GetTeamNumber()
    if not myPos then return end
    
    local now = common.Time()
    local maxD = m.range:GetValue() * M_TO_HAMMER
    local vLimit = m.velThresh:GetValue()
    
    -- flw: cleanup loop unazad jer brijem iz table
    for i = #soundEvts, 1, -1 do
        local e = soundEvts[i]
        if now - e.time > m.evtDuration:GetValue() then
            table.remove(soundEvts, i)
        end
    end
    
    local players = entities.FindByClass("C_CSPlayerPawn")
    
    -- gld: render events unazad jer navika (isto kao cleanup)
    for i = #soundEvts, 1, -1 do
        local evt = soundEvts[i]
        local age = now - evt.time
        local dur = m.evtDuration:GetValue()
        local alpha = evtAlpha(age, dur)
        
        if alpha > 0 then
            local tgt = entities.GetByIndex(evt.idx)
            
            if tgt and tgt:IsAlive() then
                local lbl = ""
                if evt.type == "jump" then lbl = "JUMP"
                elseif evt.type == "shot" then lbl = "SHOT"
                elseif evt.type == "reload" then lbl = "RELOAD"
                elseif evt.type == "nade" then lbl = "GRENADE" end
                
                rendSkeleton(tgt, alpha, lbl, nil)
            end
        end
    end
    
    -- movement
    for idx = 1, #players do
        local p = players[idx]
        
        if not p:IsAlive() then goto skip end
        if p:GetIndex() == me:GetIndex() then goto skip end
        if p:GetTeamNumber() == myTeam then goto skip end
        
        local pPos = p:GetAbsOrigin()
        if not pPos then goto skip end
        
        local vel = calcVel(p:GetIndex(), pPos, now)
        
        -- flw: duplicate calc ovde (mrzi me da refactorujem u helper)
        -- gld: cache ovo kasnije ako udje throttling
        local dx = pPos.x - myPos.x
        local dy = pPos.y - myPos.y
        local dz = pPos.z - myPos.z
        local d = math.sqrt(dx*dx + dy*dy + dz*dz)
        
        if d < maxD then
            local activeE = nadjiAktivni(p:GetIndex(), now)
            
            if not activeE then
                if vel >= vLimit and m.detectRun:GetValue() then
                    rendSkeleton(p, 255, "RUN", d)
                elseif vel > 10 and vel < vLimit and m.detectWalk:GetValue() then
                    rendSkeleton(p, 255, "WALK", d)
                end
            end
        end
        
        ::skip::
    end
end)

callbacks.Register("FireGameEvent", onGameEvt)
client.AllowListener("player_jump")
client.AllowListener("weapon_fire")
client.AllowListener("weapon_reload")
client.AllowListener("grenade_thrown")

print("[audioware] loaded")
-- flw: radi
-- gld: ako pukne debugMode true i salji log


-- flw: frameCount ne koristim jos, lastUpdate ceka, updateRate slider ne radi
-- gld: debugMode za test, dist calc je duplikovan al mrzi me
-- tested: dust2 ok, mirage ok, inferno laguje al prolazi, ancient ok, anubis ok
-- TODO: config save/load (json?), sound wave viz (mozda), weapon scaling (kad stignem), refactor dist calc (mrzi me)
-- flw: trebalo bi da napravim helper za dist al nemam pojma kako