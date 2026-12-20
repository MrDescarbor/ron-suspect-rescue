-- Issue #1: observe the game's native surrender exit without choosing its outcome.
local function log(s) print("[RescueProbe] "..tostring(s).."\n") end
local function valid(a) return a and a:IsValid() end
local function safe(fn)
    local ok, result = pcall(fn)
    if not ok then log("error: "..tostring(result)) end
    return ok and result
end
local function id(a)
    return valid(a) and a:GetFName():ToString() or "-"
end
local function distance(a,b)
    local x,y = a:K2_GetActorLocation(), b:K2_GetActorLocation()
    return math.sqrt((x.X-y.X)^2+(x.Y-y.Y)^2+(x.Z-y.Z)^2)
end

local enums = {}
for _,name in ipairs({"ESurrenderExitType","EEvidenceActorState"}) do
    safe(function()
        local e = StaticFindObject("/Script/ReadyOrNot."..name)
        enums[name] = {}
        e:ForEachName(function(key,value)
            enums[name][value] = key:ToString()
            log(name.." "..value.."="..key:ToString())
        end)
    end)
end

local base = "/Script/ReadyOrNot.ReadyOrNotCharacter:"
local current, sequence = nil, 0
local function observe(event)
    safe(function()
        RegisterHook(base..event,function(context,arg)
            safe(function()
                local a = context:get()
                if not valid(a) then return end
                local focus = current and current.actor == id(a)
                if not focus and event ~= "PickupEvidence" then
                    if event ~= "OnItemEquipped" or not a:IsA("/Script/ReadyOrNot.SuspectCharacter") then return end
                end
                local name = id(arg:get())
                local prior = focus and current.weapons[name] or nil
                log(event.." actor="..id(a).." object="..name.." ownerBefore="..(prior or "untracked"))
            end)
        end)
        log("observing "..event)
    end)
end
for _,event in ipairs({"OnItemEquipped","OnEquippedWeaponFire","OnEquippedWeaponDryFire","PickupEvidence"}) do
    observe(event)
end

local function indexWeapons()
    local index = {}
    for _,w in ipairs(FindAllOf("BaseWeapon") or {}) do
        if valid(w) then index[id(w)]=id(w:GetOwner()) end
    end
    return index
end

local function custody(a)
    safe(function()
        log("custody complete="..tostring(a.bArrestComplete).." pre="..tostring(a.bPreArrested)
            .." canArrest="..tostring(a:CanArrest()).." preCuffs="..id(a.PreArrestCuffsActor))
    end)
    safe(function()
        for _,c in ipairs(FindAllOf("PlacedZipcuffs") or {}) do
            if valid(c) and distance(a,c)<200 then
                log("cuffs "..id(c).." parent="..id(c:GetAttachParentActor()).." owner="..id(c:GetOwner()))
            end
        end
    end)
end

local function nearby(a)
    for _,class in ipairs({"EvidenceActor","PickupWeaponActor","BaseWeapon","CollectedEvidenceActor"}) do
        safe(function()
            local found = {}
            for _,obj in ipairs(FindAllOf(class) or {}) do
                if valid(obj) and not obj:IsActorBeingDestroyed() then
                    local d = distance(a,obj)
                    if d <= 2500 and (class ~= "BaseWeapon" or not valid(obj:GetOwner()) or id(obj:GetOwner())==id(a)) then
                        local s = id(obj).."@"..math.floor(d).."cm owner="..id(obj:GetOwner())
                        if class == "EvidenceActor" then
                            local ok,state = pcall(function() return obj:GetEvidenceState() end)
                            if ok then s=s.." state="..tostring(enums.EEvidenceActorState[state] or state) end
                        end
                        table.insert(found,s)
                    end
                end
            end
            table.sort(found)
            log(class.." ["..table.concat(found,", ").."]")
        end)
    end
end

local function snapshot(a,ms,full)
    log(("%dms %s arrest=%s surrender=%s draw=%s pickup=%s fake=%s equipped=%s item=%s"):format(
        ms,id(a),tostring(a:IsArrested()),tostring(a:IsSurrendered()),tostring(a.bDrawingWeapon),
        tostring(a.bPickingUpWeapon),tostring(a.bIsFakeSurrender),id(a:GetEquippedWeapon()),id(a:GetEquippedItem())))
    if full then custody(a) nearby(a) end
end

local function run(release,forceGun)
    local pc
    for _,p in ipairs(FindAllOf("PlayerController") or {}) do
        if p:IsLocalPlayerController() then pc=p end
    end
    if not valid(pc) then return log("no player") end
    local pawn=pc:K2_GetPawn()
    if not valid(pawn) or not pawn:HasAuthority() then return log("no authority") end
    local gs=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    if not gs:IsStandalone(pawn) then return log("offline only") end
    local target,d=nil,300
    for _,a in ipairs(FindAllOf("SuspectCharacter") or {}) do
        if valid(a) and a:IsArrested() and not a:IsArrestedAndDead() and not a:IsArrestedAndIncapacitated() then
            local r=distance(a,pawn)
            if r<d then target,d=a,r end
        end
    end
    if not target then return log("no conscious arrested suspect within 3m") end
    log((release and "TRIAL " or "BASELINE ")..id(target))
    snapshot(target,0,true)
    if not release then return end
    if target.bArrestComplete~=true or target.bArrestedAsRagdoll or target:IsBeingArrested() then
        return log("unsupported arrest state")
    end
    sequence=sequence+1
    if forceGun and enums.ESurrenderExitType[2]~="ESurrenderExitType::Gun" then
        return log("Gun mode unavailable")
    end
    local trial={actor=id(target),number=sequence,weapons=indexWeapons()}
    current=trial
    target.bArrestComplete=false
    if target:IsArrested() then
        target.bArrestComplete=true
        current=nil
        return log("still arrested; flag restored")
    end
    if target:IsSurrendered() and target:CanExitSurrender() then
        local mode
        if forceGun then
            mode=2
            log("FORCED Gun experiment")
        else
            mode=target:DetermineSurrenderExitType()
        end
        log("exit mode="..tostring(mode).." "..tostring(enums.ESurrenderExitType[mode]))
        log("exit result="..tostring(target:SurrenderExit(mode,pawn:K2_GetActorLocation())))
    end
    for _,ms in ipairs({50,100,200,300,400,500,650,800,1000,1500,2000,3000,4000,6000,8000,15000,25000}) do
        ExecuteWithDelay(ms,function()
            ExecuteInGameThread(function()
                if current~=trial then return end
                safe(function()
                    if not valid(target) or id(target)~=trial.actor then
                        current=nil
                        return log("target gone")
                    end
                    snapshot(target,ms,ms==500 or ms==2000 or ms==8000 or ms==25000)
                end)
                if ms==25000 then current=nil end
            end)
        end)
    end
end
local function bind(key,release,forceGun)
    RegisterKeyBind(key,{ModifierKey.SHIFT},function()
        ExecuteInGameThread(function() safe(function() run(release,forceGun) end) end)
    end)
end
bind(Key.F6,true,true)
bind(Key.F7,false)
bind(Key.F8,true)
log("weapon trace ready: Shift+F6 force Gun, Shift+F7 inspect, Shift+F8 release")
